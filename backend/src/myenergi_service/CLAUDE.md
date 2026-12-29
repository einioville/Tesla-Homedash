# `myenergi_service/` — the Zappi charger

The `CHARGER_STREAM` sub-ids are in `../utils/CLAUDE.md`; the sessions and costs built on this data
are in `../charging_service/CLAUDE.md`.

- **`myenergi_service.py`** (`MyEnergiService`) polls a myenergi Zappi via `pymyenergi` (cloud
  digest auth), broadcasts its live state as `CHARGER_STREAM`, and logs to the `myenergi_data`
  measurement: `GridPower` + `ChargePower` **every poll** (gap-free for the past-hour graphs and the
  month home-import integral), `GridPowerL1`… per grid phase every poll too (the dashboard's phase
  graph, below), and `ChargeAdded` (the session accumulator) **while charging**. Mirrors
  `WeatherService` (initial poll + APScheduler job, last frame cached for `stream_everything`), with
  **one** poll cadence whether or not the car is charging (`pollIntervalSeconds`, default **60 s** to
  stay under the myenergi cloud's rate limit; 10 s throttled us with 429s). There used to be a faster
  one while charging, but session energy is the Zappi's own `ChargeAdded` accumulator, so polling
  faster only refreshed the live display sooner. `__apply_interval` is the single place that
  reschedules the job: it takes the configured base and stretches it by a **capped
  exponential backoff** (`2**consecutive_failures`, ≤ 5 min) whenever a poll fails, snapping back on
  the first success. This matters because every failed request flips pymyenergi's `do_query_asn` back
  on, so the next poll fires two requests (director + status) — polling a failing endpoint at full
  cadence deepens a throttle. Refresh/resolve failures are logged via the module helper
  `_describe_exception`, which surfaces the HTTP status a `MyenergiException` otherwise hides (its
  ctor stores it in `.code`/`.message` but stringifies to `""`, so the old `str(e)` logged a blank
  reason — issue #18). Optional — skipped when the `.env` creds are unset.
- **The poll job never misfires** (`misfire_grace_time=None`, `coalesce=True`): a tick that wakes
  late still polls, once. APScheduler times its waits on the event loop's clock and judges lateness
  by the wall clock; on the WSL dev box the wall clock runs 25 % ahead, so every 60 s wait ends 4.6 s
  late, and with the default 1 s grace every tick is dropped and only the poll at startup runs —
  silently, since `apscheduler` is not one of the logged names. `WeatherService` keeps a grace of
  its own (300 s).
- **A poll comes at once when the car says something changed** (`poll_soon`, on each change of its
  `DetailedChargeState`): 5 s and 20 s later, beside the periodic ones, so the charger's state and its
  light follow a cable or a charge without waiting out the minute. None while polls fail. The charge
  power stands still over such polls (`_POWER_MIN_SPAN_S`): it is worked out from an accumulator that
  counts in 10 Wh, which over 5 s is 7 kW.

**The light on its front** (`_light`, `CHARGER_LIGHT`) is in no field of myenergi's API, so it is worked
out by the manual's key (zappi v2.1 user manual, *RGB Indicator Key*): pink connected, green charging on
green power alone, white from the grid alone, yellow on both, blue complete, red an error. The key's
colours are the defaults; an owner who has changed them on the charger (Display & Sound) sees others
there. Two things it leaves out are assumed: dark with no car connected, and green told from grid by how
much of the charging current the supply draws, within `_CT_ERROR` of all or none of it. Any fault makes it red.

**The charger's fault** (`_fault`, `CHARGER_FAULT`) is in the Zappi's detailed status code, `zsh`, which
pymyenergi 0.2 passes on without a name; 0.3 names them (`docs/api-fields.md` in its repository). It is sent
by the Zappi's own number, which the frontend puts into words (`items/charging/ChargerFault.js`). The API
keeps no history of faults, so one is logged as a warning as it comes and an info line as it clears, and one
that does both between two polls is missed; a fault that stops a charge brings a poll at once (`poll_soon`).

**The grid phases** (`_grid_phases`) are the CTs the myenergi setup types "Grid", each read as one
phase of the household's supply: their powers sum to `GridPower` (`grd`). The dev install's Zappi
reports them as CT4–CT6 (through the vHub; CT1–CT3 are its own "Internal Load" clamps on the charging
current), with no per-CT phase field, so a phase is the CT's place in that order — L1 the lowest CT
number — unless every grid CT carries an `ect<n>p` phase, which then wins. Which CT was read as which
phase shows on the Ylläpito card (*Verkon vaiheet*) and is logged when it changes; a wrongly wired
order would show there. Each poll streams them as `CHARGER_GRID_PHASES` and logs them as
`GridPowerL<n>`, which the existing `CHARGER_GET_HISTORY` serves by id.
