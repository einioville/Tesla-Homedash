# `items/car/` — the car in 3D on the dashboard

`CarCard.qml` is the dashboard's card (the right of the top row, where the map ends) holding the
car, turned under the finger: its gestures and timings are in its header. `CarView.qml` is the
scene: the `View3D`, the lights, the framing and the turntable. `BatteryBar.qml` is the bar at the
top of the card.

## The stats round the car

As in the car: the speed top left, the lock top right (Dazzle's `lock-alt` / `unlock-alt`, amber
when unlocked), the battery bar top middle with the range and the charge under it, this month's
driving bottom left and the odometer bottom right, each a `../tesla/Stat.qml` where it is a value.
**They lie under the car**, declared before the `CarView`, whose background is clear: the car
covers them where they meet, by choice. They read `Tesla` straight; its numbers are 0, not
missing, until the backend's snapshot arrives.

**The battery bar** follows the Tesla app: light grey, amber under 20 %, red under 10 %, green
while charging, the charge limit (`ChargeLimitSoc`) a tick — none at 100 %, where it would only
mark the end, and none while the limit is unknown (0). The car is charging when
`DetailedChargeState` contains "charging", the backend's test (`charging_loader._is_charging`):
Complete, Stopped and Starting do not. While it charges, the way still to go to the limit is a
faint band with chevrons running toward the limit, drawn once as one `Shape` and slid on a 50 ms
`Timer` (`Theme.carChargeStepMs`) only while the dashboard is current: 20 redraws a second for as
long as the charge, where an `Animation` would be 60.

## The model comes from outside git — never commit it

**The car model is bought and under copyright.** It is not in this repository, must never be added
to it, and must not end up in anything built from it: a commit, the binary (no `qt_add_resources`,
no `qt_add_qml_module` file) or a release bundle (#56 publishes releases from this public repo).
Each display gets it from the maintainer's own copy, outside git. `.gitignore`
refuses the 3D formats (`*.blend`, `*.fbx`, `*.dae`, `*.glb`, `*.gltf`, `*.obj`, `*.mtl`, `*.stl`,
`*.mesh`) so a copy dropped into the tree cannot be staged by accident; do not narrow those rules.
The model is a prototype the maintainer will go on editing in Blender.

- **Where it lives:** a fixed folder, `<GenericConfigLocation>/Tesla-Homedash/car`
  (`~/.config/Tesla-Homedash/car`), beside `frontend_config.json`. It holds balsam's output:
  `Car.qml`, `meshes/` and `maps/`. The `CarModel` singleton (`core/carmodel.{hh,cpp}`) looks for
  `Car.qml` once at startup: QML caches a loaded component by its URL and Quick 3D its meshes by
  path, so a new import shows at the next start. Without one the card says where the model goes.
- **Importing:** `scripts/import-car-model.sh <model> [<textures folder>…]` converts with the Qt
  kit's `balsam` and replaces the folder whole (its header has the options). The display does no
  conversion. The Pi has no Qt SDK and so no `balsam`: convert on the dev box with the **same Qt
  version** the Pi runs (the mesh format follows it), then
  `rsync -a --delete ~/.config/Tesla-Homedash/car/ <pi>:.config/Tesla-Homedash/car/`. On Windows,
  run the kit's `balsam.exe` with the script's flags on a copy of the model named `car.<ext>`, into
  `%LOCALAPPDATA%\Tesla-Homedash\car`.
- **`Car.qml` is code the app runs**, loaded by a `Loader3D` with the app's rights. The folder is
  written only by the import script; nothing on the device (the USB photo import included) writes
  there.

## Which format

The purchase came as `.blend`, `.dae`, `.fbx`, `.obj` + `.mtl` and `.stl`, plus three textures.
**The DAE is the one imported**, with its `Textures` folder: its texture links are file names. The
FBX names its textures without an extension, so balsam wrote `maps/.` for all three. OBJ and STL
lose parts of the material set (STL all of it), and Qt reads no `.blend`. None of them carries
transparency.

**For the edited model, export glTF 2.0 binary (`.glb`) from Blender**: it keeps metalness,
roughness, the glass's alpha and the textures (embedded). The conventions the scene relies on:

- **Y up, the nose facing +Z** — glTF's convention, which Blender's exporter produces from a car
  facing −Y in Blender. `CarView.frontQuarter` turns yaw 0 to the front-left three-quarter view
  (the driver's side, left-hand drive).
- **Scale and origin do not matter.** Once the mesh has loaded, `CarView` measures the bounds of
  every `Model` in `Car.qml` (they arrive with the first frame), scales the car to 4.7 units long,
  centres it and keeps it hidden until then. **Hidden inside the scene, never by fading the
  `View3D` in from opacity 0**: at 0 Qt Quick skips drawing it, so its one render after the load
  never happens and the car stays blank until the scene next changes — a drag (measured: nothing
  drawn after a fade, the car without one). The camera's distance follows the card's size and is
  fitted for `maxPitch`, so tilting the car toward its roof does not zoom.
- **Glass is found by name.** A material whose name contains "glass" and that arrives opaque, as
  from DAE or FBX, is tinted and made see-through (`clearGlass`). A glTF export's own glass is
  left alone.

## What it costs the Pi

- **The import merges the car into one mesh with a subset per material** (`--optimizeMeshes
  --optimizeGraph`): the source's 693 parts would be 693 draw calls, the merged car is 19 (176 k
  triangles, 8 MB). It also merges the node tree, so a part that should move on its own (a door,
  the charge port) needs `--optimizeGraph` dropped and that part kept as a named object.
- **A still car renders nothing.** The `View3D` draws into its texture only when the scene changes,
  so frames come while a finger turns the car, through a flick's spin and the turn back to the
  front, and stop with them (`frontend_v2/CLAUDE.md`, *Motion that keeps running*). Leaving the
  view mid-spin jumps it home instead of animating off screen.
- **Lights only, no light probe:** Qt takes a probe only from an HDR file or from
  `ProceduralSkyTextureData`, which regenerates its texture on the GUI thread at every property set
  (220 ms on the dev box for a tinted sky, so about a second of the Pi's startup), and a
  `sourceItem` texture is refused as a probe. Three directional lights, the key one with an ambient
  term.
- **A soft shadow from a textured quad** under the car, turning with it, instead of a shadow map:
  a lit ground would hide the card behind, and a shadow map is redrawn at every turn.
- **4× MSAA** (`antialiasingQuality: Medium`), which the Pi's V3D does in its tile memory.
