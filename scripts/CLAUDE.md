# `scripts/` — build and session helpers

- `build-frontend.sh` / `build-frontend.ps1` (+ the `.cmd` shim) configure and build `frontend_v2`;
  usage is in the root `CLAUDE.md` §3.2 and §8. `new-session.ps1` / `finish-session.ps1` are the
  Windows-only worktree helpers (the `parallel-worktree` skill) — there is no Linux port.
- **`build-frontend.sh` is also run by the in-app updater** (`backend/src/update_service/`), which
  passes the Qt kit as `--qt-prefix`. Treat its command line as an interface and read that service's
  `CLAUDE.md` before changing it.
- It globs **both** `~/Qt/*/gcc_64` and `~/Qt/*/gcc_arm64` (the Raspberry Pi's kit name) and uses
  Ninja only when installed, because the Pi's setup does not install it.
- **A kit counts only if it is at least the Qt that `frontend_v2/CMakeLists.txt` requires** (its
  `qt_standard_project_setup(REQUIRES x.y)`, read each run, so a Qt bump needs no script change; the
  version from the kit's `qmake6 -query QT_VERSION`). A `QTDIR` left at an older or removed kit — any
  shell opened before a Qt upgrade — is reported and skipped for the newest kit that qualifies; an
  explicit `--qt-prefix` that does not qualify stops the build with the reason.
- **`--qml-preview` (`-QmlPreview`) is passed to CMake on every configure, ON or OFF**, never left to
  the cache: it builds in the QML debug service for the live preview (`frontend_v2/CLAUDE.md`,
  *QML live preview*), which must not survive into a later plain build — least of all on the Pi.
- **It wipes the build directory when the generator or the Qt kit changed** since the last
  configure (`CMAKE_GENERATOR`, `Qt6_DIR` in the cache): CMake refuses a new generator outright, and
  a new kit would otherwise go on building against the cached old one. A box that installs a newer
  Qt — picked by the glob — rebuilds from scratch once, the in-app updater included.
- `import-car-model.sh` converts the dashboard's car model with Qt's `balsam` into
  `~/.config/Tesla-Homedash/car`, the folder the frontend loads it from; its header has the usage.
  The model is bought and never enters git (`frontend_v2/items/car/CLAUDE.md`). No PowerShell twin:
  that file says how to run `balsam` by hand on Windows.
- `gen-map-coverage.py` writes `frontend_v2/items/tesla/MapCoverage.js`, where MML's orthophoto has
  imagery (`frontend_v2/items/tesla/CLAUDE.md`, *The basemap*). Run once, by hand, with shapely and
  pyproj (`uv run --with`); its header has the steps.

## WSL2 GPU environment under `--run`

WSL2 exposes the GPU as `/dev/dxg` with **no `/dev/dri`**, so Mesa cannot probe a driver and lands
on llvmpipe. Under `--run` on that host shape the script exports `GALLIUM_DRIVER=d3d12`, which
reaches the real adapter: the Qt Quick scene graph moves off llvmpipe, so the maps and graphs get
faster. The Pi has `/dev/dri` and gets nothing.

**Reading the log:** two lines persist in the healthy state and are not failure signals — the
`libEGL warning: failed to get driver name` block and exactly ONE `EGL:
EGL_EXT_image_dma_buf_import extension is not supported` (Qt's `EGLHelper` always probes for it).
