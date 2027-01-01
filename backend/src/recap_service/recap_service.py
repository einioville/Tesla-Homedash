'''
RecapService — answers the Kooste view's request for a month (CLAUDE.md beside this file).
'''
import asyncio
import logging
import struct
import weakref
from datetime import date, datetime, timedelta, timezone

from ..charging_service.charging_session import CHARGER_ENERGY_ID
from ..charging_service.spot_price import price_hourly_energy
from ..influxdb_service.influxdb_handler import to_flux_time
from ..range_service.model import drives_from
from ..utils import protocol
from .recap import charges_from, midnight_ms, month_days, month_recap

logger = logging.getLogger("recap_service")

_DAY_MS = 86_400_000


class RecapService:
    '''
    Works out a month from its logged history, and keeps the finished ones: a year of
    months then costs each of them one read for as long as the backend runs.
    Arguments:
        server (Server): Carries the replies.
        influx_handler (InfluxDBHandler): The logged history.
        config (Config): The time zone and the flat electricity price.
        spot_provider (SpotPriceProvider): Hourly prices, when spot pricing is on.
    '''

    def __init__(self, server, influx_handler, config, spot_provider):
        self.__server = server
        self.__influx = influx_handler
        self.__config = config
        self.__spot_provider = spot_provider
        self.__flat_price = config.electricity_price_eur_per_kwh
        self.__finished: dict[tuple[int, int], dict] = {}
        # When the car and the charger were first logged, once known.
        self.__first_ms: int | None = None
        self.__metered_since_ms: int | None = None
        # A month is worked out once however many displays ask for it at the same time.
        self.__lock = asyncio.Lock()
        # Each display's latest request: one a newer has overtaken is not worked out, or
        # quick taps back through a year would wait for every month on the way.
        self.__latest = weakref.WeakKeyDictionary()

    def apply_config(self) -> None:
        '''The electricity price changed: every month's cost is worked out anew.'''
        self.__flat_price = self.__config.electricity_price_eur_per_kwh
        self.__finished.clear()
        logger.info("Prices changed, finished months forgotten")

    async def handle_get_month(self, payload: bytes, writer) -> None:
        '''
        Replies with a month's recap, or an error status when it cannot be worked out, so
        that the view never waits for nothing; either names the request it answers. One the
        same display has since followed with another gets no reply.
        Arguments:
            payload (bytes): year(2B) + month(1B); year 0 asks for the month going on.
            writer (StreamWriter): Requesting client.
        '''
        if len(payload) < 3:
            logger.warning("RECAP_GET_MONTH: payload too short (%d bytes)", len(payload))
            return
        year, month = struct.unpack("!HB", payload[:3])
        request = self.__latest[writer] = object()
        document = None
        try:
            async with self.__lock:
                if self.__latest[writer] is not request:
                    return
                document = await self.__month(year, month)
        except Exception as e:
            logger.warning("RECAP_GET_MONTH failed for %d-%02d: %s: %s", year, month, type(e).__name__, e)
        status = protocol.CONFIG_STATUS_ERROR if document is None else protocol.CONFIG_STATUS_OK
        await self.__server.send_to(writer, protocol.json_frame(
            protocol.RECAP_MONTH, status, {**(document or {}), "asked": [year, month]}, compact=True))

    async def __month(self, year: int, month: int) -> dict | None:
        '''
        A month's document with the first and the current month beside it, None when nothing
        was ever logged or InfluxDB does not answer.
        Arguments:
            year (int): The year; 0 for the month going on.
            month (int): The month. One outside what there is becomes the nearest there is.
        '''
        zone = self.__config.zone_info
        today = datetime.now(zone).date()
        if self.__first_ms is None:
            self.__first_ms = await self.__influx.read_first_time("tesla_data", "Odometer")
        if self.__metered_since_ms is None:
            self.__metered_since_ms = await self.__influx.read_first_time("myenergi_data", CHARGER_ENERGY_ID)
        if self.__first_ms is None:
            return None
        first = datetime.fromtimestamp(self.__first_ms / 1000, zone).date()
        wanted = (today.year, today.month) if year == 0 else (year, month)
        wanted = max((first.year, first.month), min((today.year, today.month), wanted))

        document = self.__finished.get(wanted)
        if document is None:
            document = await self.__work_out(month_days(*wanted, today))
        if document is None:
            return None
        return {**document, "first": [first.year, first.month], "current": [today.year, today.month]}

    async def __work_out(self, days: list[date]) -> dict | None:
        '''
        Reads a month's history and works its document out, keeping a finished month's. None
        without an odometer to go by: a read that fails looks like one that found nothing.
        Arguments:
            days (list[date]): The month's days so far.
        '''
        zone = self.__config.zone_info
        now_ms = int(datetime.now(timezone.utc).timestamp() * 1000)
        # A day more on both sides: the readings held as the month begins, and the last night's charge.
        start_ms = midnight_ms(days[0], zone) - _DAY_MS
        last_ms = midnight_ms(days[-1] + timedelta(days=1), zone) + _DAY_MS
        end_ms = min(last_ms, now_ms)
        states, series = await self.__influx.read_history(
            ["Gear", "DetailedChargeState"],
            ["EnergyRemaining", "BatteryLevel", "Odometer", "OutsideTemp"], start_ms, end_ms)
        energy, _percent, odometer, _outside = series
        if not odometer:
            return None
        window = (to_flux_time(start_ms), to_flux_time(end_ms))
        charges = charges_from(
            states[1], await self.__influx.read_last_string_before("DetailedChargeState", window[0]),
            energy, await self.__influx.read_charger_rises(CHARGER_ENERGY_ID, *window),
            start_ms, end_ms, zone)

        hourly: dict[int, float] = {}
        for charge in charges:
            if charge.day in days:
                for hour, kwh in charge.hourly_kwh.items():
                    hourly[hour] = hourly.get(hour, 0.0) + kwh
        prices = await self.__spot_provider.prices_for_range(start_ms, end_ms) if hourly else {}
        document = month_recap(
            days, zone, now_ms, odometer, energy, drives_from(*states, *series, end_ms), charges,
            price_hourly_energy(hourly, prices, self.__flat_price), self.__metered_since_ms)

        # Not one that lacks an hour's spot price, which may come yet.
        priced = not self.__spot_provider.enabled or hourly.keys() <= prices.keys()
        if now_ms > last_ms and priced:
            self.__finished[days[0].year, days[0].month] = document
        logger.info("Month worked out: %d-%02d, %s km, %s kWh charged", days[0].year, days[0].month,
                    document["drivenKm"], document["chargerKwh"])
        return document
