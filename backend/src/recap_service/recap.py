'''
A month of driving and charging, a value a day and its totals. Pure logic, no I/O: the
history comes in as read, and month_recap() returns the document the Kooste view shows.
'''
import calendar
import math
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

import numpy as np

from ..charging_service.charging_loader import segment_sessions
from ..charging_service.spot_price import _hour_floor_ms
from ..influxdb_service.series import Series
from ..range_service.model import Drive
from ..utils.timeline import collapse_transitions

_MINUTE_MS = 60_000
# A pause shorter than this is part of the same charge.
_MERGE_MS = 5 * _MINUTE_MS
# How long after a charge its last battery reading may still arrive.
_SETTLE_MS = 5 * _MINUTE_MS
# The charger is polled once a minute, so the end of a charge shows up to that much late.
_POLL_LAG_MS = 2 * _MINUTE_MS
# Less than this, on both the charger and the battery, is no charge.
_MIN_CHARGE_KWH = 0.3
# A charge that starts before this hour belongs to the day before: the night's charge fills
# up what that day's driving took, and most of them cross midnight.
NIGHT_ENDS_HOUR = 6


@dataclass(frozen=True)
class Charge:
    '''
    One charge.
    Arguments:
        start_ms (int): When it began, epoch-ms UTC.
        end_ms (int): When it ended, or the end of the history for one still going on.
        day (date): The day it counts to.
        battery_kwh (float): What reached the battery.
        charger_kwh (float | None): What the home charger gave, None for a charge elsewhere
            or from before the charger was logged.
        hourly_kwh (dict[int, float]): charger_kwh by UTC hour start, for its price.
    '''
    start_ms: int
    end_ms: int
    day: date
    battery_kwh: float
    charger_kwh: float | None
    hourly_kwh: dict[int, float]


def charge_day(start_ms: int, zone: ZoneInfo) -> date:
    '''
    The day a charge counts to.
    Arguments:
        start_ms (int): When it began, epoch-ms UTC.
        zone (ZoneInfo): The zone days are counted in.
    '''
    return (datetime.fromtimestamp(start_ms / 1000, zone) - timedelta(hours=NIGHT_ENDS_HOUR)).date()


def charges_from(states: list, held_before: str | None, energy: Series, rises: tuple | None,
                 start_ms: int, end_ms: int, zone: ZoneInfo) -> list[Charge]:
    '''
    Finds the charges in a stretch of history, oldest first. Its own thresholds, not the
    Charging view's settings: those hide charges there, and a month's totals hide none.
    Arguments:
        states (list): [(timestamp_ms, DetailedChargeState), ...] ascending.
        held_before (str | None): The state held when the stretch began.
        energy (Series): EnergyRemaining, kWh.
        rises (tuple | None): InfluxDBHandler.read_charger_rises of ChargeAdded.
        start_ms (int): Where the stretch begins, epoch-ms.
        end_ms (int): Where it ends, epoch-ms.
        zone (ZoneInfo): The zone days are counted in.
    '''
    _count, times, rose = rises if rises is not None else (0, np.array([], dtype=np.int64), np.array([]))
    charges = []
    for start, end, _ in segment_sessions(
            collapse_transitions(states), held_before, start_ms, end_ms, _MERGE_MS):
        window = slice(*np.searchsorted(times, (start, end + _POLL_LAG_MS)))
        charger_kwh = float(rose[window].sum())
        battery_kwh = energy.held(end + _SETTLE_MS) - energy.held(start)
        battery_kwh = max(0.0, battery_kwh) if math.isfinite(battery_kwh) else 0.0
        if max(charger_kwh, battery_kwh) < _MIN_CHARGE_KWH:
            continue
        metered = charger_kwh >= _MIN_CHARGE_KWH
        hourly: dict[int, float] = {}
        if metered:
            for at, kwh in zip(times[window], rose[window]):
                hour = _hour_floor_ms(at)
                hourly[hour] = hourly.get(hour, 0.0) + float(kwh)
        charges.append(Charge(start, end, charge_day(start, zone), battery_kwh,
                              charger_kwh if metered else None, hourly))
    return charges


def month_days(year: int, month: int, until: date) -> list[date]:
    '''
    The days of a month up to one of them, or all of them.
    Arguments:
        year (int): The year.
        month (int): The month, 1-12.
        until (date): The last day wanted; past the month's end means the whole month.
    '''
    return [day for number in range(1, calendar.monthrange(year, month)[1] + 1)
            if (day := date(year, month, number)) <= until]


def midnight_ms(day: date, zone: ZoneInfo) -> int:
    '''
    When a day begins, epoch-ms UTC.
    Arguments:
        day (date): The day.
        zone (ZoneInfo): The zone it is a day of.
    '''
    return int(datetime(day.year, day.month, day.day, tzinfo=zone).timestamp() * 1000)


def _rounded(value: float | None, decimals: int = 1) -> float | None:
    '''
    A value as it goes into the document: rounded, None for a missing one.
    Arguments:
        value (float | None): The value; NaN counts as missing.
        decimals (int): Decimals kept.
    '''
    return round(value, decimals) if value is not None and math.isfinite(value) else None


def _percents(shares: dict[str, float]) -> dict[str, int]:
    '''
    Shares as whole percents that add up to 100: what rounding down leaves over goes to the
    ones it took the most from.
    Arguments:
        shares (dict[str, float]): Shares that add up to 1.
    '''
    percents = {name: math.floor(share * 100) for name, share in shares.items()}
    short = sorted(shares, key=lambda name: percents[name] - shares[name] * 100)
    for name in short[:100 - sum(percents.values())]:
        percents[name] += 1
    return percents


def month_recap(days: list[date], zone: ZoneInfo, now_ms: int, odometer: Series, energy: Series,
                drives: list[Drive], charges: list[Charge], cost_eur: float,
                metered_since_ms: int | None) -> dict:
    '''
    The month's document. A list has a value for each day so far, and a figure that cannot
    be known is None.
    Arguments:
        days (list[date]): The month's days so far.
        zone (ZoneInfo): The zone they are days of.
        now_ms (int): The present, epoch-ms.
        odometer (Series): Odometer, km, from before the month began where there is any.
        energy (Series): EnergyRemaining, kWh, likewise.
        drives (list[Drive]): The month's drives, and others.
        charges (list[Charge]): The month's charges, and others.
        cost_eur (float): What the month's metered charges cost, NaN when unpriced.
        metered_since_ms (int | None): When the charger was first logged.
    '''
    starts = [midnight_ms(day, zone) for day in days]
    month_start, month_end = starts[0], min(midnight_ms(days[-1] + timedelta(days=1), zone), now_ms)

    def at(series: Series, moment_ms: int) -> float:
        '''The value held then, or the field's first one for a moment before it was logged.'''
        held = series.held(moment_ms)
        return held if math.isfinite(held) else series.held(series.first_time(moment_ms, month_end))

    reached = [at(odometer, moment) for moment in starts + [month_end]]
    km = [max(0.0, after - before) if math.isfinite(after - before) else 0.0
          for before, after in zip(reached, reached[1:])]
    driven_km = reached[-1] - reached[0]

    battery, charger, loss = ([0.0] * len(days) for _ in range(3))
    counted = [charge for charge in charges if charge.day in days]
    for charge in counted:
        index = days.index(charge.day)
        battery[index] += charge.battery_kwh
        if charge.charger_kwh is not None:
            charger[index] += charge.charger_kwh
            loss[index] += max(0.0, charge.charger_kwh - charge.battery_kwh)
    metered = any(charge.charger_kwh is not None for charge in counted)
    charger_kwh = sum(charger) if metered else math.nan
    loss_share = sum(loss) / charger_kwh if metered else math.nan

    # By the drives' own kilometres: those too short to measure, or lost from the log, would
    # otherwise count as driven for nothing.
    logged = [drive for drive in drives if month_start <= drive.start_ms < month_end]
    logged_km = sum(drive.distance_km for drive in logged)
    per_km = sum(drive.energy_kwh for drive in logged) / logged_km if logged_km else math.nan

    # What left the battery: what went in over the month itself, less what it gained. A charge
    # across the month's edge is cut there, unlike in the days above.
    gained = at(energy, month_end) - at(energy, month_start)
    went_in = sum(
        max(0.0, at(energy, min(charge.end_ms + _SETTLE_MS, month_end)) - at(energy, max(charge.start_ms, month_start)))
        for charge in charges if charge.end_ms > month_start and charge.start_ms < month_end)
    # None was driven, or none of it was logged: then nothing tells driving from standing.
    driving_kwh = 0.0 if not logged and driven_km < 1 else per_km * driven_km
    used_kwh = max(driving_kwh, went_in - gained)
    # The energy still in the battery is shared as the rest was used: where it goes is not known yet.
    reached_share = 1.0 - loss_share if metered else 1.0
    shares = None
    if math.isfinite(driving_kwh + used_kwh) and used_kwh > 0:
        driving = reached_share * driving_kwh / used_kwh
        shares = {"driving": driving, "parked": reached_share - driving}
        if metered:
            shares["loss"] = loss_share
        shares = _percents(shares)

    whole_month_metered = metered_since_ms is not None and metered_since_ms <= month_start
    return {
        "year": days[0].year,
        "month": days[0].month,
        "days": calendar.monthrange(days[0].year, days[0].month)[1],
        "upto": len(days),
        "km": [round(value, 1) for value in km],
        "battery": [round(value, 1) for value in battery],
        "charger": [round(value, 1) for value in charger],
        "loss": [round(value, 1) for value in loss],
        "drivenKm": _rounded(driven_km),
        "whPerKm": _rounded(per_km * 1000, 0),
        "chargerKwh": _rounded(charger_kwh),
        "batteryKwh": _rounded(sum(battery) if sum(battery) > 0 else None),
        "lossKwh": _rounded(sum(loss) if metered else None),
        "lossPercent": _rounded(loss_share * 100),
        "costEur": _rounded(cost_eur if metered else None, 2),
        # Of a month whose every charge at home was metered, or it would promise too little.
        "eurPer100Km": _rounded(cost_eur / driven_km * 100
                                if metered and whole_month_metered and driven_km > 1 else None, 2),
        "shares": shares,
        "meteredSince": None if metered_since_ms is None
        else datetime.fromtimestamp(metered_since_ms / 1000, zone).date().isoformat(),
    }
