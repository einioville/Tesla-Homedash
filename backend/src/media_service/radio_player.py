import asyncio
import logging
import struct
import time
from concurrent.futures import ThreadPoolExecutor

import aiohttp
import vlc

from ..utils import protocol
from ..utils.config_parser import Config
from .base_media_player import BaseMediaPlayer
from .media_manager import MediaManager

logger = logging.getLogger("media_service.radio_player")

# A libVLC call slower than this is logged; the usual one takes milliseconds.
SLOW_VLC_CALL_S = 2.0
# A display's play waits this long for VLC to open the stream before it is answered.
PLAY_LIMIT_S = 8.0


class RadioPlayer(BaseMediaPlayer):
    def __init__(self, media_manager: MediaManager, config: Config):
        super().__init__(media_manager=media_manager)

        self.__vlc = vlc.Instance(
            "--no-video",
            "--quiet",
            "--network-caching=5000",
        )
        self.__vlc_player = self.__vlc.media_player_new()

        self.__event_manager = self.__vlc_player.event_manager()
        self.__event_manager.event_attach(
            vlc.EventType.MediaPlayerPaused, self.__on_vlc_event
        )
        self.__event_manager.event_attach(
            vlc.EventType.MediaPlayerPlaying, self.__on_vlc_event
        )
        self.__event_manager.event_attach(
            vlc.EventType.MediaPlayerMediaChanged, self.__on_vlc_event
        )
        self.__event_manager.event_attach(
            vlc.EventType.MediaPlayerEncounteredError, self.__on_vlc_event
        )
        self.__event_manager.event_attach(
            vlc.EventType.MediaPlayerEndReached, self.__on_vlc_event
        )

        # Retained so a station change can be remembered (__remember_channel).
        self.__config = config
        self.__media_ids = config.radio_media_ids
        self.__channels = list(self.__media_ids.keys())
        self.__channel = self.__initial_channel()
        self.__channel_index = self.__channels.index(self.__channel)

        self.__stream_url: str | None = None
        # Each station's cover URL, None for one without, kept from its last lookup:
        # a display shows a skip's cover before the station's own lookup answers.
        self.__covers: dict[str, str | None] = {}
        # Why the last station lookup failed, or None after one that worked, and
        # when one last worked (epoch ms); the status view's Radio card reads both.
        self.__fetch_error: str | None = None
        self.__last_ok_ms: int | None = None

        # Flag to prevent restart loops when intentionally stopped
        self.__intentional_stop = False

        self.__async_loop = asyncio.get_running_loop()
        # Every libVLC player call runs here, in order (__vlc_call).
        self.__vlc_thread = ThreadPoolExecutor(max_workers=1, thread_name_prefix="radio-vlc")
        # Held through a load and by every other player call, so a burst of skips
        # tunes once to the station it ends on, and a stop or pause waits for the
        # load before it rather than being undone by its play.
        self.__tuning = asyncio.Lock()
        # The station whose stream is in VLC; None when nothing is loaded.
        self.__loaded: str | None = None

    def __initial_channel(self) -> str:
        '''
        The station to start on: the one last tuned to, else the
        defaultRadioStation of a config.json written before the station was
        remembered, else the first configured.  A name that is not (or no longer)
        a radioMediaIds key is skipped rather than raising, so renaming a station
        in config.json cannot stop the backend from starting.
        '''
        for candidate in (self.__config.media_config.get("lastRadioStation"),
                          self.__config.get("defaultRadioStation")):
            if candidate in self.__channels:
                return candidate
        return self.__channels[0]

    def __remember_channel(self) -> None:
        '''
        Saves the current station as media.lastRadioStation, so the radio comes
        back on it after a restart.  (After Spotify it already does: the release
        reloads whatever station is current.)

        Written straight through Config, not ConfigService: this is state the radio
        owns, not a setting (in no schema, always a radioMediaIds key).  Saved at
        once rather than debounced, so a power cut cannot lose the station
        (media_service/CLAUDE.md).  A failed save is logged and the station still
        changes; the value stays in memory and rides along with the next
        successful save.
        '''
        if self.__config.media_config.get("lastRadioStation") == self.__channel:
            return
        self.__config.set("media.lastRadioStation", self.__channel)
        try:
            self.__config.save()
        except OSError as e:
            logger.warning("Could not save the radio station %s: %s", self.__channel, e)

    def __on_vlc_event(self, event) -> None:
        '''
        VLC event callback, runs on a VLC thread so it schedules
        async work back onto the main event loop.
        Arguments:
            event (vlc.Event): The VLC event that triggered the callback
        '''
        match event.type:
            case vlc.EventType.MediaPlayerPaused:
                self.__async_loop.call_soon_threadsafe(
                    asyncio.create_task, self.__stream_play_state()
                )

            case vlc.EventType.MediaPlayerPlaying:
                self.__async_loop.call_soon_threadsafe(
                    asyncio.create_task, self.__stream_play_state()
                )

            case vlc.EventType.MediaPlayerMediaChanged:
                self.__async_loop.call_soon_threadsafe(
                    asyncio.create_task, self.__stream_channel_name()
                )
                self.__async_loop.call_soon_threadsafe(
                    asyncio.create_task, self.__stream_channel_image()
                )

            case vlc.EventType.MediaPlayerEncounteredError:
                logger.warning("VLC playback error, attempting restart")
                if not self.__intentional_stop:
                    self.__async_loop.call_soon_threadsafe(
                        asyncio.create_task, self.__reload_and_play()
                    )

            case vlc.EventType.MediaPlayerEndReached:
                logger.info("VLC stream ended, attempting restart")
                if not self.__intentional_stop:
                    self.__async_loop.call_soon_threadsafe(
                        asyncio.create_task, self.__reload_and_play()
                    )

    async def __reload_and_play(self) -> None:
        self.__loaded = None
        try:
            await self.play()
        except (aiohttp.ClientError, asyncio.TimeoutError, OSError) as e:
            logger.debug("Failed to reload radio stream: %s: %s", type(e).__name__, e)

    async def __vlc_call(self, func, *args):
        '''
        Runs a libVLC player call on the radio's own thread.  stop() and
        set_media() join VLC's input thread, which can sit inside VLC for ~30 s
        (seen right after a skip that followed another by a second); on the event
        loop that froze the whole backend, every display's commands included.  One
        thread keeps the calls in the order they were made.
        Arguments:
            func (callable): A bound vlc.MediaPlayer method.
            args: Its arguments.
        '''
        def timed():
            started = time.monotonic()
            result = func(*args)
            elapsed = time.monotonic() - started
            if elapsed > SLOW_VLC_CALL_S:
                logger.warning("libVLC %s took %.1f s", func.__name__, elapsed)
            return result

        return await self.__async_loop.run_in_executor(self.__vlc_thread, timed)

    async def __look_up(self, channel: str) -> dict:
        '''
        Reads a station's media document from the Nelonen Media API and keeps its
        cover URL.  Raises what aiohttp or the JSON decoder does.
        Arguments:
            channel (str): A radioMediaIds key.
        '''
        async with aiohttp.ClientSession() as session:
            async with session.get(
                "https://mcc.nm-ovp.nelonenmedia.fi/v2/media/"
                + str(self.__media_ids[channel]),
                timeout=aiohttp.ClientTimeout(total=10),
            ) as response:
                response.raise_for_status()
                data = await response.json()

        media = (
            data.get("clip", {})
                .get("playback", {})
                .get("media", {})
        )
        self.__covers[channel] = self.__pick_cover(
            media.get("images", {}).get("square", {})
        )
        return media

    async def __fetch_cover(self, channel: str) -> None:
        '''
        Looks a station up for its cover alone.  A failure leaves the cover
        unknown, to be looked up at the next ask.
        Arguments:
            channel (str): A radioMediaIds key.
        '''
        try:
            await self.__look_up(channel)
        except (aiohttp.ClientError, asyncio.TimeoutError, ValueError) as e:
            logger.warning("Failed to fetch the cover of %s: %s: %s", channel, type(e).__name__, e)

    async def __fetch_radio_station(self, channel: str) -> None:
        '''
        Looks a station up to tune to it.
        Arguments:
            channel (str): A radioMediaIds key.
        '''
        self.__stream_url = None
        try:
            media = await self.__look_up(channel)
            self.__stream_url = media.get("streamUrls", {}).get("audioHls", {}).get("url")
            if not self.__stream_url:
                logger.warning("Nelonen API response missing streamUrls.audioHls.url for %s", channel)
                self.__fetch_error = "Asemalle ei löytynyt lähetystä"
            else:
                self.__fetch_error = None
                self.__last_ok_ms = int(time.time() * 1000)
        except (aiohttp.ClientError, asyncio.TimeoutError, ValueError) as e:
            # ValueError covers JSON decode errors from response.json()
            logger.warning("Failed to fetch radio station data for %s: %s: %s", channel, type(e).__name__, e)
            self.__fetch_error = "Aseman tietoja ei saatu"

    @staticmethod
    def __pick_cover(square: dict, target: int = 720) -> str | None:
        '''
        Picks the square cover closest to the target width from the Nelonen image
        map (keys like "576x576" -> url). The API offers several square sizes; the
        720x720 one is the sweet spot — large enough for the fullscreen view but
        not needlessly heavy like the bigger variants. Returns the exact target
        when present, else the nearest available size.
        Arguments:
            square (dict): The images.square map (size-string -> URL) from the API.
            target (int): Preferred square width in pixels.
        '''
        best_url = None
        best_diff = None
        for size, url in square.items():
            if not url:
                continue
            try:
                width = int(str(size).split("x", 1)[0])
            except (ValueError, IndexError):
                continue
            diff = abs(width - target)
            if best_diff is None or diff < best_diff:
                best_diff = diff
                best_url = url
        return best_url

    async def load_player(self) -> None:
        '''
        Fetches the current channel stream and loads it into VLC
        without starting playback.
        '''
        async with self.__tuning:
            await self.__load()

    async def __load(self) -> None:
        '''
        load_player() under __tuning: the station is read once, so a skip during
        the fetch leaves this load whole and the next one tunes to it.
        '''
        channel = self.__channel
        logger.info("Loading radio player for channel: %s", channel)
        await self.__unload()

        await self.__fetch_radio_station(channel)

        if self.__stream_url:
            media = self.__vlc.media_new(self.__stream_url)
            await self.__vlc_call(self.__vlc_player.set_media, media)
            self.__loaded = channel

    async def __unload(self) -> None:
        '''Stops VLC and empties it, under __tuning.'''
        self.__loaded = None
        self.__intentional_stop = True
        try:
            await self.__vlc_call(self.__vlc_player.stop)
            await self.__vlc_call(self.__vlc_player.set_media, None)
        finally:
            self.__intentional_stop = False

    async def stop(self) -> None:
        async with self.__tuning:
            await self.__unload()
        logger.debug("Radio player stopped")

    def describe(self) -> dict:
        '''
        The station, the station count, the last lookup's failure and when a
        lookup last worked, for the status view.
        '''
        return {"channel": self.__channel, "stations": len(self.__channels),
                "error": self.__fetch_error, "last_ok_ms": self.__last_ok_ms}

    def is_playing(self) -> bool:
        '''
        Whether VLC is currently producing audio.

        Read before the radio is stopped for a Spotify device scan or a Spotify
        claim: resuming afterwards must not START audio that was not playing to
        begin with, and only VLC knows which it was.  Synchronous — it reads a
        libVLC flag and awaits nothing.
        '''
        return bool(self.__vlc_player.is_playing())

    async def play(self) -> None:
        '''Plays the current station, loading it first unless it is already in VLC.'''
        async with self.__tuning:
            if self.__loaded != self.__channel:
                await self.__load()
            await self.__vlc_call(self.__vlc_player.play)
            logger.debug("Radio playback started for channel: %s", self.__loaded)

    async def set_playing(self, playing: bool) -> None:
        if playing:
            await self.play()
        else:
            async with self.__tuning:
                await self.__vlc_call(self.__vlc_player.set_pause, 1)
        # VLC takes either up on its own thread.  A station that would not load is
        # not waited for.
        deadline = self.__async_loop.time() + PLAY_LIMIT_S
        while (self.is_playing() != playing and self.__async_loop.time() < deadline
               and (self.__loaded or self.__tuning.locked())):
            await asyncio.sleep(0.1)
        await self.__stream_play_state()

    async def skip_forward(self) -> None:
        await self.__skip(1, "next")

    async def skip_backward(self) -> None:
        await self.__skip(-1, "previous")

    async def __skip(self, step: int, label: str) -> None:
        '''
        Moves to a neighbouring station and plays it.  Its name and cover go to
        the displays at once, before the stream loads.
        Arguments:
            step (int): 1 for the next station, -1 for the previous one.
            label (str): "next" or "previous", for the log.
        '''
        self.__channel_index = (self.__channel_index + step) % len(self.__channels)
        self.__channel = self.__channels[self.__channel_index]
        logger.info("Skipped to %s channel: %s", label, self.__channel)
        self.__remember_channel()
        await self.__stream_channel_name()
        await self.__stream_channel_image()
        await self.play()
        # Again for a station never looked up before: tuning to it found its cover.
        await self.__stream_channel_image()

    async def stream_next(self, client=None) -> None:
        '''
        Sends every station as MEDIA_NEXT, from the next one round to the current,
        last.  A display places itself on the ring by the station it shows, so the
        answer holds whichever skips it crosses on the way.
        Arguments:
            client (StreamWriter | None): The client that asked.
        '''
        await asyncio.gather(*(self.__fetch_cover(channel) for channel in self.__channels
                               if channel not in self.__covers))
        following = self.__channel_index + 1
        ring = self.__channels[following:] + self.__channels[:following]
        await self._send_next(
            [(channel, "", self.__covers.get(channel) or "", 0) for channel in ring], client)

    async def __stream_channel_image(self, client=None) -> None:
        await self._send_cover(self.__covers.get(self.__channel), client)

    async def __stream_channel_name(self, client=None) -> None:
        await self._send_text(protocol.MEDIA_STREAM_NAME, self.__channel, client)

    async def __stream_play_state(self, client=None) -> None:
        await self._send(protocol.MEDIA_IS_PLAYING,
                         struct.pack("!B", self.__vlc_player.is_playing()), client)

    async def stream_everything(self, client=None) -> None:
        await self.__stream_channel_name(client=client)
        await self.__stream_channel_image(client=client)
        await self.__stream_play_state(client=client)
