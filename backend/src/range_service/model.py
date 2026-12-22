'''
The consumption model behind the predicted range. Pure logic, no I/O: drives_from()
finds the past drives in logged series and ConsumptionModel is fitted to them.

A drive costs energy per km, by a curve over the outside temperature, plus a cold start
once: the battery and the cabin warm up over the first kilometres, which in frost take
almost half as much again as the rest. Both are scaled by how the latest drives went
against them, which follows what the temperature does not explain (tyres, a roof box,
the driver).
'''
import math
from dataclasses import dataclass

import numpy as np

from ..trip_service.trip_loader import segment_trips
from ..utils.timeline import collapse_transitions

_MINUTE_MS = 60_000
# A stop shorter than this is part of the same drive.
_MIN_STOP_MS = 5 * _MINUTE_MS
# How long after a drive its last energy reading may still arrive.
SETTLE_MS = 10 * _MINUTE_MS
_CHARGING = "DetailedChargeStateCharging"

_MIN_DRIVE_KM = 1.0
# kWh per km outside these is a gap in the log, not a drive.
_MIN_RATE, _MAX_RATE = 0.05, 0.7

# Fewer drives than this do not describe a consumption.
MIN_DRIVES = 100
# The latest drives that scale the model, and the weight, in km, of leaving it as it is.
_RECENT_KM, _PRIOR_KM = 400.0, 100.0
# The distance over which a cold start fades to a third.
_COLD_START_KM = 6.0
# Below _MILD_C the consumption rises with the cold, above _HOT_C with the cooling.
_MILD_C, _HOT_C = 15.0, 22.0
# The most energy believed to be left at 0 %, against a fit gone wrong.
_MAX_RESERVE_KWH = 5.0


@dataclass(frozen=True)
class Drive:
    '''
    One past drive.
    Arguments:
        start_ms (int): When the car left Park, epoch-ms UTC.
        end_ms (int): When it parked, epoch-ms UTC.
        distance_km (float): Driven, by the odometer.
        energy_kwh (float): Taken from the battery.
        outside_c (float): Outside temperature when setting off.
        start_kwh (float): The battery's energy when setting off.
        start_percent (float): The battery level at the same moment.
    '''
    start_ms: int
    end_ms: int
    distance_km: float
    energy_kwh: float
    outside_c: float
    start_kwh: float
    start_percent: float


class Series:
    '''
    One logged numeric field, read as the value held at a moment.
    Arguments:
        times (np.ndarray): Epoch-ms, ascending.
        values (np.ndarray): The value at each.
    '''

    def __init__(self, times: np.ndarray, values: np.ndarray):
        self.__times = times
        self.__values = values

    def held(self, at_ms: int) -> float:
        '''
        The last value at or before a moment, NaN when there is none.
        Arguments:
            at_ms (int): The moment, epoch-ms.
        '''
        index = np.searchsorted(self.__times, at_ms, side="right") - 1
        return float(self.__values[index]) if index >= 0 else math.nan

    def first_time(self, start_ms: int, end_ms: int) -> int:
        '''
        The time of the first reading inside a window, or its start when it has none.
        Arguments:
            start_ms (int): Window start, epoch-ms.
            end_ms (int): Window end, epoch-ms.
        '''
        index = np.searchsorted(self.__times, start_ms)
        if index < len(self.__times) and self.__times[index] <= end_ms:
            return int(self.__times[index])
        return start_ms


def drives_from(gear: list, charge_states: list, energy: Series, percent: Series,
                odometer: Series, outside: Series, end_ms: int) -> list[Drive]:
    '''
    Finds the finished drives in a stretch of history, oldest first. Its own segmentation
    of Gear, not TripLoader's list: that one follows the Trips view's settings, which must
    not change what the model learns from.
    Arguments:
        gear (list): [(timestamp_ms, gear), ...] ascending.
        charge_states (list): [(timestamp_ms, DetailedChargeState), ...] ascending.
        energy (Series): EnergyRemaining, kWh.
        percent (Series): BatteryLevel, %.
        odometer (Series): Odometer, km.
        outside (Series): OutsideTemp, °C.
        end_ms (int): Where the history ends, epoch-ms.
    '''
    if not gear:
        return []
    windows = segment_trips(collapse_transitions(gear), None, gear[0][0] - 1, end_ms, _MIN_STOP_MS)
    charging = np.array([at for at, state in charge_states if state == _CHARGING], dtype=np.int64)

    drives = []
    for index, (start, end, in_progress) in enumerate(windows):
        if in_progress:
            continue
        next_start = windows[index + 1][0] if index + 1 < len(windows) else end_ms
        settled = max(min(end + SETTLE_MS, next_start - _MINUTE_MS), end + _MINUTE_MS)
        # A cable plugged in right after parking would hide what the drive took.
        if np.searchsorted(charging, settled) > np.searchsorted(charging, end):
            settled = end + 2 * _MINUTE_MS

        set_off = energy.first_time(start - 3 * _MINUTE_MS, start + 3 * _MINUTE_MS)
        drive = Drive(
            start_ms=start,
            end_ms=end,
            distance_km=odometer.held(end + 2 * _MINUTE_MS) - odometer.held(start + _MINUTE_MS // 2),
            energy_kwh=energy.held(set_off) - energy.held(settled),
            outside_c=outside.held(outside.first_time(start - 5 * _MINUTE_MS, start + 3 * _MINUTE_MS)),
            start_kwh=energy.held(set_off),
            start_percent=percent.held(set_off),
        )
        if (drive.distance_km > _MIN_DRIVE_KM
                and _MIN_RATE < drive.energy_kwh / drive.distance_km < _MAX_RATE
                and math.isfinite(drive.outside_c + drive.start_percent)):
            drives.append(drive)
    return drives


class ConsumptionModel:
    '''
    The consumption fitted to past drives.
    Arguments:
        drives (list[Drive]): At least MIN_DRIVES, oldest first.
    '''

    def __init__(self, drives: list[Drive]):
        distance = np.array([drive.distance_km for drive in drives])
        energy = np.array([drive.energy_kwh for drive in drives])
        outside = np.array([drive.outside_c for drive in drives])
        # The curve says nothing about a temperature no drive has seen.
        self.__coldest, self.__hottest = float(outside.min()), float(outside.max())

        # Least squares on the energy, each drive weighted by 1/√km: a long drive's miss
        # is larger in kWh without being a worse one.
        terms = np.hstack([
            self.__curve_terms(outside) * distance[:, None],
            self.__start_terms(outside) * self.__started(distance)[:, None],
        ]) / np.sqrt(distance)[:, None]
        fitted = np.linalg.lstsq(terms, energy / np.sqrt(distance), rcond=None)[0]
        self.__curve, self.__start = fitted[:4], fitted[4:]

        modelled = np.array([self.__fitted_kwh(drive.distance_km, drive.outside_c) for drive in drives])
        first = max(int(np.searchsorted(-np.cumsum(distance[::-1])[::-1], -_RECENT_KM, side="right")) - 1, 0)
        prior = _PRIOR_KM * modelled[first:].sum() / distance[first:].sum()
        self.__scale = float((energy[first:].sum() + prior) / (modelled[first:].sum() + prior))

        percent = np.array([drive.start_percent for drive in drives])
        kwh = np.array([drive.start_kwh for drive in drives])
        reserve = np.linalg.lstsq(np.column_stack([np.ones_like(percent), percent]), kwh, rcond=None)[0][0]
        self.__reserve_kwh = float(np.clip(reserve, 0.0, _MAX_RESERVE_KWH))

    @staticmethod
    def __curve_terms(outside: np.ndarray) -> np.ndarray:
        '''
        The terms of the kWh-per-km curve at each temperature.
        Arguments:
            outside (np.ndarray): Outside temperatures, °C.
        '''
        cold = np.maximum(0.0, _MILD_C - outside)
        return np.column_stack([np.ones_like(outside), cold, cold ** 2, np.maximum(0.0, outside - _HOT_C)])

    @staticmethod
    def __start_terms(outside: np.ndarray) -> np.ndarray:
        '''
        The terms of a cold start's kWh at each temperature.
        Arguments:
            outside (np.ndarray): Outside temperatures, °C.
        '''
        return np.column_stack([np.ones_like(outside), np.maximum(0.0, _MILD_C - outside)])

    @staticmethod
    def __started(distance):
        '''
        The share of a cold start that is behind after a distance.
        Arguments:
            distance (float | np.ndarray): Driven since setting off, km.
        '''
        return 1.0 - np.exp(-distance / _COLD_START_KM)

    def __at(self, outside_c: float) -> tuple[float, float]:
        '''
        The fitted (kWh per km, kWh of a cold start) at a temperature, unscaled.
        Arguments:
            outside_c (float): Outside temperature, °C.
        '''
        outside = np.array([min(max(outside_c, self.__coldest), self.__hottest)])
        return (float((self.__curve_terms(outside) @ self.__curve)[0]),
                float((self.__start_terms(outside) @ self.__start)[0]))

    def __fitted_kwh(self, distance_km: float, outside_c: float) -> float:
        '''
        The fitted energy of a drive, unscaled.
        Arguments:
            distance_km (float): Its length.
            outside_c (float): Outside temperature, °C.
        '''
        per_km, start = self.__at(outside_c)
        return per_km * distance_km + start * float(self.__started(distance_km))

    @property
    def reserve_kwh(self) -> float:
        '''The energy the car still reports at 0 %, which no drive should count on.'''
        return self.__reserve_kwh

    def drive_kwh(self, distance_km: float, outside_c: float) -> float:
        '''
        The energy a drive from standstill is expected to take.
        Arguments:
            distance_km (float): Its length.
            outside_c (float): Outside temperature, °C.
        '''
        return self.__scale * self.__fitted_kwh(distance_km, outside_c)

    def consumption(self, outside_c: float) -> float:
        '''
        The expected kWh per km once the car is warm.
        Arguments:
            outside_c (float): Outside temperature, °C.
        '''
        return self.__scale * self.__at(outside_c)[0]

    def range_km(self, energy_kwh: float, outside_c: float, driven_km: float) -> float:
        '''
        How far the battery takes the car, driven in one go to 0 %.
        Arguments:
            energy_kwh (float): The battery's energy, as the car reports it.
            outside_c (float): Outside temperature, °C.
            driven_km (float): Already driven since setting off; 0 while parked.
        '''
        per_km, start = self.__at(outside_c)
        ahead = start * (1.0 - float(self.__started(driven_km)))
        usable = energy_kwh - self.__reserve_kwh
        return max(0.0, (usable / self.__scale - ahead) / per_km)

    def miss(self, drives: list[Drive]) -> float:
        '''
        How far off the model is on drives, as a share of the energy they took.
        Arguments:
            drives (list[Drive]): Drives it was not fitted to.
        '''
        off = sum(abs(self.drive_kwh(drive.distance_km, drive.outside_c) - drive.energy_kwh)
                  for drive in drives)
        return off / sum(drive.energy_kwh for drive in drives)
