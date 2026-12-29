---
name: ui-prototyping
description: Tesla-Homedash's way of changing how the UI looks or moves - protoboard rounds to choose a design with the user, then the QML live preview to tune it. Use for any new UI element or visual change in frontend_v2 (layout, sizes, colours, states, motion), including "prototype", "redesign", "make it look like".
---

# UI work in Tesla-Homedash

Three stages, in order. Start at the first one the request still needs.

1. **Choose: protoboard rounds.** When there is a design to choose (a new element, a
   redesign, several ways it could go), run rounds as
   [tools/protoboard/skills/protoboard/SKILL.md](../../../tools/protoboard/skills/protoboard/SKILL.md)
   lays out, with this repo's specifics below. Read it now; its formats are beside it.
   When the user has named the exact change (this colour, 4 px smaller), go to stage 2.
2. **Tune: the QML live preview.** With the chosen design in the app's own code, the fine
   values (sizes, spacing, colours, timing) are tuned with the user watching: offer the
   preview and start it on a yes (`frontend_v2/CLAUDE.md`, *QML live preview*).
3. **Finish:** offscreen shots of the states that matter, the settings check (root
   `CLAUDE.md` §7.9), the nearest `CLAUDE.md` (§7.6), and a commit once the user confirms
   it works (§7.5).

## protoboard in this repo

- **Build** with `./scripts/build-frontend.sh --protoboard` (`-Protoboard` on Windows). The
  flag is passed on every configure, so the next build without it leaves protoboard out. A
  `tools/protoboard` that is empty, or behind the commit this repo pins (`git submodule status`
  marks it `+`), needs `git submodule update --init tools/protoboard`.
- **Rounds** go in `.protoboard/<element>/round-<n>/` at the repo root, and the data library in
  `.protoboard/data/`. Both are gitignored, so a library entry stays on the machine it was
  written on.
- **Check** offscreen: `QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi
  TESLA_HOMEDASH_LOG_DIR=<scratchpad> frontend_v2/build/appfrontend_v2 --protoboard <round>
  --protoboard-check`. The log directory keeps rounds out of the user's `frontend.log`.
- **Review**: the same binary with `--protoboard <round>` and the log directory, run in the
  background. Starting it is the review the user asked for, so it needs no separate yes.
- **A review run has no backend and no on-screen keyboard** (`main.cpp`). The log lines
  `QIODevice::write (QSslSocket): device not open` come from components asking the absent
  backend for data, not from the round.

## Writing prototypes here

- `import frontend_v2` gives every component, `Theme` and the singletons. A JavaScript
  library comes by its resource path: `import "qrc:/qt/qml/frontend_v2/app/Format.js" as Format`.
- **Canvas**: the element's size in its parent's layout. A dashboard card's comes from
  `views/DashboardView.qml`'s grid (`spanW`/`spanH`); the top-right 8×6 card is 625×464. A
  whole view is 1280×800 with `"window": true`. Dashboard cards sit on
  `Theme.dashboardBackground`: give the round a `backdrop.qml` of
  `Rectangle { color: Theme.dashboardBackground }`.
- **Current** is the element exactly as its parent builds it: same wrapper, same properties.
  A component used on its own needs no file: `"type": "frontend_v2.CarCard"`. The dashboard's
  top-right card does: it is a `PagedCard` holding `CarCard` and `GridPhaseGraph`. Set
  `isCurrent: true` where a component has it (a scenario's `properties` can), or it stands
  still.
- **The 3D car goes first**: a round that shows it starts with a scenario on the car's page. Its
  page hidden before its first full render (a first scenario on the phase graph), the car stays
  missing when the page comes back, until something turns it, and the check still exits 0.

## Data sources

Declared in `frontend_v2/core/reviewsources.{hh,cpp}`:

| Source | Kind | Feeds | Data |
|---|---|---|---|
| `car` | record | `Tesla` | fields named and typed as in `core/tesla/tesla_properties.json`, `Location` as `[latitude, longitude]` |
| `charger` | record | `Charging`'s live state | its properties by name: `gridPowerW`, `chargePowerW`, `sessionEnergyKwh`, `status` (0 unknown, 1 paused, 2 charging, 3 completed), `light` (what its front shows: 1 dark, 2 pink, 3 green, 4 white, 5 yellow, 6 blue, 7 red), `fault` (the zappi's own number, 0 none; `items/charging/ChargerFault.js`) |
| `grid-phases` | series | `Charging.phaseSeries` (`GridPhaseGraph`) | a channel per phase, `L1`, `L2`, `L3`: watts over the past hour, negative exporting |

```json
"sources": {
    "car": { "$use": "car-parked", "set": { "BatteryLevel": 8 } },
    "grid-phases": { "$use": "household-evening" }
}
```

- **Values are the backend's**: `Gear` is `"ShiftStateP"`, `DetailedChargeState`
  `"DetailedChargeStateCharging"`, `ACChargingPower` kW (its registry entry says W).
- **A field the scenario leaves out is 0, `""` or false.** `Location` too: once a scenario has set
  one, leaving it out puts the car at 0° N, 0° E. On a map, give every scenario its `Location`.
- **A driving car's road slows to a stop from 5 s after a switch**, as when the car's telemetry
  stops coming.
- **`grid-phases` does not work with `PROTOBOARD_NOW`**: the app keeps the past hour of the real
  clock, and drops readings pinned to another.
- **Another singleton's data** (`Media`, `Weather`, the rest of `Charging`…) needs its adapter
  first, beside these and in `main.cpp`'s `protoboard::open()` call: `apply()` checks the plain
  value, then emits `packetReceived(type, payload)` with the packet `backend/src/utils/CLAUDE.md`
  describes; `reset()` sends what an app with no data has. Add its row above.
- **A `setup` file** is for what no source can do: it calls `Server.packetReceived(type, payload)`
  from QML. What it feeds stays across scenarios (only sources are emptied on a switch), so feed
  every field the element shows in every scenario.
