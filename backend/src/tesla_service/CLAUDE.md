# `tesla_service/` — telemetry & vehicle

- **`telemetry.py`** (`TelemetryHandler`) wraps `teslemetry_stream.TeslemetryStream`, registers
  `vehicle.on_telemetry_event` as the listener, and blocks on a close event. Reconnection is the
  library's job (exponential backoff). It stamps each event's arrival and tracks the connection
  listener's state for its `health()` — the *Tesla* status card: a dropped stream is `warn`, not an
  outage, since the library reconnects; the card also shows whether the car is awake
  (`Vehicle.is_online()`, from `VehicleOnline`). **Talks to:** Teslemetry stream → `Vehicle`.
- **`vehicle.py`** (`Vehicle`) loads a `VehicleDataProperty` per `config.json` field.
  `init_async_dependent` starts the APScheduler, builds the `CalculatedVehicleDataProperty`s and
  their period-reset jobs, and registers the **midnight snapshot** job (writes every logged property
  at 00:00 so first-of-day/month baseline queries always find a record). `on_telemetry_event →
  __update` applies formulas, broadcasts changed fields (`protocol.frame(MSG_STREAM, …)`), and
  writes logged fields to InfluxDB (a failed write never blocks the broadcast). Non-data **state**
  events carry `online`/`offline`/`asleep` (the car reports a sleeping vehicle as `offline`, never
  `asleep`); `__update` writes the synthesized `VehicleOnline` and broadcasts it, **on a change
  only**: Teslemetry repeats the state about every 90 s, and a repeat must not move the field's
  timestamp, which a display takes as the time the car fell asleep (`Tesla.asleepSince`). **The
  state event alone says whether the car is awake** — telemetry arriving while it is offline does
  not: every stream reconnect replays Teslemetry's cached values (with their original timestamps),
  and the car can send fresh data while Teslemetry keeps reporting `offline` for minutes, so a
  wake inferred from data would flap back at the next repeated `offline` and apply the sleep
  defaults twice. **Value-callbacks**
  (`add_callback`/`remove_callback`) drive the rest: `add_callback(criteria, cb)` fires
  `cb(matches)` when every property in `criteria` (`{id: target_value}`) simultaneously holds its
  target (edge-triggered, built on the per-property callbacks; `matches` is a list of `(id, value,
  when)`). The **sleep reset** is registered this way in `__init__` —
  `add_callback({"VehicleOnline": False}, __on_sleep)`; when the car goes offline `__on_sleep` runs
  `__apply_sleep_defaults`, forcing every field with a configured `sleep_default` to it and
  broadcasting only the ones that changed (never written to InfluxDB). Edge-triggered, so it fires
  once per online→offline transition (lock ordering still lands it after the reconnect burst). HVAC:
  `switch_climate_state` toggles via the Teslemetry REST API behind an in-memory **rate limiter**
  (reserve/refund/reset) and a **value lock** that pins the UI to `HvacPowerStatePending` until the
  confirming telemetry arrives; `plus_temp`/`minus_temp` adjust the local target and stream it (the
  **target temperature is a pre-conditioning setpoint** — it is pushed to the car via
  `update_temperature` only when climate is next toggled, by design). `stream_everything` snapshots
  all properties to a new client. History: `get_graphable_properties` lists the logged numeric
  (value_float) properties for the History view's dropdown; `get_data_history` reads one property's
  history and `get_value_before` reads the held value just before a window (the empty-window
  boundary-fill) — all served by request/response handlers that reply to the requesting client only.
  **Talks to:** `InfluxDBHandler` (write/read), `Server` (broadcast/send_to), Teslemetry REST
  (aiohttp).
  **A field the backend works out itself** is added with `add_property` and set with `publish`, which
  logs and broadcasts it like telemetry; the predicted range is one (`../range_service/CLAUDE.md`).
  **The doors come as one field**, `DoorState` (`{"DriverFront": true, …}`, true while open), which
  `_with_doors` splits into a bool field per door before the config lookup: `DoorDriverFront`,
  `DoorPassengerFront`, `DoorDriverRear`, `DoorPassengerRear`, and the frunk and the trunk as
  `DoorTrunkFront` and `DoorTrunkRear`. The charge port's door is a field of its own,
  `ChargePortDoorOpen`, and its latch another, `ChargePortLatch` (`ChargePortLatchEngaged`,
  `…Disengaged`, …), which tells the 3D car's controls that a cable is released; the windows are
  `FdWindow`, `FpWindow`, `RdWindow` and `RpWindow` (`WindowStateClosed`, `…PartiallyOpen`,
  `…Opened`). The car must be set to stream each. So must the 3D car's lights:
  `BrakePedal`, `LightsHighBeams`, `LightsHazardsActive` and `LightsTurnSignal`
  (`TurnSignalStateOff`, `Left`, `Right` or `Both`), each with a `sleep_default` that turns it off.
  **The lock and the lids are commanded by the 3D car's controls** (`handle_car_command`,
  `TESLA_CAR_COMMAND`), which carry the state wanted, never a switch: the lids go through
  Teslemetry's `custom_command/closure` (open / close), as Tesla's `actuate_trunk` toggles and a
  display behind the car's state would turn it the wrong way. The frunk can only be opened. Unlike
  the climate switch, **nothing is shown before the car reports it**: a lid something blocks, or a
  door that did not lock, never shows as done. The display that asked is told whether the car
  accepted (`TESLA_CAR_COMMAND_DONE`). Outside the climate's rate limit, so that a car opened a few
  times can still be locked. A command wakes a sleeping car by itself, for 20 Teslemetry credits over
  its one.
- **`vehicle_data_property.py`**: `VehicleDataProperty` stores one field's value/timestamp,
  evaluates its sympy `formula`, serializes to the wire format (`get_stream_data`), builds Influx
  points, supports `lock_value_until` (the pending-state lock), `apply_sleep_default` (force-reset
  to the field's configured asleep value, bypassing the formula and clearing any active value-lock —
  a pending HVAC toggle can never confirm while asleep), and `add_callback(target_value,
  cb)`/`remove_callback(handle)` — edge-triggered value-callbacks run as independent tasks as
  `cb(data_id, value, when)` when the value transitions into `target_value` (`when` is a tz-aware
  datetime), or on every value change if `target_value` is the `VehicleDataProperty.ANY` sentinel;
  `Vehicle.add_callback` builds its combination callbacks on these. `CalculatedVehicleDataProperty`
  derives `calculation_formula(x=baseline, y=latest)`; the baseline is read from InfluxDB at period
  start (falls back to the live value), reset by an APScheduler cron job. **Talks to:** `Vehicle`
  (which owns Influx access).
- **`property_editor.py`** (`TeslaPropertyEditor`, issue #29) serves the Options view's
  *Telemetriakentät* card over `TESLA_GET_PROPERTY_TABLE` / `TESLA_SET_PROPERTY` (`0x63`–`0x66`).
  **The card is out of the schema for now** — it returns, reworked, with a later update's fuller
  Tesla and Teslemetry options. The editor and its handlers stay registered meanwhile; restoring
  the `telemetryFields` subsection (`status: "teslaProperties"`, no settings) in
  `config_service.py`'s Tesla group is all it takes to bring the card back.
  **Only `log`, `line_mode` and `zero_based` are editable** — every other key of a `tesla data`
  entry is mirrored by the frontend's generated registry or the Teslemetry field names, and adding
  or removing a field stays a code change on both sides. A change goes through `Config.set` +
  `save` (the same `.bak` + atomic replace as a settings write; a failed save rolls the in-memory
  value back) and then onto the live `VehicleDataProperty` via its setters, so it applies from the
  next telemetry update with no restart (`log` is read per update). Each toggle is one write — the
  user flips one at a time — so no batched write was needed. **`_REQUIRED_LOGGED` refuses turning
  `log` OFF** for fields whose stored history another view reads back (Trips: `Gear`, `Location`,
  `VehicleSpeed`, `Odometer`; Charging: the energy/SoC/state fields; plus every calculated field's
  source): switching them off would silently starve that view. **Keep it in step with the readers**
  in `trip_service/` and `charging_service/`. The table is broadcast after an accepted change so
  every open card shows the truth; `numeric` is `null` until a field has streamed, because
  `value_type` is inferred lazily. **Talks to:** `Config` (set/save), `Vehicle`, `Server`.

## Event flow

**Vehicle sleeps (default reset)**
```
Teslemetry state event (state != "online") → Vehicle.__update → VehicleOnline.update(False)
  + broadcast via MSG_STREAM   (on a change only, waking the same way; repeats are dropped)
  → (edge) VehicleOnline value-callback → Vehicle.__on_sleep → Vehicle.__apply_sleep_defaults
  → each property with a sleep_default: apply_sleep_default (force value+timestamp, clear lock)
  → broadcast changed-only via MSG_STREAM   (no InfluxDB write — display-only)
```
