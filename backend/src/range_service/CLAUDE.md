# `range_service/` — the predicted range

The car's own `RatedRange` is its battery level times a constant, so it promises about twice what
the car does in hard frost. `RangeService` predicts the range from the car's logged drives instead
and publishes it as **`PredictedRange`** (stream id 64), which every range figure in the UI shows.
**Talks to:** `Vehicle` (the live fields, `add_property` / `publish`), `InfluxDBHandler` (history).

**`PredictedRange` is a field of the vehicle but not of `config.json`**: the backend works it out, so
its entry lives in `range_service.py` and only the frontend's registry
(`frontend_v2/core/tesla/tesla_properties.json`) mirrors the id. It travels, is snapshotted, logged
and graphed like the car's own fields.

## The model — `model.py`

`range = (EnergyRemaining − reserve − what is left of the cold start) / kWh per km`

- **kWh per km** is a curve over the outside temperature (flat between 15 and 22 °C, a parabola
  below, a line above) and never extrapolates past the temperatures driven in.
- **The cold start is a cost of its own**, paid over the first ~6 km. Spread over the curve, a
  winter of short drives makes the model a tenth too pessimistic about a long one.
- **Both are scaled by the last 400 km** against the model (with 100 km of doubt): tyres, a roof box,
  the driver. A drive's own consumption so far does NOT enter: over a drive's first kilometres it
  predicts the rest far worse than the model does.
- **The reserve** is the energy the car still reports at 0 %, from a line through (level, energy).
- It is what a drive in one go takes. Energy used while parked (preheating, standby) is not in it.
- **What counts as a drive is fixed here** (5 min of Park, 1 km), not taken from the Trips view's
  settings. A drive's energy is read up to 10 min after parking, as the last reading lags, unless
  charging began in between.

Chosen over boosted trees and neural nets, which were about a point better overall, no better in
frost, and needed a library to train on the Pi. More drives do not make it better (a quarter of a
year's does as well), so it learns from one year: every season once. Its average miss was 8.5 % on
drives over 30 km, about what two drives of the same route differ by.

## Keeping it live — `range_service.py`

- **Startup reads the year in steps of a week**: InfluxDB replies are parsed on the event loop, and
  a year at once would hold up everything else. Until it is done the last logged prediction stands.
- **A drive is learned 11 min after parking**, when its last readings are in; setting off again
  before that puts it off to the next time. A car that lost its connection while driving counts as
  parked once it falls asleep.
- **Without a model** (InfluxDB not up yet, fewer than 130 drives) `PredictedRange` carries the
  car's own figure and is not logged. It looks for InfluxDB every minute, which after a power cut
  can start after the backend, and for enough drives every hour.
- `run()` never raises: it is gathered with the server, whose process an error would end.
- Every prediction is logged, and each learned drive writes a line with its predicted and real
  energy. The status card's *Keskivirhe* is the miss on the last 30 drives by a model that has not
  seen them.
