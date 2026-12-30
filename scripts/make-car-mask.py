#!/usr/bin/env python3
'''
Builds the parked car's depth mask for the plush's separate view. One surface per
hinge and one for the rest keep the Pi from drawing every material again. The windows
are surfaces of their own, <part>_Glass, as she shows dimly through them.

Run by import-car-model.sh. Usage: make-car-mask.py <model.glb> <out.glb>
'''

import json
import math
import runpy
import struct
import sys
from collections import Counter
from pathlib import Path

# Share the import's coordinates and box, including its treatment of skinned meshes.
Scene = runpy.run_path(str(Path(__file__).with_name("annotate-car-model.py")))["Scene"]

ACTIONS = {
    "Door_FL": "DriverDoor_Open",
    "Door_FR": "PassengerDoor_Open",
    "Door_RL": "RearLeftDoor_Open",
    "Door_RR": "RearRightDoor_Open",
    "Frunk": "Frunk_Open",
    "Trunk": "Trunk_Open",
}
BODY_LIMIT = 60_000
ARRAY_BUFFER = 34962
ELEMENT_ARRAY_BUFFER = 34963
COMPONENTS = {5121: "B", 5123: "H", 5125: "I", 5126: "f"}
WIDTHS = {"SCALAR": 1, "VEC3": 3, "VEC4": 4}


def difference(a: tuple, b: tuple) -> tuple:
    '''
    Returns the displacement from b to a.
    Arguments:
        a (tuple): End point.
        b (tuple): Start point.
    '''
    return a[0] - b[0], a[1] - b[1], a[2] - b[2]


def cross(a: tuple, b: tuple) -> tuple:
    '''
    Returns the cross product, exact for integer grid edges.
    Arguments:
        a (tuple): First vector.
        b (tuple): Second vector.
    '''
    x, y, z = a
    u, v, w = b
    return y * w - z * v, z * u - x * w, x * v - y * u


class Car(Scene):
    '''The source scene with its embedded geometry and animation keys.'''

    def __init__(self, path: str):
        '''
        Reads a binary glTF.
        Arguments:
            path (str): The exported car.
        '''
        with open(path, "rb") as f:
            magic, version, _, size, kind = struct.unpack("<4sIII4s", f.read(20))
            if (magic, version, kind) != (b"glTF", 2, b"JSON"):
                raise ValueError(f"{path} is not a binary glTF 2.0 file")
            super().__init__(json.loads(f.read(size)))
            size, kind = struct.unpack("<I4s", f.read(8))
            if kind != b"BIN\0":
                raise ValueError("The mask needs an embedded buffer")
            self.data = f.read(size)
        low, high = self.box()
        self.cm = (high[2] - low[2]) / 470  # CarView fits +Z to 4.7 m.

    def read(self, index: int) -> list:
        '''
        Returns an accessor's values as tuples, including interleaved vertices.
        Arguments:
            index (int): The accessor in the source glTF.
        '''
        a = self.gltf["accessors"][index]
        view = self.gltf["bufferViews"][a["bufferView"]]
        if view["buffer"] != 0 or "sparse" in a:
            raise ValueError("The mask needs dense accessors in the embedded buffer")
        value = struct.Struct("<" + WIDTHS[a["type"]] * COMPONENTS[a["componentType"]])
        offset = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = view.get("byteStride", value.size)
        return [value.unpack_from(self.data, offset + i * stride) for i in range(a["count"])]

    def is_glass(self, primitive: dict) -> bool:
        '''
        Tells a window by its material's name, as CarView does.
        Arguments:
            primitive (dict): One material's share of a mesh.
        '''
        if "material" not in primitive:
            return False
        return "glass" in self.gltf["materials"][primitive["material"]].get("name", "").lower()

    def triangles(self, index: int, glass: bool):
        '''
        Yields one part's triangles in whole centimetres in the car's space.
        Arguments:
            index (int): A mesh node, possibly split across several materials.
            glass (bool): Whether to give its windows, or all but them.
        '''
        points, indices = [], []
        for primitive in self.gltf["meshes"][self.nodes[index]["mesh"]]["primitives"]:
            if primitive.get("mode", 4) != 4 or self.is_glass(primitive) != glass:
                continue
            start = len(points)
            positions = self.read(primitive["attributes"]["POSITION"])
            points.extend(self.place(index, p) for p in positions)
            if "indices" in primitive:
                indices.extend(start + i for i, in self.read(primitive["indices"]))
            else:
                indices.extend(range(start, len(points)))

        if not points or all(max(axis) - min(axis) < 4 * self.cm for axis in zip(*points)):
            return
        grid = [tuple(round(x / self.cm) for x in p) for p in points]
        it = iter(indices)
        for i, j, k in zip(it, it, it):
            yield grid[i], grid[j], grid[k]

    def parts(self) -> dict:
        '''
        Groups meshes by the hinge they ride, with None for the stationary body: for each
        its opaque triangles and its windows'.
        '''
        groups = {None: ([], [])}
        for i, node in enumerate(self.nodes):
            if node.get("name") in ACTIONS:
                groups[i] = ([], [])
        for i, node in enumerate(self.nodes):
            if "mesh" not in node or "skin" in node:
                continue
            owner = i
            while owner not in groups:
                owner = self.parents.get(owner)
            solid, windows = groups[owner]
            solid.extend(self.triangles(i, False))
            # A window's inner pane would dim her a second time.
            if "inner" not in node.get("name", "").lower():
                windows.extend(self.triangles(i, True))
        return groups

    def keys(self, index: int, path: str, sampler: dict) -> list:
        '''
        Bakes a hinge's motion into the model's axes, relative to its shut pose.
        Arguments:
            index (int): The source hinge.
            path (str): The animated transform property.
            sampler (dict): The channel's keyframes and interpolation.
        '''
        parent = self.parents.get(index)
        origin = self.place(parent)
        values = self.read(sampler["output"])
        if path == "translation":
            keys = [self.place(parent, p) for p in values]
            if sampler.get("interpolation") == "CUBICSPLINE":
                # Each key is flanked by tangents, which have no translation.
                keys = [p if i % 3 == 1 else difference(p, origin) for i, p in enumerate(keys)]
            return keys
        if path != "rotation":
            raise ValueError(f"Unexpected hinge channel: {path}")

        # A rotation axis is a normal. Cross the parent's axes to retain the
        # sense of the turn even in a mirrored frame, stripping off the scale.
        axes = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]
        a, b, c = (difference(self.place(parent, axis), origin) for axis in axes)
        frame = []
        for normal in (cross(b, c), cross(c, a), cross(a, b)):
            length = math.hypot(*normal)
            frame.append(tuple(component / length for component in normal))

        # The vertices include the shut rotation. Only the vector part of
        # q * inverse(shut) changes basis when expressed in the car's frame.
        i, j, k, w = self.nodes[index].get("rotation", (0, 0, 0, 1))
        keys = []
        for x, y, z, s in values:
            dx = w*x - s*i + z*j - y*k
            dy = w*y - s*j + x*k - z*i
            dz = w*z - s*k + y*i - x*j
            vector = tuple(u*dx + v*dy + t*dz for u, v, t in zip(*frame))
            keys.append((*vector, s*w + x*i + y*j + z*k))
        return keys


def clean(triangles) -> list:
    '''
    Keeps one face per set of three non-collinear grid points.
    Arguments:
        triangles (iterable): Faces in their original winding order.
    '''
    faces = {}
    for a, b, c in triangles:
        if cross(difference(b, a), difference(c, a)) != (0, 0, 0):
            faces[tuple(sorted((a, b, c)))] = (a, b, c)
    return list(faces.values())


def reduce_body(faces: list) -> list:
    '''
    Collapses the shortest edges when the centimetre grid alone exceeds the budget.
    Arguments:
        faces (list): The body's surviving grid triangles.
    '''
    while len(faces) > BODY_LIMIT:
        edges = Counter(tuple(sorted(edge)) for a, b, c in faces
                        for edge in ((a, b), (b, c), (c, a)))
        # Keep open edges in place around windows and doorways. A kept endpoint
        # can take several neighbours but cannot itself move in the same pass.
        keep = {p: p for edge, count in edges.items() if count == 1 for p in edge}
        remaining = len(faces)
        for a, b in sorted(edges, key=lambda edge: math.dist(*edge)):
            if b in keep:
                a, b = b, a
            if b in keep or keep.get(a, a) != a:
                continue
            keep[a] = keep[b] = a
            remaining -= 2  # A shared edge normally removes two faces.
            if remaining <= BODY_LIMIT:
                break
        if remaining == len(faces):
            raise ValueError("Cannot simplify the body without moving open edges")
        faces = clean(tuple(keep.get(p, p) for p in face) for face in faces)
    return faces


class Mask:
    '''A binary glTF with a single double-sided material shared by all parts.'''

    def __init__(self):
        '''Starts an empty scene with one embedded buffer.'''
        self.data = bytearray()
        self.gltf = {
            "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": []}],
            "nodes": [], "meshes": [], "materials": [{"doubleSided": True}],
            "accessors": [], "bufferViews": [],
        }

    def add(self, values: list, kind: str, target: int | None = None) -> int:
        '''
        Appends tightly packed values and returns their accessor index.
        Arguments:
            values (list): Position, index or keyframe tuples.
            kind (str): The glTF accessor type.
            target (int or None): Vertex or index buffer, omitted for animation keys.
        '''
        component = 5125 if target == ELEMENT_ARRAY_BUFFER else 5126
        pack = struct.Struct("<" + WIDTHS[kind] * COMPONENTS[component]).pack
        offset = len(self.data)
        self.data.extend(b"".join(pack(*v) for v in values))
        index = len(self.gltf["accessors"])
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(self.data) - offset}
        if target is not None:
            view["target"] = target
        self.gltf["bufferViews"].append(view)
        accessor = {"bufferView": index, "componentType": component,
                    "count": len(values), "type": kind}
        if target == ARRAY_BUFFER or (target is None and kind == "SCALAR"):
            accessor.update(min=list(map(min, zip(*values))), max=list(map(max, zip(*values))))
        self.gltf["accessors"].append(accessor)
        return index

    def part(self, car: Car, hinge: int | None, faces: list, parent: int | None = None) -> int:
        '''
        Adds one indexed surface, with its origin exactly on the unsnapped hinge.
        Arguments:
            car (Car): The source scene.
            hinge (int or None): The moving node, or None for the body.
            faces (list): Grid triangles in model space.
            parent (int or None): The part these are the windows of.
        '''
        name = car.nodes[hinge]["name"] if hinge is not None else "Body"
        if parent is not None:
            name += "_Glass"
        pivot = car.place(hinge)
        vertices = {}
        indices = [(vertices.setdefault(p, len(vertices)),) for face in faces for p in face]
        positions = [tuple(x * car.cm - t for x, t in zip(p, pivot)) for p in vertices]
        primitive = {
            "attributes": {"POSITION": self.add(positions, "VEC3", ARRAY_BUFFER)},
            "indices": self.add(indices, "SCALAR", ELEMENT_ARRAY_BUFFER),
            "material": 0,
        }
        index = len(self.gltf["nodes"])
        self.gltf["meshes"].append({"name": name, "primitives": [primitive]})
        if parent is None:
            self.gltf["nodes"].append({"name": name, "translation": pivot, "mesh": index})
            self.gltf["scenes"][0]["nodes"].append(index)
        else:
            self.gltf["nodes"].append({"name": name, "mesh": index})
            self.gltf["nodes"][parent].setdefault("children", []).append(index)
        return index

    def animations(self, car: Car, parts: dict) -> None:
        '''
        Keeps just the hinges' own tracks. Windows and struts ride their part rigidly.
        Arguments:
            car (Car): The source scene.
            parts (dict): Source hinge indices mapped to mask node indices.
        '''
        for action in car.gltf.get("animations", []):
            channels, samplers = [], []
            for channel in action["channels"]:
                target = channel["target"]
                hinge, path = target["node"], target["path"]
                if hinge not in parts or action.get("name") != ACTIONS[car.nodes[hinge]["name"]]:
                    continue
                sampler = action["samplers"][channel["sampler"]]
                keys = car.keys(hinge, path, sampler)
                target = {"node": parts[hinge], "path": path}
                channels.append({"target": target, "sampler": len(samplers)})
                samplers.append({
                    **sampler,
                    "input": self.add(car.read(sampler["input"]), "SCALAR"),
                    "output": self.add(keys, "VEC4" if path == "rotation" else "VEC3"),
                })
            if channels:
                self.gltf.setdefault("animations", []).append({
                    "name": action["name"], "channels": channels, "samplers": samplers,
                })

    def write(self, path: str) -> None:
        '''
        Writes a GLB with both chunks aligned to four bytes.
        Arguments:
            path (str): Destination file.
        '''
        self.gltf["buffers"] = [{"byteLength": len(self.data)}]
        doc = json.dumps(self.gltf, separators=(",", ":")).encode()
        doc += b" " * (-len(doc) % 4)
        size = 28 + len(doc) + len(self.data)
        with open(path, "wb") as f:
            f.write(struct.pack("<4sIII4s", b"glTF", 2, size, len(doc), b"JSON"))
            f.write(doc)
            f.write(struct.pack("<I4s", len(self.data), b"BIN\0"))
            f.write(self.data)


def main() -> None:
    '''Makes the mask named second from the model named first.'''
    source, output = sys.argv[1:]
    car = Car(source)
    mask = Mask()
    parts = {}
    for hinge, (solid, windows) in car.parts().items():
        faces = clean(solid)
        if not faces:
            continue
        part = mask.part(car, hinge, reduce_body(faces) if hinge is None else faces)
        if hinge is not None:
            parts[hinge] = part
        panes = clean(windows)
        if panes:
            mask.part(car, hinge, panes, part)
    if not mask.gltf["nodes"]:
        raise ValueError("No mask geometry found")
    mask.animations(car, parts)
    mask.write(output)


if __name__ == "__main__":
    main()
