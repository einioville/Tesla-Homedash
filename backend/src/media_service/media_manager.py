from __future__ import annotations

import asyncio
import struct
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from .radio_player import RadioPlayer
    from .spotify_player import SpotifyPlayer

import logging

from ..server.server import Server
from ..utils import protocol
from ..utils.config_parser import Config
from .base_media_player import BaseMediaPlayer

logger = logging.getLogger("media_service.media_manager")


class MediaManager:
    def __init__(self, server: Server, config: Config):
        from .radio_player import RadioPlayer
        from .spotify_player import SpotifyPlayer
        self.__radio_player: RadioPlayer = RadioPlayer(media_manager=self, config=config)
        self.__spotify_player: SpotifyPlayer = SpotifyPlayer(media_manager=self, config=config)
        self.__active_player: BaseMediaPlayer | None = None
        self.__server = server
        self.__config = config
        # Snapshot of the media block, re-read by apply_config_media().
        self.__autoplay_radio: bool = False
        self.__resume_radio_after_spotify: bool = False
        self.apply_config_media()
        # Whether the radio was audibly playing at the moment Spotify took over.
        # "Resume" means putting back what Spotify interrupted, so a radio that
        # was silent before Spotify is never started by Spotify ending.
        self.__radio_interrupted: bool = False

    def apply_config_spotify(self) -> None:
        '''Forwards a config change to the Spotify player (the target device).'''
        self.__spotify_player.apply_config()

    def apply_config_media(self) -> None:
        '''
        Re-snapshots the media block (radio autoplay at startup, resuming the radio
        after Spotify).  Neither needs anything restarted: autoplay is consulted
        once per process start, and the resume flag at the next release.
        '''
        media = self.__config.media_config
        self.__autoplay_radio = bool(media.get("autoplayRadio"))
        self.__resume_radio_after_spotify = bool(media.get("resumeRadioAfterSpotify"))

    async def set_playing(self, request: bytes, client) -> None:
        '''
        Plays or pauses, then answers MEDIA_COMMAND_DONE.
        Arguments:
            request (bytes): MEDIA_PAUSE_PLAY's payload.
            client (StreamWriter): The client that asked.
        '''
        if len(request) < 5:
            logger.warning("MEDIA_PAUSE_PLAY: payload too short (%d bytes)", len(request))
            return
        playing = request[4] != 0
        logger.debug("Media command: %s", "play" if playing else "pause")
        await self.__run_command(lambda player: player.set_playing(playing), request, client)

    async def skip_forward(self, request: bytes, client) -> None:
        '''
        Skips to the next track or station, then answers MEDIA_COMMAND_DONE.
        Arguments:
            request (bytes): MEDIA_SKIP's payload.
            client (StreamWriter): The client that asked.
        '''
        logger.debug("Media command: skip_forward")
        await self.__run_command(lambda player: player.skip_forward(), request, client)

    async def skip_backward(self, request: bytes, client) -> None:
        '''
        Skips to the previous track or station, then answers MEDIA_COMMAND_DONE.
        Arguments:
            request (bytes): MEDIA_SKIP_BACKWARD's payload.
            client (StreamWriter): The client that asked.
        '''
        logger.debug("Media command: skip_backward")
        await self.__run_command(lambda player: player.skip_backward(), request, client)

    async def __run_command(self, command, request: bytes, client) -> None:
        '''
        Gives the active player a display's command and tells the display when it is
        over.  The player has sent the state it led to by then, or nothing when it
        failed: the display has shown its own guess since the tap, and settles on
        what it was last sent.
        Arguments:
            command (callable): Takes the player and returns the command's coroutine.
            request (bytes): The command's payload, opening with the display's number
                for it, which the answer echoes.
            client (StreamWriter): The client that asked.
        '''
        try:
            if self.__active_player:
                await command(self.__active_player)
        finally:
            await self.__server.send_to(
                client, protocol.frame(protocol.MEDIA_COMMAND_DONE, request[:4]))

    async def send_next(self, client) -> None:
        '''
        Answers MEDIA_GET_NEXT: the active player sends what plays next to the
        client that asked.
        Arguments:
            client (StreamWriter): The client that asked.
        '''
        if self.__active_player:
            await self.__active_player.stream_next(client=client)

    async def stream_data(
        self, data: bytes, player: BaseMediaPlayer, client=None
    ) -> None:
        '''
        Routes a framed media packet to the network.  Only the currently
        active player's packets are sent — packets from a non-active player
        (e.g. radio left as a fallback while Spotify is claimed) are dropped.
        Arguments:
            data (bytes): Pre-framed packet (built via protocol.frame).
            player (BaseMediaPlayer): The player that produced the packet.
            client: Optional StreamWriter; when provided, the packet is sent
                only to that client (used by stream_everything for new
                connections).  When None, broadcasts to all clients.
        '''
        if player != self.__active_player:
            return
        if client is None:
            await self.__server.broadcast(data)
        else:
            await self.__server.send_to(client, data)

    async def set_progress(self, progress_ms: int) -> None:
        logger.debug("Media command: set_progress")
        if self.__active_player:
            await self.__active_player.set_progress(progress_ms=progress_ms)

    async def claim_media_control(self, player: BaseMediaPlayer) -> None:
        '''
        Stops the current active player and hands control to the claiming player.
        Playback is started automatically on the new player.
        Arguments:
            player (BaseMediaPlayer): The player claiming control
        '''
        if self.__active_player and self.__active_player != player:
            # Read before stop(): afterwards the radio is silent by definition.
            if (player is self.__spotify_player
                    and self.__active_player is self.__radio_player):
                self.__radio_interrupted = self.__radio_player.is_playing()
            await self.__active_player.stop()
        self.__active_player = player
        logger.info("Media control claimed by %s", player.__class__.__name__)
        await self.__active_player.play()
        await self.__stream_media_type()
        await self.__active_player.stream_everything(client=None)

    async def release_playback(self, was_playing: bool = False) -> None:
        '''
        Releases the current player and loads the default media player.  The
        radio stays silent unless resumeRadioAfterSpotify is on AND both halves
        of "resume" hold: Spotify interrupted a playing radio, and Spotify itself
        was still playing when it let go.  The second condition is what keeps a
        Spotify paused at night from starting the radio twenty minutes later,
        when its Connect session times out.
        Arguments:
            was_playing (bool): Whether Spotify was playing on the target device
                at its last observation before the release.
        '''
        interrupted = self.__radio_interrupted
        self.__radio_interrupted = False
        logger.info("Playback released, loading default radio player")
        await self.load_default_media_player()
        if self.__resume_radio_after_spotify and interrupted and was_playing:
            logger.info("Resuming the radio Spotify interrupted")
            await self.__play_radio()

    async def load_default_media_player(self) -> None:
        '''
        Loads the default radio player without starting playback; the radio
        stays silent until __play_radio() starts it.
        '''
        if self.__active_player:
            await self.__active_player.stop()
        self.__active_player = self.__radio_player
        await self.__radio_player.load_player()
        await self.__stream_media_type()
        await self.__active_player.stream_everything(client=None)
        logger.info("Default radio player loaded")

    async def __play_radio(self) -> None:
        '''Starts the radio and streams its whole state to every client.'''
        await self.__radio_player.play()
        await self.__radio_player.stream_everything(client=None)

    async def __stream_media_type(self, client=None) -> None:
        media_type = protocol.MEDIA_TYPE_RADIO
        if self.__active_player == self.__radio_player:
            media_type = protocol.MEDIA_TYPE_RADIO
        elif self.__active_player == self.__spotify_player:
            media_type = protocol.MEDIA_TYPE_SPOTIFY

        packet = protocol.frame(
            protocol.MEDIA_STREAM_TYPE, struct.pack("!B", media_type)
        )
        if client is None:
            await self.__server.broadcast(packet)
        else:
            await self.__server.send_to(client, packet)

    async def stream_everything(self, client) -> None:
        '''
        Snapshots the current media-player state (active player type plus
        all per-player fields) into a single new client.  No-op when no
        player has been initialised yet.
        Arguments:
            client: StreamWriter for the new connection.
        '''
        if self.__active_player:
            await self.__stream_media_type(client=client)
            await self.__active_player.stream_everything(client=client)

    async def run(self) -> None:
        '''
        Starts the media manager: launches Spotify polling and loads the
        default radio player, playing it when media.autoplayRadio is on.
        '''
        logger.info("MediaManager starting")
        await self.__spotify_player.run()
        await self.load_default_media_player()
        if self.__autoplay_radio:
            logger.info("Starting the radio (autoplayRadio)")
            await self.__play_radio()

    def set_spotify_auth_listener(self, listener) -> None:
        '''
        Registers the coroutine the Spotify player awaits when its grant's validity
        changes, so SpotifyAuthService can re-broadcast the status immediately.
        Arguments:
            listener (callable): Zero-argument coroutine function.
        '''
        self.__spotify_player.set_auth_listener(listener)

    def spotify_auth_error(self) -> str | None:
        '''
        The Finnish reason the Spotify grant is unusable, or None while it works.
        Reported by the player, which is the only part that actually talks to
        Spotify — a cache file on disk proves nothing about whether it is accepted.
        '''
        return self.__spotify_player.spotify_auth_error_reason()

    async def refresh_spotify_auth(self) -> None:
        '''
        Forwards a completed re-authorization to the Spotify player.  Separate
        from apply_config_spotify(), which only re-reads the target device: a new
        grant is not a config change, and the player has to ACT on it (poll now) rather
        than re-snapshot a value.
        '''
        await self.__spotify_player.refresh_auth()

    async def probe_spotify_playback(self) -> dict | None:
        '''
        Asks the Spotify player what is playing on ANY Connect device, for the
        Options view's device scan.  Forwarded so that all Spotify API access
        stays in the player, behind its auth latch and executor.
        '''
        return await self.__spotify_player.probe_playback()

    async def list_spotify_devices(self) -> list | None:
        '''
        Lists the available Spotify Connect devices, or None when the call failed.
        Used to resolve the configured device id to a display name and to tell
        whether that device is reachable right now.
        '''
        return await self.__spotify_player.list_devices()

    async def spotify_current_user(self) -> dict | None:
        '''
        Reads the signed-in Spotify account ({"id", "displayName", "email"}), or
        None when the call failed.  For the grant record SpotifyAuthService writes
        after an exchange.
        '''
        return await self.__spotify_player.current_user()

    def spotify_target_device_id(self) -> str:
        '''The Connect device id the Spotify player currently claims from.'''
        return self.__spotify_player.target_device_id()

    async def stop_other_playback(self) -> bool:
        '''
        Silences whatever is playing locally so a Spotify device scan can be
        heard.  The scan asks the user to start playback on the device they want
        to select, which is impossible to judge over the radio — and the radio is
        exactly what is playing whenever Spotify has not claimed control.

        A no-op when Spotify is already active (there is nothing else to stop)
        or when no player has been loaded at all.

        Returns True only when a non-Spotify player that was ACTUALLY PLAYING
        was stopped — i.e. when there is something for resume_default_playback()
        to bring back.  A loaded-but-silent radio must not be started by the end
        of a scan the user never heard anything through.
        '''
        if self.__active_player is None or self.__active_player is self.__spotify_player:
            return False

        was_playing = (
            self.__radio_player.is_playing()
            if self.__active_player is self.__radio_player
            else False
        )
        logger.info(
            "Stopping %s for a Spotify device scan (was playing: %s)",
            self.__active_player.__class__.__name__, was_playing,
        )
        await self.__active_player.stop()
        # RadioPlayer.stop() produces no VLC state event (there is no
        # MediaPlayerStopped case in its handler), so without this re-stream
        # MEDIA_IS_PLAYING would keep claiming 1 over silence: the media card
        # shows a pause icon, and the next transport tap does the opposite of
        # what that icon says.  Every other caller of stop() re-streams too.
        await self.__active_player.stream_everything(client=None)
        return was_playing

    async def resume_default_playback(self) -> None:
        '''
        Restarts the radio a Spotify device scan silenced;
        SpotifyDeviceService.__resume_playback lists the scan endings that call it.

        RadioPlayer.play() reloads the stream itself when no media is set, which
        is exactly the state stop() left it in.
        '''
        if self.__active_player is self.__spotify_player:
            # Spotify claimed control while the scan ran, which is what the scan
            # was arranging; the radio under it must stay silent.
            logger.debug("Not resuming the radio: Spotify holds playback")
            return
        if self.__active_player is not self.__radio_player:
            await self.load_default_media_player()
        logger.info("Resuming radio playback after a Spotify device scan")
        await self.__play_radio()

    def health(self) -> dict:
        '''Reports which player currently owns playback.'''
        if self.__active_player is self.__spotify_player:
            return {"state": "ok", "detail": "Spotify"}
        if self.__active_player is self.__radio_player:
            return {"state": "ok", "detail": "Radio"}
        return {"state": "warn", "detail": "Ei aktiivista soitinta"}

    def radio_health(self) -> dict:
        '''The radio's standing and settings, for the Järjestelmän tila card.'''
        info = self.__radio_player.describe()
        active = self.__active_player is self.__radio_player
        if info["error"]:
            state, detail = "warn", info["error"]
        elif not active:
            state, detail = "ok", "Spotify ohjaa toistoa"
        else:
            state, detail = "ok", "Soi" if self.__radio_player.is_playing() else "Pysäytetty"
        return {"state": state, "detail": detail, "last_ok_ms": info["last_ok_ms"], "config": [
            ["Asema", info["channel"]],
            ["Asemia", str(info["stations"])],
            ["Käynnistys", "Soi heti" if self.__autoplay_radio else "Hiljaa"],
            ["Spotifyn jälkeen", "Jatkaa" if self.__resume_radio_after_spotify else "Hiljaa"],
        ]}

    def spotify_state(self) -> dict:
        '''The Spotify player's polling and playback facts, plus whether it owns playback.'''
        return {**self.__spotify_player.describe(),
                "active": self.__active_player is self.__spotify_player}

    def get_run_task(self) -> asyncio.Task:
        '''
        Returns an asyncio Task that starts the media manager.
        '''
        return asyncio.create_task(self.run())
