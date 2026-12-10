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
  flag is passed on every configure, so the next build without it leaves protoboard out. An
  empty `tools/protoboard` needs `git submodule update --init tools/protoboard`.
- **Rounds** go in `.protoboard/<element>/round-<n>/` at the repo root (gitignored).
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
  whole view is 1280×800. Dashboard cards sit on `Theme.dashboardBackground`: give the round a
  `backdrop.qml` of `Rectangle { color: Theme.dashboardBackground }`.
- **Current** is the element exactly as its parent builds it: same wrapper, same properties.
  The dashboard's top-right card, for one, is a `PagedCard` holding `CarCard` and
  `GridPhaseGraph`. Set `isCurrent: true` where a component has it, or it stands still.
- **Data**: a component that takes properties gets them from `scenario.data`. The singletons
  (`Tesla`, `Media`, `Weather`, `Charging`…) are fed the way the backend feeds them, from a
  scenario `setup` file calling `Server.packetReceived(type, payload)` with the packets
  `backend/src/utils/CLAUDE.md` describes. For `Tesla`, generate the helper into the round:
  `python3 .claude/skills/ui-prototyping/tesla_js.py > <round>/scenarios/Tesla.js`, then
  `Tesla.feed(Server, { Gear: "ShiftStateP", BatteryLevel: 72, Location: [61.5, 23.76] })`.
- **Singletons keep their values across scenarios**, so a field one scenario sets and the next
  leaves out shows the old value. Feed every field the element shows in every scenario.
