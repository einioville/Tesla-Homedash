#!/usr/bin/env python3
"""Write the studio the dashboard's 3D car is lit by and reflects, as a Radiance HDR.

The car (frontend_v2/items/car/CarView.qml) is lit by this picture of a dark studio and
mirrors it: a broad light overhead along the car, the sun, reflected along the whole roof
and the windscreen; low lights along both sides; and a bright horizon that draws a line
along the shoulders. The picture is equirectangular, 360° across and 180° down, its top row
straight up, its centre column (+z here) along the car: CarView turns it with the car.

Run it again after changing a light and commit both this file and its output:

    python3 scripts/gen-car-studio.py

Pure Python, no packages: it writes frontend_v2/resources/car/studio.hdr.
"""

import math
import struct
from pathlib import Path

WIDTH = 512
HEIGHT = 256
OUTPUT = Path(__file__).resolve().parent.parent / "frontend_v2/resources/car/studio.hdr"


def smooth_box(a, half, soft):
    """Return 1 inside a band, 0 outside it, with a smooth edge.

    Args:
        a (float): Distance from the band's centre, in its own units (e.g. 0.3).
        half (float): Half the band's width, in the same units (e.g. 1.2).
        soft (float): Width of the edge over which it falls from 1 to 0 (e.g. 0.1).
    """
    t = min(max((half - abs(a)) / soft + 0.5, 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


def radiance(x, y, z):
    """Return the studio's light seen along a direction.

    Args:
        x (float): The direction's component across the car (e.g. 0.2).
        y (float): Its component up (e.g. 0.9).
        z (float): Its component along the car (e.g. 0.4).
    """
    light = 0.02

    # The horizon a little brighter, as the wall of a lit studio meets its floor: the line
    # along the shoulders, where the body turns from facing up to facing out.
    elevation = math.asin(max(-1.0, min(1.0, y)))
    light += 0.5 * math.exp(-((elevation - 0.03) / 0.04) ** 2)

    if y > 0.02:
        # The sun: a broad soft light overhead along the car and longer than it, measured on
        # the ceiling's plane, so the roof glass carries its reflection from end to end, as
        # in Tesla's own view. A round light stopped short and left most of the roof dark; a
        # box across the car showed on the glass as a bar.
        light += 8.0 * smooth_box(x / y, 0.6, 0.4) * smooth_box(z / y, 3.0, 1.0)
        # Low lights along both sides, for a line down each flank (on a darker paint; the
        # white car barely shows it). Kept faint, with the horizon: brighter, they lit the
        # lower doors as brightly as the roof.
        light += 2.0 * smooth_box(z / max(abs(x), 1e-6), 1.2, 0.6) * smooth_box(elevation - 0.2, 0.08, 0.06)

    return light


def rgbe(r, g, b):
    """Return a colour as Radiance's shared-exponent bytes.

    Args:
        r (float): Linear red (e.g. 0.5).
        g (float): Linear green (e.g. 0.5).
        b (float): Linear blue (e.g. 0.5).
    """
    top = max(r, g, b)
    if top < 1e-32:
        return 0, 0, 0, 0
    mantissa, exponent = math.frexp(top)
    scale = mantissa * 256.0 / top
    return int(r * scale), int(g * scale), int(b * scale), exponent + 128


def encode_channel(values):
    """Return one channel of a scanline run-length encoded as Radiance's new format does.

    Args:
        values (list[int]): The channel's bytes across the scanline (e.g. [0, 0, 7]).
    """
    out = bytearray()
    i = 0
    n = len(values)
    while i < n:
        run = 1
        while i + run < n and run < 127 and values[i + run] == values[i]:
            run += 1
        if run > 2:
            out += bytes((128 + run, values[i]))
            i += run
            continue
        start = i
        while i < n and i - start < 128:
            if i + 2 < n and values[i] == values[i + 1] == values[i + 2]:
                break
            i += 1
        out.append(i - start)
        out += bytes(values[start:i])
    return out


def main():
    """Render the studio and write it to OUTPUT."""
    data = bytearray(b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n")
    data += f"-Y {HEIGHT} +X {WIDTH}\n".encode()
    for row in range(HEIGHT):
        theta = (row + 0.5) / HEIGHT * math.pi
        pixels = []
        for col in range(WIDTH):
            phi = (col + 0.5) / WIDTH * 2.0 * math.pi - math.pi
            light = radiance(math.sin(theta) * math.sin(phi), math.cos(theta),
                             math.sin(theta) * math.cos(phi))
            pixels.append(rgbe(light, light, light))
        data += struct.pack("!BBH", 2, 2, WIDTH)
        for channel in range(4):
            data += encode_channel([p[channel] for p in pixels])
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_bytes(data)
    print(f"{OUTPUT} ({len(data)} bytes)")


if __name__ == "__main__":
    main()
