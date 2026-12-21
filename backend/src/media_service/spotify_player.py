import asyncio
import logging
import struct
import time

import requests
from apscheduler.schedulers.asyncio import AsyncIOScheduler
from spotipy import Spotify, SpotifyBaseException
from spotipy.oauth2 import SpotifyOauthError

from ..utils import protocol
from ..utils.config_parser import Config
from .base_media_player import BaseMediaPlayer
from .media_manager import MediaManager
from .spotify_oauth import build_oauth

logger = logging.getLogger("media_service.spotify_player")

_FAILED = object()

# OAuth errors that mean the GRANT ITSELF is gone and only a new authorization can
# bring it back. Everything else a token endpoint can raise — a 5xx, a malformed
# body — is transient and must NOT latch the player off, or one bad minute at
# Spotify would silence the dashboard until someone restarted it.
_TERMINAL_OAUTH_ERRORS = frozenset({
    "invalid_grant", "invalid_client", "unauthorized_client", "invalid_scope",
})

# Spotify accepts a command before its own state shows it, usually by a second
# or two.  The state is read this often until it does, and for at most this long.
_SETTLE_POLL_S = 0.4
_SETTLE_LIMIT_S = 6.0
# After several commands in a row the state passes through the ones between, and can show
# what the last one asks for before the first has taken: it counts only this long after.
_BURST_SETTLE_S = 3.0
# A seek shows once the progress read is this near the position asked for; the track
# plays on meanwhile.
_SEEK_SLACK_MS = 3000
# What plays next, sent per ask: as many covers as a display loads ahead
# (kCoversAhead in frontend_v2/core/media/mediadata.cpp).
_NEXT_ITEMS = 5


class SpotifyPlayer(BaseMediaPlayer):
    _POLL_IDLE = 10
    _POLL_ACTIVE = 2

    def __init__(self, media_manager: MediaManager, config: Config):
        super().__init__(media_manager=media_manager)

        # Non-interactive: a missing or scope-mismatched cache raises rather than
        # starting spotipy's handshake inside this player's executor thread
        # (spotify_oauth.NonInteractiveSpotifyOAuth).
        self._auth_manager = build_oauth(config)

        self._spotify = Spotify(auth_manager=self._auth_manager)
        # Retained so apply_config() can re-read the target device at runtime.
        self._config = config
        self._target_device_id: str = config.spotify_device_id
        self._loop = asyncio.get_running_loop()

        self._current_device_id: str | None = None
        self._is_playing: bool = False
        self._song_id: str | None = None
        self._song_details: dict | None = None
        self._claimed: bool = False
        self._poll_interval: int = self._POLL_IDLE

        # Strong references to _spawn()'s tasks (see _spawn for why).
        self._background_tasks: set[asyncio.Task] = set()

        # Serialises state updates (see _update_state).
        self._state_lock = asyncio.Lock()

        # Play, pause, skips and seeks (see _command).  Sent to Spotify one at a time, in the
        # order given; the epoch numbers them, and _settled is clear from the first
        # of a burst until the state the last one led to has been sent.
        self._command_lock = asyncio.Lock()
        self._command_epoch = 0
        self._settled = asyncio.Event()
        self._settled.set()

        # Set when Spotify rejects the grant outright — most commonly the refresh
        # token's 6-month expiry. While it is set this player makes NO network
        # calls at all: spotipy does not clear its cache on rejection, so an
        # unguarded poller would retry a dead token every 10 s forever.
        self._auth_error: str | None = None
        # Awaited when _auth_error changes, so the dashboard hears about it at once
        # rather than at the next client reconnect.
        self._auth_listener = None
        # Epoch ms of the last Spotify call that succeeded, for the status card.
        self._last_ok_ms: int | None = None

        self._scheduler = AsyncIOScheduler(timezone=config.zone_info)

    def set_auth_listener(self, listener) -> None:
        '''
        Registers the coroutine to await when the grant's validity changes.
        Arguments:
            listener (callable): Zero-argument coroutine function.
        '''
        self._auth_listener = listener

    def spotify_auth_error_reason(self) -> str | None:
        '''
        The Finnish reason the grant is unusable, or None while it works.  Read by
        SpotifyAuthService.build_status() so the Options view reports what the
        player actually experiences rather than merely that a cache file exists.
        '''
        return self._auth_error

    async def refresh_auth(self) -> None:
        '''
        Picks up a grant the Options view just wrote.  spotipy's cache handler
        re-reads the cache file on every API call, so neither the auth manager nor
        the client needs rebuilding — this only forces an immediate poll so the
        dashboard reflects the new grant without waiting out the interval.
        '''
        resumed = self._auth_error is not None
        self._auth_error = None
        if resumed:
            logger.info("Spotify grant replaced — resuming polling")
            await self._notify_auth_change()
        # Requests a poll rather than guaranteeing one: _update_state returns
        # immediately if a refresh is already in flight, in which case that run
        # already picks up the new grant.
        logger.info("Spotify grant refreshed — requesting a state poll")
        await self._update_state()

    def apply_config(self) -> None:
        '''
        Re-reads spotifyDeviceId after the Options view's "Tunnista laite" scan
        writes it.  It decides which Connect device this player claims playback
        from, so a change is re-evaluated at once rather than at the next poll:
        the claim (or release) then happens while the user is still looking at
        the screen that caused it.

        Synchronous because its caller, the MediaManager.apply_config_spotify()
        hook, calls it as a plain function.
        '''
        new_device_id = self._config.spotify_device_id
        if new_device_id != self._target_device_id:
            logger.info(
                "Spotify target device changed: %s -> %s",
                self._target_device_id or "(none)", new_device_id or "(none)",
            )
            self._target_device_id = new_device_id
            try:
                asyncio.get_running_loop()
            except RuntimeError:
                # Called off the event loop (a test, or a future sync caller).
                # Nothing is lost: the poll timer re-evaluates within seconds.
                logger.debug("No running loop; the next poll applies the new device")
            else:
                self._spawn(self._update_state())

    def _spawn(self, coro) -> None:
        '''
        Runs a coroutine detached from the caller while keeping it alive and its
        failures visible.  Without the retained reference the loop's weak one
        lets the task be collected mid-run; without the done callback an
        exception inside it (an odd playback payload, a raise out of
        claim_media_control) is never retrieved and vanishes with no log line —
        so the user would be told the device was saved while the claim it
        promises silently never happened.
        Arguments:
            coro (Coroutine): The coroutine to run as an independent task.
        '''
        task = asyncio.ensure_future(coro)
        self._background_tasks.add(task)
        task.add_done_callback(self._on_background_task_done)

    def _on_background_task_done(self, task: asyncio.Task) -> None:
        '''
        Drops the reference to a finished background task and logs whatever it
        raised.  Cancellation is routine (shutdown) and is not an error.
        Arguments:
            task (asyncio.Task): The task that just finished.
        '''
        self._background_tasks.discard(task)
        if task.cancelled():
            return
        error = task.exception()
        if error is not None:
            logger.error("Background Spotify task failed: %s: %s",
                         type(error).__name__, error)

    def describe(self) -> dict:
        '''Polling and playback facts for the status view's Spotify card.'''
        return {"poll_s": self._poll_interval, "playing": self._is_playing,
                "on_target": bool(self._current_device_id)
                and self._current_device_id == self._target_device_id,
                "last_ok_ms": self._last_ok_ms}

    def target_device_id(self) -> str:
        '''
        The Connect device id this player claims playback from.  Read by the
        Options view's device scan so it can show which device is configured
        right now, and whether the one currently playing is already it.
        '''
        return self._target_device_id

    async def probe_playback(self) -> dict | None:
        '''
        Reads what Spotify is playing on ANY device, for the Options view's
        device scan.  Returns {"device": {...} | None, "track": {...} | None} in
        the SPOTIFY_DEVICE_STATE shape, or None when nothing is playing anywhere
        (or the call failed — the scan treats both as "keep waiting").

        Deliberately does NOT take _state_lock.  This is an independent read that
        changes no player state, and _update_state()'s guard already returns early
        while the lock is held, so a scan can never stall the normal poll.
        '''
        playback = await self._call_spotify(
            self._spotify.current_playback,
            additional_types="episode",
        )
        if playback is _FAILED or not playback:
            return None

        raw_device = playback.get("device") or {}
        item = playback.get("item")
        if not raw_device and item is None:
            return None

        device = None
        if raw_device:
            device_id = raw_device.get("id")
            device = {
                "id": device_id,
                "name": raw_device.get("name") or "",
                "type": raw_device.get("type") or "",
                "volumePercent": raw_device.get("volume_percent"),
                "isActive": bool(raw_device.get("is_active")),
                "isRestricted": bool(raw_device.get("is_restricted")),
                # Absent on older payloads; assume the common case rather than
                # reporting a speaker as volume-less.
                "supportsVolume": bool(raw_device.get("supports_volume", True)),
                "isPrivateSession": bool(raw_device.get("is_private_session")),
                # A restricted device reports no id, and an id is the only thing
                # spotifyDeviceId can hold — so it cannot be selected.
                "selectable": bool(device_id),
            }

        track = None
        if item is not None:
            item_type = item.get("type", "track")
            if item_type == "episode":
                show = item.get("show") or {}
                album = show.get("name", "")
            else:
                album = (item.get("album") or {}).get("name", "")
            track = {
                "name": item.get("name", ""),
                "artists": self._artist_text(item),
                "album": album,
                "imageUrl": self._image_url(item) or "",
                "isPlaying": bool(playback.get("is_playing")),
                "progressMs": playback.get("progress_ms") or 0,
                "durationMs": item.get("duration_ms") or 0,
                "type": item_type,
            }

        return {"device": device, "track": track}

    async def list_devices(self) -> list | None:
        '''
        Lists the user's available Spotify Connect devices, or None when the call
        failed.  Used to resolve the configured device id to a name; the scan
        itself works off probe_playback, because a device merely being available
        says nothing about which one the user wants.
        '''
        result = await self._call_spotify(self._spotify.devices)
        if result is _FAILED or not isinstance(result, dict):
            return None
        return result.get("devices") or []

    async def current_user(self) -> dict | None:
        '''
        Reads the signed-in account, for the Options view's grant record.
        Returns {"id", "displayName", "email"} or None when the call failed.
        "email" is "" for a grant issued without user-read-email (anything
        authorized before SPOTIFY_AUTH_SCOPE asked for it) — /me simply omits it.
        '''
        result = await self._call_spotify(self._spotify.current_user)
        if result is _FAILED or not isinstance(result, dict):
            return None
        return {
            "id": result.get("id") or "",
            "displayName": result.get("display_name") or "",
            "email": result.get("email") or "",
        }

    async def run(self) -> None:
        '''
        Starts the APScheduler polling loop for periodic Spotify state updates.
        '''
        self._scheduler.start()
        self._scheduler.add_job(
            func=self._update_state,
            trigger="interval",
            seconds=self._POLL_IDLE,
            id="spotify_updater",
        )
        logger.info("SpotifyPlayer polling started, interval=%ds", self._POLL_IDLE)

    # ── Spotify API helper ────────────────────────────────────────

    async def _call_spotify(self, func, *args, **kwargs):
        '''
        Runs a spotipy method in an executor.
        Returns _FAILED sentinel on any error, otherwise the API result.
        Arguments:
            func (callable): The spotipy method to call
        '''
        if self._auth_error is not None:
            return _FAILED
        try:
            result = await self._loop.run_in_executor(
                None, lambda: func(*args, **kwargs)
            )
            self._last_ok_ms = int(time.time() * 1000)
            return result
        except SpotifyOauthError as e:
            # Caught BEFORE SpotifyBaseException, of which it is a subclass: only
            # this branch can tell "the grant is gone" from "the API said no".
            await self._note_auth_failure(e)
            return _FAILED
        except (SpotifyBaseException, requests.exceptions.RequestException, OSError) as e:
            # SpotifyBaseException → SpotifyException (API 4xx/5xx), the one
            # subclass left once SpotifyOauthError is handled above.
            # RequestException → connection/timeout from the underlying requests
            # client, OSError → low-level socket errors that sometimes escape
            # requests.
            logger.error("Spotify API call failed: %s — %s: %s", func.__name__, type(e).__name__, e)
            return _FAILED

    async def _note_auth_failure(self, error: SpotifyOauthError) -> None:
        '''
        Decides whether an OAuth error is terminal and, if so, latches this player
        off and tells the dashboard.
        Arguments:
            error (SpotifyOauthError): The exception spotipy raised.
        '''
        code = getattr(error, "error", None) or ""
        message = str(error)
        # NonInteractiveSpotifyOAuth raises with no `error` code, so match it by
        # message: an unusable cache is exactly as terminal as invalid_grant.
        terminal = (code in _TERMINAL_OAUTH_ERRORS
                    or "No usable Spotify token cache" in message)
        if not terminal:
            logger.error("Spotify OAuth error, treated as transient: %s: %s",
                         code or "?", message)
            return

        if code == "invalid_grant":
            reason = "Valtuutus on vanhentunut tai peruttu — tunnistaudu uudelleen"
        elif code in ("invalid_client", "unauthorized_client"):
            reason = "Sovelluksen tunnukset eivät kelpaa (SPOTIFY_CLIENT_ID / _SECRET)"
        elif code == "invalid_scope":
            reason = "Valtuutuksen oikeudet eivät riitä — tunnistaudu uudelleen"
        else:
            reason = "Tallennettua valtuutusta ei voi käyttää — tunnistaudu uudelleen"

        if self._auth_error == reason:
            return
        self._auth_error = reason
        logger.error(
            "Spotify authorization is no longer valid (%s): %s — polling stopped "
            "until it is renewed", code or "?", message,
        )
        await self._notify_auth_change()

    async def _notify_auth_change(self) -> None:
        '''
        Tells the registered listener the grant's validity changed.  A failure here
        must never propagate: the player's own state is already correct, and the
        broadcast is only how the dashboard finds out sooner.
        '''
        if self._auth_listener is None:
            return
        try:
            await self._auth_listener()
        except Exception as e:
            logger.warning("Could not broadcast the Spotify auth state: %s", e)

    # ── Controls ──────────────────────────────────────────────────

    async def play(self) -> None:
        '''Starts playback for a claim, which sends the state itself.'''
        if self._claimed:
            await self._call_spotify(
                self._spotify.start_playback, device_id=self._current_device_id)

    async def set_playing(self, playing: bool) -> None:
        def changed(playback: dict) -> bool:
            return bool(playback.get("is_playing")) == playing

        await self._command(
            self._spotify.start_playback if playing else self._spotify.pause_playback, changed)

    async def skip_forward(self) -> None:
        await self._skip(self._spotify.next_track)

    async def skip_backward(self) -> None:
        await self._skip(self._spotify.previous_track)

    async def _skip(self, func) -> None:
        '''
        Skips, and returns once the displays have been sent the track it led to.
        Arguments:
            func (callable): spotipy's next_track or previous_track.
        '''
        song_id = self._song_id
        progress_ms = (self._song_details or {}).get("progress_ms") or 0

        def changed(playback: dict) -> bool:
            # Progress that went back is the same track started over: it is next in
            # the queue too, or repeated.
            return (playback["item"].get("id") != song_id
                    or (playback.get("progress_ms") or 0) < progress_ms)

        await self._command(func, changed)

    async def set_progress(self, progress_ms: int) -> None:
        if progress_ms < 0:
            return

        def changed(playback: dict) -> bool:
            return abs((playback.get("progress_ms") or 0) - progress_ms) < _SEEK_SLACK_MS

        await self._command(self._spotify.seek_track, changed, position_ms=progress_ms)

    async def _command(self, func, changed, **kwargs) -> None:
        '''
        Gives Spotify a command, waits for its state to show it and sends that state
        to the displays.  Until then nothing is sent: what Spotify still reports is
        the state before the command, which the displays have already moved on from.
        A command that fails sends the state as it is.  Commands given while one is
        settling join it: one state goes out, after the last, and all return then.
        Arguments:
            func (callable): The spotipy method to call.
            changed (callable): Whether a playback document shows the command done.
            kwargs: The method's arguments besides the device.
        '''
        if not self._claimed:
            return
        in_burst = not self._settled.is_set()
        self._settled.clear()
        self._command_epoch += 1
        epoch = self._command_epoch
        try:
            async with self._command_lock:
                result = await self._call_spotify(
                    func, device_id=self._current_device_id, **kwargs)
            if result is _FAILED:
                playback = await self._read_playback()
            else:
                playback = await self._read_settled(changed, epoch, in_burst)
            async with self._state_lock:
                if epoch == self._command_epoch and playback is not _FAILED:
                    await self._apply_playback(playback)
        finally:
            # Also when cancelled with its display's connection, or the polls
            # would never start again.
            if epoch == self._command_epoch:
                self._settled.set()
        await self._settled.wait()

    async def _read_settled(self, changed, epoch: int, in_burst: bool):
        '''
        Reads Spotify's state until it shows a command done.  Returns it, the last
        one read when _SETTLE_LIMIT_S is up, or _FAILED when a later command has
        taken over or nothing could be read.
        Arguments:
            changed (callable): Whether a playback document shows the command done.
            epoch (int): The command's number.
            in_burst (bool): Whether it followed another still settling.
        '''
        deadline = self._loop.time() + _SETTLE_LIMIT_S
        if in_burst:
            await asyncio.sleep(_BURST_SETTLE_S)
        while True:
            playback = await self._read_playback()
            if epoch != self._command_epoch:
                return _FAILED
            # Nothing playing is no answer yet: Spotify can report that between tracks.
            if (playback is not _FAILED and playback and playback.get("item")
                    and changed(playback)):
                return playback
            if self._loop.time() >= deadline:
                # The end of the queue looks like this too.
                logger.info("Spotify's state did not change within %.0f s of a command",
                            _SETTLE_LIMIT_S)
                return playback
            await asyncio.sleep(_SETTLE_POLL_S)

    # ── Polling / state ───────────────────────────────────────────

    async def _update_state(self) -> None:
        '''
        Guarded entry point for a state refresh.  Skips if a refresh is already
        running: the poll timer, a new grant and a new target device all call it,
        and the run in progress (or the next tick) reflects the latest state.
        Skips too while a command settles: _command sends the state then.
        '''
        if self._auth_error is not None:
            # Latched off by a terminal OAuth failure. The scheduler keeps firing;
            # this is where the poll stops costing anything.
            return
        if self._state_lock.locked() or not self._settled.is_set():
            return
        async with self._state_lock:
            epoch = self._command_epoch
            playback = await self._read_playback()
            # Read before a command given meanwhile, so out of date.
            if playback is _FAILED or epoch != self._command_epoch:
                return
            await self._apply_playback(playback)

    async def _read_playback(self):
        '''Spotify's playback document, None when nothing plays, or _FAILED.'''
        # No `market`: with a user token Spotify filters by the account's own
        # country, which takes priority over the parameter anyway.
        return await self._call_spotify(
            self._spotify.current_playback, additional_types="episode"
        )

    async def _apply_playback(self, playback: dict | None) -> None:
        '''
        Takes Spotify's state as the player's own, under _state_lock: claims or
        releases media control by it, and sends it to the displays while claimed.
        Arguments:
            playback (dict | None): The playback document, None when nothing plays.
        '''
        # While claimed, the previous observation was on the target device, so
        # this is "was Spotify playing HERE when it let go" — read before the
        # fields below overwrite it with the new device's state.
        was_playing = self._is_playing

        if playback is None or playback.get("item") is None:
            self._current_device_id = None
            self._is_playing = False
            if self._claimed:
                await self._media_manager.release_playback(was_playing=was_playing)
                self._claimed = False
            self._set_poll_interval(self._POLL_IDLE)
            return

        device = playback["device"]
        new_device_id = device["id"]
        if new_device_id != self._current_device_id:
            logger.debug("Spotify playback device changed: %s", new_device_id)
        self._current_device_id = new_device_id
        self._is_playing = playback["is_playing"]

        item = playback["item"]
        song_changed = item.get("id") != self._song_id
        if song_changed:
            self._song_id = item.get("id")

        self._song_details = item
        self._song_details["progress_ms"] = playback.get("progress_ms", 0)

        on_target = self._current_device_id == self._target_device_id

        if on_target and not self._claimed:
            logger.info("Spotify device on target, claiming media control: %s", self._current_device_id)
            self._claimed = True
            await self._media_manager.claim_media_control(player=self)
            self._set_poll_interval(self._POLL_ACTIVE)
        elif not on_target and self._claimed:
            logger.info("Spotify device left target, releasing playback: %s", self._current_device_id)
            await self._media_manager.release_playback(was_playing=was_playing)
            self._claimed = False
            self._set_poll_interval(self._POLL_IDLE)

        if self._claimed:
            if song_changed:
                logger.info("Track changed: %s", item.get('name'))
                await self._stream_name()
                await self._stream_artists()
                await self._stream_duration()
                await self._stream_image()
            await self._stream_progress()
            await self._stream_play_state()

    def _set_poll_interval(self, seconds: int) -> None:
        if seconds == self._poll_interval:
            return
        self._poll_interval = seconds
        self._scheduler.reschedule_job(
            job_id="spotify_updater", trigger="interval", seconds=seconds
        )
        logger.debug("Spotify poll interval set to %ds", seconds)

    # ── Streaming ─────────────────────────────────────────────────

    async def _stream_progress(self, client=None) -> None:
        await self._send(protocol.MEDIA_STREAM_PROGRESS,
                         struct.pack("!I", self._song_details["progress_ms"]), client)

    async def _stream_duration(self, client=None) -> None:
        await self._send(protocol.MEDIA_STREAM_DURATION,
                         struct.pack("!I", self._song_details.get("duration_ms", 0)), client)

    async def _stream_name(self, client=None) -> None:
        await self._send_text(protocol.MEDIA_STREAM_NAME, self._song_details.get("name", ""), client)

    @staticmethod
    def _artist_text(item: dict) -> str:
        '''
        Builds the artist line for one playback item: the joined artist names, or
        the show name for a podcast episode (which carries no artists at all).
        Shared by the media stream and the Options view's device scan so both
        describe the same item identically.
        Arguments:
            item (dict): A Spotify track or episode object.
        '''
        if item.get("type", "track") == "episode":
            show = item.get("show") or {}
            return show.get("name", "")
        artists = item.get("artists") or []
        return ", ".join(a.get("name", "") for a in artists)

    @staticmethod
    def _image_url(item: dict) -> str | None:
        '''
        Picks the highest-resolution cover image for one playback item, or None
        when it has none.  Spotify orders images widest-first, so images[0] is
        normally the largest; choosing by pixel area is robust to any ordering or
        size quirks and falls back to the first when the sizes are null.
        Arguments:
            item (dict): A Spotify track or episode object.
        '''
        if item.get("type", "track") == "episode":
            images = item.get("images") or []
            if not images:
                show = item.get("show") or {}
                images = show.get("images") or []
        else:
            album = item.get("album") or {}
            images = album.get("images") or []

        if not images:
            return None
        best = max(
            images,
            key=lambda image: (image.get("width") or 0) * (image.get("height") or 0),
        )
        return best.get("url") or images[0].get("url") or None

    async def _stream_artists(self, client=None) -> None:
        await self._send_text(protocol.MEDIA_STREAM_ARTISTS,
                              self._artist_text(self._song_details), client)

    async def _stream_image(self, client=None) -> None:
        await self._send_cover(self._image_url(self._song_details), client)

    async def _stream_play_state(self, client=None) -> None:
        await self._send(protocol.MEDIA_IS_PLAYING, struct.pack("!B", self._is_playing), client)

    async def stream_everything(self, client=None) -> None:
        if self._song_details is None:
            return
        await self._stream_play_state(client=client)
        await self._stream_name(client=client)
        await self._stream_artists(client=client)
        await self._stream_duration(client=client)
        await self._stream_progress(client=client)
        await self._stream_image(client=client)

    async def stream_next(self, client=None) -> None:
        '''
        Sends the head of Spotify's queue as MEDIA_NEXT, empty when nothing is
        queued.  Read only when a display asks, not on every poll
        (media_service/CLAUDE.md).  Nothing is sent when the queue could not be
        read, and the display keeps what it knew.  Like probe_playback, an
        independent read that does not take _state_lock.
        Arguments:
            client (StreamWriter | None): The client that asked.
        '''
        if not self._claimed:
            return
        queue = await self._call_spotify(self._spotify.queue)
        if queue is _FAILED or not isinstance(queue, dict):
            return
        upcoming = [item for item in queue.get("queue") or [] if item][:_NEXT_ITEMS]
        await self._send_next(
            [(item.get("name") or "", self._artist_text(item), self._image_url(item) or "",
              item.get("duration_ms") or 0) for item in upcoming], client)
