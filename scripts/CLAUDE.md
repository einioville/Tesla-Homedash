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
- **`--protoboard` (`-Protoboard`) is passed the same way**: it builds in protoboard's prototype
  review window (`frontend_v2/CLAUDE.md`, *Prototype reviews*), which loads arbitrary QML files.
- **It wipes the build directory when the generator or the Qt kit changed** since the last
  configure (`CMAKE_GENERATOR`, `Qt6_DIR` in the cache): CMake refuses a new generator outright, and
  a new kit would otherwise go on building against the cached old one. A box that installs a newer
  Qt — picked by the glob — rebuilds from scratch once, the in-app updater included.
- `run-dashboard.sh` starts the dashboard from XDG autostart and restarts it after a crash or the
  Options view's restart (exit 42), where the systemd unit cannot be used (README, *Frontend*). It
  ends with a clean exit, a SIGTERM (`pkill`), or the compositor it was started under
  (`LABWC_PID`), whose next session starts its own.
- `import-car-model.sh` converts the dashboard's car model with Qt's `balsam` into
  `~/.config/Tesla-Homedash/car`, the folder the frontend loads it from; its header has the usage.
  The model is bought and never enters git (`frontend_v2/items/car/CLAUDE.md`). No PowerShell twin:
  that file says how to run `balsam` by hand on Windows. For a `.glb` it runs `annotate-car-model.py`,
  which writes into the imported `Car.qml` what balsam's optimization loses: the model's named points
  and the car's true box. Run by hand, it writes the home charger's box into its `ZappiStation.qml`
  (`frontend_v2/items/car/CLAUDE.md`, *The home charger*). A skinned mesh is left out of the box: its
  bounds are its bind pose's, the charger's cable laid out straight.
- For a `.glb`, the import also runs `make-car-mask.py <model.glb> <out.glb>` and converts the
  result with the same `balsam` into `mask/CarMask.qml`, `mask/meshes/` and `mask/animations/`.
  This copy of the bought car stays outside git too. A failure warns and leaves the car usable.
  The plush's separate view needs the car's depth. One shared material and one mesh each for
  `Body`, the four doors and the two lids, with their windows apart (`Body_Glass`, `Door_FL_Glass` …),
  cost at most twelve draws. Each hinge carries its whole subtree, with just its own opening tracks in
  the car's coordinates.
  At 4.7 m car length the grid is 1 cm. Parts under 4 cm on every axis go, and the body alone
  loses short edges if it still exceeds 60 000 triangles. Keep the hinges separate and the
  timelines manual. Generating normals, even just for levels of detail, splits shared vertices.
- `find-hidden-parts.py <Car.qml> <qml tool>`, run by the import for a `.glb`, finds the car's parts nobody can see
  with its lids shut and writes them into `Car.qml` for the dashboard to leave out (`frontend_v2/items/car/CLAUDE.md`,
  *What it costs the Pi*). It draws the car 960 times in flat colours, offscreen, in some 20 s, and needs a graphics
  driver with OpenGL 3.3. A failure warns and leaves the car drawn whole.
- `gen-car-studio.py` writes `frontend_v2/resources/car/studio.hdr`, the studio the dashboard's 3D
  car is lit by and reflects (`frontend_v2/items/car/CLAUDE.md`, *What it costs the Pi*). Pure
  Python; run it after changing a light and commit both.
- `gen-map-coverage.py` writes `frontend_v2/items/tesla/MapCoverage.js`, where MML's orthophoto has
  imagery (`frontend_v2/items/tesla/CLAUDE.md`, *The basemap*). Run once, by hand, with shapely and
  pyproj (`uv run --with`); its header has the steps.
- `--run` sets no graphics environment: the app picks WSL2's GPU itself, however it is started
  (`frontend_v2/CLAUDE.md`, *The GPU on WSL2*).
