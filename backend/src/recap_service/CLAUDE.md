# `recap_service/` — the monthly recap

`RecapService` answers the Kooste view's `RECAP_GET_MONTH` with a month's distance and charging a day
and its totals, worked out from the logged history when asked. `recap.py` is the calculation, pure;
`recap_service.py` the reads and the kept months. The display's side is `RecapData`
(`frontend_v2/core/CLAUDE.md`). **Talks to:** `InfluxDBHandler`, `SpotPriceProvider`, `Server`.

## What the figures mean

- **The energy the car received is what reached the battery** (`EnergyRemaining`'s gain over a charge),
  not the car's own AC meter: `ACChargingEnergyIn` reads 2 % under the charger, the battery 9 % (summer)
  to 12 % (winter), and the loss is meant to be the whole of it. The logged `ACChargingEnergyIn` starts
  over with every charge.
- **A charge counts to the day it starts, and before `NIGHT_ENDS_HOUR` (06) to the day before**: most
  start around 23:00 and cross midnight, and so stand beside the driving they make up for. The night
  after the month's last day is therefore the month's, and the history is read a day past its end.
- **A charge with nothing from the home charger was elsewhere**, or before the charger was logged
  (`meteredSince`): it adds to the battery's figure and to neither the loss nor the cost.
  `eurPer100Km` is left out of a month the charger was not logged for from the start.
- **Charges are found with thresholds of their own** (5 min merged, 0.3 kWh at least), not the
  Charging view's settings, which decide what that view lists.
- **The consumption is that of the range estimate's drives** (`range_service/model.py`,
  `drives_from`), energy over their own kilometres, so the two agree. `LifetimeEnergyUsed`, behind the
  Charging view's *Ajokulutus*, reads up to a third more.
- **`shares`** are whole percents that add up to 100. Driving is the consumption times the month's
  kilometres; parked is the rest of what left the battery over the month itself, so a charge across
  its edge is cut there. What the battery still holds is shared as the rest was used.

## Reading it

- **A month takes the Pi about 2.5 s** in 30 queries, none holding the event loop over 0.2 s
  (`InfluxDBHandler.read_history` steps by the week, `read_charger_rises` leaves the idle readings in
  the database). So a finished month is kept once worked out, until a price setting changes
  (`apply_config`) — unless an hour's spot price is missing, which may yet come.
- **The month going on is the backend's to say** (its clock, `Config.zone_info`): a display asks for it
  with year 0. Every document has the `first` and `current` month there are to ask for, and a month
  outside them is answered with the nearest.
- **Every reply repeats its request** (`asked`), an error too, so a display can tell one for a month it
  has gone past. A request its display has since followed with another is not worked out, and not
  answered.
