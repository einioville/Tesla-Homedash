#!/usr/bin/env python3
'''
Finds the parts of an imported car that nobody can see while its lids are shut, and writes
them into its Car.qml as `hiddenParts`: [model, material index, the lids that show it], for
CarView to leave out until one of those lids stirs. Each part is a draw call in both of its
views, and turning the car on the Pi is held back by the number of those alone.

The car is drawn with each part in a flat colour of its own, what is see-through away, from all round at
the pitches the card allows and those of its reflection, at rest and zoomed in: with the lids
shut, with the side doors and windows open too, and with each lid open. A part that shows no
more than a crack's worth of pixels counts as unseen.

Run by import-car-model.sh. Needs a graphics driver with OpenGL 3.3 or later.
Usage: find-hidden-parts.py <Car.qml> <Qt's qml tool>
'''

import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

LIDS = {"Frunk": "Frunk_Open", "Trunk": "Trunk_Open", "Port": "ChargePort_Open"}
SIDES = ["DriverDoor_Open", "PassengerDoor_Open", "RearLeftDoor_Open", "RearRightDoor_Open",
         "Window_FL_Down", "Window_FR_Down", "Window_RL_Down", "Window_RR_Down"]
POSES = [[], SIDES] + [SIDES + [lid] for lid in LIDS.values()]
PITCHES = [-40, -20, -2, 2, 12, 20, 30, 40]
YAWS = 24
VIEWS = YAWS * len(PITCHES)
# Metres from the car's middle, at rest and zoomed in, by turns, and the pixels of a crack at each.
DISTANCES = [(9.0, 2), (3.7, 12)]
# The levels a colour's channels take, one part in 216; what they come out as is read off the pictures.
LEVELS = [0.17, 0.33, 0.5, 0.67, 0.83, 1]
WORKERS = 6

SCENE = '''
import QtQuick
import QtQuick3D
import QtQuick.Timeline

Window {
    id: win
    width: 625; height: 430; visible: true; color: "black"
    property int shot: @FIRST@
    readonly property var poses: @POSES@
    readonly property var pitches: @PITCHES@
    readonly property var distances: @DISTANCES@

    Component {
        id: flat
        PrincipledMaterial { lighting: PrincipledMaterial.NoLighting; cullMode: PrincipledMaterial.NoCulling }
    }
    View3D {
        id: view
        anchors.fill: parent
        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Color
            clearColor: "black"
            tonemapMode: SceneEnvironment.TonemapModeNone
            antialiasingMode: SceneEnvironment.NoAA
        }
        Node { id: arm; PerspectiveCamera { id: eye; fieldOfView: 28; clipNear: 0.1; clipFar: 100 } }
        Node { id: fit; Loader3D { id: car; source: "@CAR@"; onLoaded: win.paint() } }
    }
    function paint() {
        const levels = @LEVELS@, parts = [], found = [car.item]
        const away = flat.createObject(car.item, { opacity: 0 })
        for (let n = 0; n < found.length; ++n) {
            const model = found[n]
            for (const child of model.children)
                found.push(child)
            if (!(model instanceof Model))
                continue
            const materials = []
            for (let i = 0; i < model.materials.length; ++i) {
                // Glass, by its name as CarView goes by, and whatever else lets some of what is behind it through.
                if (/glass/i.test(model.materials[i].objectName) || model.materials[i].opacity < 1) {
                    materials.push(away)
                    continue
                }
                const k = parts.length
                parts.push([model.objectName, i])
                materials.push(flat.createObject(car.item, { baseColor: Qt.rgba(levels[k % 6],
                    levels[Math.floor(k / 6) % 6], levels[Math.floor(k / 36) % 6], 1) }))
            }
            model.materials = materials
        }
        console.log("PARTS " + JSON.stringify(parts))
        const lo = car.item.boxMin, hi = car.item.boxMax, scale = 4.7 / (hi.z - lo.z)
        fit.scale = Qt.vector3d(scale, scale, scale)
        fit.position = lo.plus(hi).times(-0.5 * scale)
        next.start()
    }
    Timer {
        id: next
        // The first picture waits for the meshes.
        interval: 1500
        onTriggered: {
            if (win.shot >= @END@) {
                Qt.quit()
                return
            }
            const views = @YAWS@ * win.pitches.length, at = win.shot % views, open = win.poses[Math.floor(win.shot / views)]
            for (const object of car.item.resources) {
                if (object instanceof Timeline) {
                    object.enabled = true
                    object.currentFrame = open.includes(object.objectName) ? object.endFrame : object.startFrame
                }
            }
            const pitch = win.pitches[Math.floor(at / @YAWS@)], turn = at % @YAWS@
            arm.eulerRotation = Qt.vector3d(-pitch, turn * 360 / @YAWS@, 0)
            eye.z = win.distances[turn % win.distances.length]
            // As CarView has the car and its reflection.
            eye.levelOfDetailBias = pitch > 0 ? 0.03 : 1
            view.grabToImage(result => {
                result.saveToFile("@OUT@/" + win.shot + ".ppm")
                ++win.shot
                next.interval = 1
                next.start()
            })
        }
    }
}
'''


def draw(car: Path, tool: str, folder: str, first: int, end: int) -> list:
    '''
    Draws some of the pictures and returns the parts in the order of their colours.
    Arguments:
        car (Path): The imported Car.qml.
        tool (str): Qt's qml tool.
        folder (str): Where the pictures go.
        first (int): The first picture's number, counting through every pose and view.
        end (int): One past the last.
    '''
    scene = SCENE
    for key, value in {"FIRST": first, "END": end, "POSES": json.dumps(POSES), "PITCHES": PITCHES, "YAWS": YAWS,
                       "DISTANCES": [d for d, _ in DISTANCES], "LEVELS": LEVELS, "CAR": car.resolve().as_uri(),
                       "OUT": folder}.items():
        scene = scene.replace(f"@{key}@", str(value))
    path = Path(folder) / f"scene{first}.qml"
    path.write_text(scene)
    run = subprocess.run([tool, "--core-profile", str(path)], capture_output=True, text=True, timeout=180,
                         env={**os.environ, "QT_QPA_PLATFORM": "offscreen", "QT_QUICK_BACKEND": "rhi"})
    found = re.search(r"PARTS (\[.*\])", run.stdout + run.stderr)
    if run.returncode or not found:
        raise RuntimeError(f"the car was not drawn: {(run.stderr or run.stdout)[-400:]}")
    parts = json.loads(found.group(1))
    if len(parts) > len(LEVELS) ** 3:
        raise RuntimeError(f"{len(parts)} parts, and only {len(LEVELS) ** 3} colours to tell them apart")
    if len({tuple(part) for part in parts}) < len(parts):
        raise RuntimeError("two of the car's models have the same name, which CarView could not tell apart")
    return parts


def count(path: str) -> Counter:
    '''
    Returns how many pixels of a picture have each colour but black, its file deleted.
    Arguments:
        path (str): A binary PPM file.
    '''
    data = Path(path).read_bytes()
    os.unlink(path)
    header = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\s", data)
    pixels = data[header.end():]
    seen = Counter(pixels[i:i + 3] for i in range(0, len(pixels), 3))
    del seen[b"\0\0\0"]
    return seen


def hidden(parts: list, pictures: list) -> list:
    '''
    Returns the parts nobody can see with the lids shut, each with the lids that show it.
    Arguments:
        parts (list): Each part's model and material index, in the order of their colours.
        pictures (list): Each picture's colours, through every pose and view.
    '''
    if not all(pictures):
        raise RuntimeError("some of the pictures show no car")
    values = sorted({v for seen in pictures for colour in seen for v in colour if v})
    if len(values) != len(LEVELS):
        raise RuntimeError(f"the pictures hold {len(values)} levels of colour, not {len(LEVELS)}")
    shows = [set() for _ in parts]
    for n, seen in enumerate(pictures):
        crack = DISTANCES[n % VIEWS % YAWS % len(DISTANCES)][1]
        for colour, pixels in seen.items():
            if pixels > crack:
                a, b, c = (values.index(v) if v else -1 for v in colour)
                shows[a + 6 * b + 36 * c].add(n // VIEWS)
    lids = list(LIDS)
    return [[model, index, [lids[pose - 2] for pose in sorted(seen)]]
            for (model, index), seen in zip(parts, shows) if not seen & {0, 1}]


def main() -> None:
    '''Draws the car, finds its hidden parts and writes them into its Car.qml.'''
    car, tool = Path(sys.argv[1]), sys.argv[2]
    total = len(POSES) * VIEWS
    share = -(-total // WORKERS)
    with tempfile.TemporaryDirectory() as folder, ProcessPoolExecutor(WORKERS) as pool:
        drawn = [pool.submit(draw, car, tool, folder, first, min(total, first + share))
                 for first in range(0, total, share)]
        parts, *others = [d.result() for d in drawn]
        if any(other != parts for other in others):
            raise RuntimeError("the car's parts came in another order from one drawing to the next")
        found = hidden(parts, list(pool.map(count, (f"{folder}/{n}.ppm" for n in range(total)), chunksize=16)))
    text = re.sub(r"    readonly property var hiddenParts: .*\n", "", car.read_text())
    line = f"    readonly property var hiddenParts: {json.dumps(found, separators=(',', ':'))}\n"
    car.write_text(re.sub(r"(    property vector3d boxMin: )", lambda m: line + m.group(1), text, count=1))
    print(f"{len(found)} of the car's {len(parts)} parts are never seen with its lids shut.")


if __name__ == "__main__":
    main()
