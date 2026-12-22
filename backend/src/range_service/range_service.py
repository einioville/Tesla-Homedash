'''
RangeService — the predicted range, as a field of the car (CLAUDE.md beside this file).
'''
import asyncio
import logging
from datetime import datetime, timezone

import numpy as np

from ..influxdb_service.influxdb_handler import to_flux_time
from ..tesla_service.vehicle_data_property import VehicleDataProperty
from .model import MIN_DRIVES, SETTLE_MS, ConsumptionModel, Drive, Series, drives_from

logger = logging.getLogger("range_service.range_service")

FIELD_ID = "PredictedRange"
# Not in config.json's `tesla data`, whose ids are the car's own fields; the frontend's
# registry (core/tesla/tesla_properties.json) carries the same number.
_STREAM_ID = 64

_DAY_MS = 86_400_000
# A year holds every season once; older drives add nothing (the curve is six numbers).
_HISTORY_MS = 365 * _DAY_MS
# One query's stretch: the client parses a reply on the event loop, about 0.1 s a week on
# the Pi, and a year at once would hold up every other service.
_STEP_MS = 7 * _DAY_MS
# After parking, until the last drive is learned: its final readings are in by then, and
# a shorter stop would have been part of it.
_LEARN_DELAY_S = SETTLE_MS / 1000 + 60
# Between looks for InfluxDB, which may come up after the backend, and between tries
# while it holds too few drives.
_WAIT_S = 60
_RETRY_S = 3600
# The latest drives the health card's miss is measured on, by a model that has not seen them.
_JUDGED_DRIVES = 30

_PARKED = "ShiftStateP"


class RangeService:
    '''
    Learns the consumption from the past year's drives and publishes the predicted range
    whenever something it depends on changes.
    Arguments:
        vehicle (Vehicle): Supplies the live fields and carries the predicted one.
        influx_handler (InfluxDBHandler): The logged history.
    '''

    def __init__(self, vehicle, influx_handler):
        self.__vehicle = vehicle
        self.__influx = influx_handler
        self.__drives: list[Drive] = []
        self.__model: ConsumptionModel | None = None
        self.__miss: float | None = None
        # Whether the history has been read once.
        self.__looked = False
        # The last run's prediction is on screen until the history is read: the car's own
        # figure in between would jump by tens of kilometres and back.
        self.__holding = False
        # The odometer when the car set off, None while parked.
        self.__set_off_km: float | None = None
        self.__learn_task: asyncio.Task | None = None
        self.__lock = asyncio.Lock()

        # Logged only while a model stands behind it (see __refresh).
        vehicle.add_property(FIELD_ID, VehicleDataProperty(
            data_id=FIELD_ID, stream_id=_STREAM_ID, category="Charging", vehicle=vehicle,
            unit="km", line_mode="linear", zero_based=True))
        for field_id, callback in (("EnergyRemaining", self.__on_reading),
                                   ("OutsideTemp", self.__on_reading),
                                   ("Odometer", self.__on_reading),
                                   ("RatedRange", self.__on_reading),
                                   ("Gear", self.__on_gear)):
            vehicle.add_callback({field_id: VehicleDataProperty.ANY}, callback)
        # A car that lost its connection while driving never reports Park; its sleep does.
        vehicle.add_callback({"VehicleOnline": False}, self.__on_parked)

    def get_run_task(self) -> asyncio.Task:
        '''Starts the learning and returns its task.'''
        return asyncio.create_task(self.run())

    async def run(self) -> None:
        '''
        Shows the last logged prediction, learns from the history, and keeps trying while
        there is too little of it.  Returns once there is a model: from then on each
        finished drive is learned from __on_parked.
        '''
        last = await self.__influx.read_last_value_before(FIELD_ID, "now()")
        if last is not None:
            self.__holding = True
            await self.__vehicle.publish(FIELD_ID, last, self.__now_ms())
        while True:
            # Asked first: each of the history's reads would log its own failure.
            while not await self.__influx_answers():
                await asyncio.sleep(_WAIT_S)
            await self.__try_learn()
            if self.__model is not None:
                return
            await asyncio.sleep(_RETRY_S)

    async def __influx_answers(self) -> bool:
        '''Whether InfluxDB is up; the ping raises when nothing answers.'''
        try:
            return await self.__influx.connected()
        except Exception as e:
            logger.info("Waiting for InfluxDB to learn from: %s", type(e).__name__)
            return False

    @staticmethod
    def __now_ms() -> int:
        '''The present moment, epoch-ms UTC.'''
        return int(datetime.now(timezone.utc).timestamp() * 1000)

    async def __read(self, start_ms: int, end_ms: int) -> list[Drive]:
        '''
        The finished drives in a stretch of the logged history, oldest first.
        Arguments:
            start_ms (int): Start, epoch-ms UTC.
            end_ms (int): End, epoch-ms UTC.
        '''
        states = {"Gear": [], "DetailedChargeState": []}
        numbers = {"EnergyRemaining": [], "BatteryLevel": [], "Odometer": [], "OutsideTemp": []}
        for step_ms in range(start_ms, end_ms, _STEP_MS):
            window = (to_flux_time(step_ms), to_flux_time(min(step_ms + _STEP_MS, end_ms)))
            for field_id, history in states.items():
                history += await self.__influx.read_value_string_history(field_id, *window) or []
            for field_id, parts in numbers.items():
                result = await self.__influx.read_tesla_data_property(field_id, *window)
                if result is not None:
                    parts.append(result[1:])
        series = [
            Series(*(np.concatenate(column) for column in zip(*parts))) if parts
            else Series(np.array([], dtype=np.int64), np.array([]))
            for parts in numbers.values()
        ]
        return drives_from(*states.values(), *series, end_ms)

    async def __try_learn(self) -> None:
        '''
        Learns, or logs why not: run() is gathered with the server, so an error leaving
        it would end the backend.
        '''
        try:
            await self.__learn()
        except Exception as e:
            logger.error("Learning the consumption failed: %s: %s", type(e).__name__, e)
            self.__looked = True
            self.__holding = False
            await self.__refresh()

    async def __learn(self) -> None:
        '''Reads the drives not learned yet and fits the model to the past year's.'''
        now_ms = self.__now_ms()
        oldest_ms = now_ms - _HISTORY_MS
        # A day before the last drive: the readings held when the next one set off.
        since_ms = self.__drives[-1].end_ms - _DAY_MS if self.__drives else oldest_ms
        found = await self.__read(since_ms, now_ms)
        known_ms = self.__drives[-1].end_ms if self.__drives else 0
        new = [drive for drive in found if drive.start_ms > known_ms]
        if self.__model is not None:
            for drive in new:
                logger.info("Drive learned: %.1f km at %.0f °C, predicted %.2f kWh, took %.2f kWh",
                            drive.distance_km, drive.outside_c,
                            self.__model.drive_kwh(drive.distance_km, drive.outside_c), drive.energy_kwh)

        async with self.__lock:
            self.__drives = [drive for drive in self.__drives + new if drive.start_ms >= oldest_ms]
            if len(self.__drives) >= MIN_DRIVES + _JUDGED_DRIVES:
                judged = self.__drives[-_JUDGED_DRIVES:]
                self.__miss = ConsumptionModel(self.__drives[:-_JUDGED_DRIVES]).miss(judged)
                self.__model = ConsumptionModel(self.__drives)
                logger.info("Consumption learned from %d drives, off by %.0f %% on the last %d",
                            len(self.__drives), self.__miss * 100, _JUDGED_DRIVES)
            else:
                self.__model = None
                logger.info("Only %d logged drives, too few to predict from: showing the car's own range",
                            len(self.__drives))
            self.__looked = True
            self.__holding = False
        await self.__refresh()

    async def __learn_later(self) -> None:
        '''Learns the drive that just ended, once its last readings are in.'''
        await asyncio.sleep(_LEARN_DELAY_S)
        await self.__try_learn()

    async def __on_reading(self, _matches) -> None:
        '''
        A field the prediction depends on changed.
        Arguments:
            _matches (list): Unused; the values are read together in __refresh.
        '''
        await self.__refresh()

    async def __on_gear(self, matches) -> None:
        '''
        Follows the car setting off and parking.
        Arguments:
            matches (list): [(field id, gear, when)].
        '''
        if matches[0][1] == _PARKED:
            await self.__on_parked(matches)
            return
        if self.__learn_task is not None:
            self.__learn_task.cancel()
            self.__learn_task = None
        if self.__set_off_km is None:
            self.__set_off_km = (await self.__reading("Odometer"))[0]
        await self.__refresh()

    async def __on_parked(self, _matches) -> None:
        '''
        The car parked, or fell asleep after an end nobody saw.
        Arguments:
            _matches (list): Unused.
        '''
        if self.__set_off_km is None:
            return
        self.__set_off_km = None
        # Without a model, run() is still reading the history, this drive with it.
        if self.__model is not None:
            self.__learn_task = asyncio.create_task(self.__learn_later())
        await self.__refresh()

    async def __reading(self, field_id: str) -> tuple:
        '''
        A field's live (value, timestamp), each None before its first reading.
        Arguments:
            field_id (str): The field.
        '''
        info = await (await self.__vehicle.get_data_property(field_id)).get_as_dict()
        return info["value"], info["timestamp"]

    async def __refresh(self) -> None:
        '''
        Works the range out from the live readings and publishes it when it moved by a
        kilometre.  Without a model it is the car's own figure, which is never logged as
        a prediction.
        '''
        async with self.__lock:
            if self.__holding:
                return
            energy, energy_ms = await self.__reading("EnergyRemaining")
            outside, outside_ms = await self.__reading("OutsideTemp")
            predicted = self.__model is not None and energy is not None and outside is not None
            if predicted:
                odometer = (await self.__reading("Odometer"))[0]
                driven = (max(0.0, odometer - self.__set_off_km)
                          if self.__set_off_km is not None and odometer is not None else 0.0)
                value, timestamp = self.__model.range_km(energy, outside, driven), max(energy_ms, outside_ms)
            else:
                value, timestamp = await self.__reading("RatedRange")
            if value is None:
                return
            field = await self.__vehicle.get_data_property(FIELD_ID)
            await field.set_logging(predicted)
            if float(round(value)) != await field.get_value():
                await self.__vehicle.publish(FIELD_ID, float(round(value)), timestamp)

    async def health(self) -> dict:
        '''The standing of the prediction, for its Järjestelmän tila card.'''
        config = [["Ajoja opetuksessa", str(len(self.__drives))]]
        if self.__model is None:
            detail = ("Liian vähän ajoja, näytetään auton oma arvio" if self.__looked
                      else "Luetaan ajohistoriaa")
            return {"state": "warn" if self.__looked else "ok", "detail": detail, "config": config}
        outside = (await self.__reading("OutsideTemp"))[0]
        if outside is not None:
            config.append(["Kulutusarvio nyt", f"{self.__model.consumption(outside) * 1000:.0f} Wh/km"])
        config += [["Keskivirhe viime ajoilla", f"{self.__miss * 100:.0f} %"],
                   ["Energiaa 0 %:n kohdalla", f"{self.__model.reserve_kwh:.1f} kWh"]]
        return {"state": "ok", "detail": "Arvio omien ajojen kulutuksesta", "config": config}
