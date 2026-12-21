from __future__ import annotations

import struct
from typing import TYPE_CHECKING

from ..utils import protocol

if TYPE_CHECKING:
    from .media_manager import MediaManager


class BaseMediaPlayer:
    '''
    What MediaManager drives: transport controls, which do nothing unless a
    player overrides them, and the senders both players stream their state
    through.  Every packet goes via MediaManager.stream_data, which drops it
    unless this player is the active one.
    Arguments:
        media_manager (MediaManager): The manager that routes this player's packets.
    '''

    def __init__(self, media_manager: MediaManager):
        self._media_manager = media_manager

    async def play(self) -> None:
        pass

    async def stop(self) -> None:
        pass

    async def skip_forward(self) -> None:
        pass

    async def skip_backward(self) -> None:
        pass

    async def set_playing(self, playing: bool) -> None:
        '''
        Plays or pauses for a display, and returns once the state that led to has
        been sent.
        Arguments:
            playing (bool): True to play, False to pause.
        '''

    async def set_progress(self, progress_ms: int) -> None:
        pass

    async def stream_everything(self, client=None) -> None:
        raise NotImplementedError

    async def stream_next(self, client=None) -> None:
        '''
        Sends what plays after the current item as MEDIA_NEXT.
        Arguments:
            client (StreamWriter | None): The client that asked.
        '''
        raise NotImplementedError

    async def _send(self, msg_type: int, payload: bytes, client=None) -> None:
        '''
        Frames one media packet and hands it to the manager.
        Arguments:
            msg_type (int): A protocol.MEDIA_* code.
            payload (bytes): The packet's payload.
            client (StreamWriter | None): One client, or None for every client.
        '''
        await self._media_manager.stream_data(
            data=protocol.frame(msg_type, payload), player=self, client=client)

    async def _send_text(self, msg_type: int, text: str, client=None) -> None:
        '''
        Sends a len(2B) + UTF-8 text packet (MEDIA_STREAM_NAME / _ARTISTS / _IMAGE_URL).
        Arguments:
            msg_type (int): A protocol.MEDIA_* code.
            text (str): The text.
            client (StreamWriter | None): One client, or None for every client.
        '''
        await self._send(msg_type, self._pack_text(text), client)

    @staticmethod
    def _pack_text(text: str) -> bytes:
        '''
        A text as len(2B) + UTF-8.
        Arguments:
            text (str): The text.
        '''
        raw = text.encode("utf-8")
        return struct.pack("!H", len(raw)) + raw

    async def _send_next(self, items, client=None) -> None:
        '''
        Sends what plays next, in order, as MEDIA_NEXT.
        Arguments:
            items (list[tuple[str, str, str, int]]): Per item its name, artists,
                cover URL ("" for none) and duration in ms (0 for a station).
            client (StreamWriter | None): One client, or None for every client.
        '''
        payload = struct.pack("!B", len(items))
        for name, artists, image_url, duration_ms in items:
            payload += b"".join(map(self._pack_text, (name, artists, image_url)))
            payload += struct.pack("!I", duration_ms)
        await self._send(protocol.MEDIA_NEXT, payload, client)

    async def _send_cover(self, url: str | None, client=None) -> None:
        '''
        Sends a cover image's URL as MEDIA_STREAM_IMAGE_URL; each display fetches
        the picture itself.  Nothing is sent when there is no URL, and the
        dashboard keeps the image it has.
        Arguments:
            url (str | None): The image URL.
            client (StreamWriter | None): One client, or None for every client.
        '''
        if url:
            await self._send_text(protocol.MEDIA_STREAM_IMAGE_URL, url, client)
