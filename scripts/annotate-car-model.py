#!/usr/bin/env python3
'''
Writes into the Car.qml balsam made of a car model what the optimized import loses:

- The model's named points (POI_Frunk, POI_Lock, ...), empty nodes its maker placed
  where the dashboard's controls attach (frontend_v2/items/car/CLAUDE.md, *The points*).
  Nothing is drawn for them, so --optimizeGraph drops them. They become Nodes under the
  car's root.
- The car's box, boxMin and boxMax. --optimizeGraph merges the body's parts into the space
  of the first of them, and where that one is tilted (the charge port's frame), the merged
  mesh's own bounds are a tilted box, much larger than the car.

Run by import-car-model.sh. Usage: annotate-car-model.py <model.glb> <Car.qml>
'''

import itertools
import json
import struct
import sys

PREFIX = "POI_"


def read_gltf(path: str) -> dict:
    '''
    Returns the JSON document of a binary glTF file.
    Arguments:
        path (str): The .glb file.
    '''
    with open(path, "rb") as f:
        magic, _version, _size, length, kind = struct.unpack("<4sIII4s", f.read(20))
        if magic != b"glTF" or kind != b"JSON":
            raise ValueError(f"{path} is not a binary glTF file")
        return json.loads(f.read(length))


def to_parent(node: dict, point: tuple) -> tuple:
    '''
    Takes a point from a node's own space to its parent's.
    Arguments:
        node (dict): The glTF node, placed by a matrix or by scale, rotation and translation.
        point (tuple): x, y and z in the node's space.
    '''
    if "matrix" in node:
        m = node["matrix"]  # column by column
        return tuple(sum(m[4 * c + r] * point[c] for c in range(3)) + m[12 + r] for r in range(3))
    x, y, z = (p * s for p, s in zip(point, node.get("scale", (1, 1, 1))))
    i, j, k, w = node.get("rotation", (0, 0, 0, 1))
    # v + 2w(q × v) + 2q × (q × v)
    tx, ty, tz = 2 * (j * z - k * y), 2 * (k * x - i * z), 2 * (i * y - j * x)
    turned = (x + w * tx + j * tz - k * ty, y + w * ty + k * tx - i * tz, z + w * tz + i * ty - j * tx)
    return tuple(p + t for p, t in zip(turned, node.get("translation", (0, 0, 0))))


class Scene:
    '''
    A glTF document's nodes, each with the way up to the scene's root.
    Arguments:
        gltf (dict): The glTF document.
    '''

    def __init__(self, gltf: dict):
        self.gltf = gltf
        self.nodes = gltf["nodes"]
        self.parents = {child: i for i, node in enumerate(self.nodes) for child in node.get("children", ())}

    def place(self, index: int, point: tuple = (0, 0, 0)) -> tuple:
        '''
        Takes a point from a node's own space to the scene's.
        Arguments:
            index (int): The node.
            point (tuple): x, y and z in its space; its origin by default.
        '''
        while index is not None:
            point = to_parent(self.nodes[index], point)
            index = self.parents.get(index)
        return point

    def points(self) -> dict:
        '''Returns every named point's place in the scene, {name: (x, y, z)}.'''
        return {node["name"]: self.place(i) for i, node in enumerate(self.nodes)
                if node.get("name", "").startswith(PREFIX)}

    def box(self) -> tuple:
        '''
        Returns the lowest and the highest corner of everything drawn, as the model stands. A
        skinned mesh is left out: its bounds are its bind pose's, which for the charger's cable is
        6.5 m laid out straight, not where its bones hold it.
        '''
        corners = []
        for i, node in enumerate(self.nodes):
            if "mesh" not in node or "skin" in node:
                continue
            for primitive in self.gltf["meshes"][node["mesh"]]["primitives"]:
                bounds = self.gltf["accessors"][primitive["attributes"]["POSITION"]]
                corners += [self.place(i, corner) for corner in itertools.product(*zip(bounds["min"], bounds["max"]))]
        return tuple(map(min, zip(*corners))), tuple(map(max, zip(*corners)))


def vector3d(point: tuple) -> str:
    '''
    Returns a point as a QML expression.
    Arguments:
        point (tuple): x, y and z.
    '''
    return f"Qt.vector3d({', '.join(f'{v:.6g}' for v in point)})"


def main() -> None:
    '''Writes the points and the box of the model named first into the Car.qml named second.'''
    model, car_qml = sys.argv[1:]
    scene = Scene(read_gltf(model))
    points = scene.points()
    low, high = scene.box()
    with open(car_qml, encoding="utf-8") as f:
        qml = f.read()
    marker = "    // Nodes:\n"
    if qml.count(marker) != 1:
        raise ValueError(f"{car_qml} has no single '// Nodes:' line to write at")
    block = "    // The car's box and the model's named points, by scripts/annotate-car-model.py:\n"
    block += f"    property vector3d boxMin: {vector3d(low)}\n    property vector3d boxMax: {vector3d(high)}\n"
    for name, place in sorted(points.items()):
        block += (f"    Node {{\n        id: poi_{name.removeprefix(PREFIX)}\n        objectName: \"{name}\"\n"
                  f"        position: {vector3d(place)}\n    }}\n")
    with open(car_qml, "w", encoding="utf-8") as f:
        f.write(qml.replace(marker, block + "\n" + marker))
    print(f"Points: {', '.join(sorted(points)) or 'none'}")


if __name__ == "__main__":
    main()
