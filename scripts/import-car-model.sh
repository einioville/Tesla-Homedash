#!/usr/bin/env bash
# Import the dashboard's 3D car: convert a model with Qt's balsam into the folder the
# frontend loads it from. The model is bought and under copyright, so it lives in
# neither git nor the binary (frontend_v2/items/car/CLAUDE.md).
#
# Usage: scripts/import-car-model.sh [options] <model> [<file or folder>...]
#
#   <model>                 Anything balsam reads. Best is glTF 2.0 (.glb), which keeps
#                           metalness, roughness and see-through glass; .dae, .fbx and
#                           .obj lose them. Its nose must face +Z, glTF's forward.
#   <file or folder>        What the model names by file name, such as its textures,
#                           put beside it for the conversion; a folder gives its files.
#
# Options:
#   -o, --output <dir>      Where to write. Default: ~/.config/Tesla-Homedash/car, the
#                           folder the frontend reads. Replaced whole, so it must be
#                           empty, missing or an earlier import.
#   -q, --qt-prefix <path>  The Qt kit whose balsam converts. Default: $QTDIR, else the
#                           newest ~/Qt/*/gcc_64 — the kit the app runs on, since the
#                           mesh format follows Qt's version.
#   -h, --help              Show this help
#
# Example:
#   ./scripts/import-car-model.sh "Tesla Model 3 2026/Source/model3.dae" \
#       "Tesla Model 3 2026/Textures"
set -euo pipefail

OUTPUT="${XDG_CONFIG_HOME:-$HOME/.config}/Tesla-Homedash/car"
QT_PREFIX=""
MODEL=""
EXTRAS=()

usage() { sed -n '3,/^[^#]/{/^#/p}' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o|--output)    OUTPUT="${2:?--output needs a value}"; shift 2 ;;
        -q|--qt-prefix) QT_PREFIX="${2:?--qt-prefix needs a value}"; shift 2 ;;
        -h|--help)      usage; exit 0 ;;
        -*) echo "unknown option: $1" >&2; usage >&2; exit 1 ;;
        *)  if [[ -z "$MODEL" ]]; then MODEL="$1"; else EXTRAS+=("$1"); fi; shift ;;
    esac
done
[[ -n "$MODEL" ]] || { usage >&2; exit 1; }
[[ -f "$MODEL" ]] || { echo "No such model file: $MODEL" >&2; exit 1; }

if [[ -z "$QT_PREFIX" ]]; then
    if [[ -n "${QTDIR:-}" && -x "$QTDIR/bin/balsam" ]]; then
        QT_PREFIX="$QTDIR"
    else
        QT_PREFIX="$(find "$HOME/Qt" -maxdepth 2 -type d -name gcc_64 2>/dev/null | sort -V | tail -1)"
    fi
fi
BALSAM="$QT_PREFIX/bin/balsam"
[[ -x "$BALSAM" ]] || { echo "No balsam in ${QT_PREFIX:-~/Qt/*/gcc_64}/bin (pass --qt-prefix)" >&2; exit 1; }

# Refuse to replace a folder that is not an earlier import: it is deleted whole.
if [[ -e "$OUTPUT" && ! -f "$OUTPUT/Car.qml" && -n "$(ls -A "$OUTPUT" 2>/dev/null)" ]]; then
    echo "$OUTPUT holds something other than an imported car; not replacing it" >&2
    exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/in"

# balsam names its QML after the source file, and the frontend loads Car.qml; links
# keep the source's neighbours findable without copying them.
EXT="${MODEL##*.}"
ln -s "$(realpath "$MODEL")" "$STAGE/in/car.${EXT,,}"
for extra in "${EXTRAS[@]}"; do
    if [[ -d "$extra" ]]; then
        find "$(realpath "$extra")" -maxdepth 1 -type f -exec ln -sf -t "$STAGE/in" {} +
    elif [[ -f "$extra" ]]; then
        ln -sf "$(realpath "$extra")" "$STAGE/in/"
    else
        echo "No such file or folder: $extra" >&2; exit 1
    fi
done

# One mesh with a subset per material: the source's hundreds of parts would be as many
# draw calls on the Pi. A part the model animates (a door) keeps a node and a mesh of its
# own, merged the same way. --manualAnimations, as balsam's own animations play in a loop
# from the moment the car loads: all its doors swinging, and the card redrawn for ever.
# With levels of detail, which Qt picks by the car's size on screen: the driving view, from
# far off, draws a small part of the car's triangles (frontend_v2/items/car/CLAUDE.md).
# balsam names each texture it cannot find ("Failed to find texture") and leaves it out.
"$BALSAM" --optimizeMeshes --optimizeGraph --joinIdenticalVertices --generateMeshLevelsOfDetail \
    --manualAnimations \
    -o "$STAGE/out" "$STAGE/in/car.${EXT,,}" 2>&1 | grep -v '^generated file:' >&2 || true
[[ -f "$STAGE/out/Car.qml" ]] || { echo "balsam wrote no Car.qml from $MODEL" >&2; exit 1; }

# What --optimizeGraph loses, read from the model itself: the points the dashboard's controls
# attach to and the car's true box. Only a binary glTF can have the points.
if [[ "${EXT,,}" == glb ]]; then
    python3 "$(dirname "$0")/annotate-car-model.py" "$MODEL" "$STAGE/out/Car.qml"

    # Normals split shared vertices even at lower levels of detail. Stage the
    # optional mask apart so a failed balsam run leaves no partial QML to load.
    if ! python3 "$(dirname "$0")/make-car-mask.py" "$MODEL" "$STAGE/carMask.glb" ||
       ! "$BALSAM" --generateMeshLevelsOfDetail --manualAnimations --disable-optimizeGraph \
           --disable-generateNormals --disable-generateSmoothNormals --disable-recalculateLodNormals \
           -o "$STAGE/mask" "$STAGE/carMask.glb" 2>&1 | sed '/^generated file:/d' >&2 ||
       [[ ! -f "$STAGE/mask/CarMask.qml" || ! -d "$STAGE/mask/meshes" ]] ||
       ! mv "$STAGE/mask" "$STAGE/out/mask"; then
        echo "Warning: could not make the depth mask for $MODEL. Importing the car without it." >&2
    fi

    # The car's parts nobody sees with its lids shut, for the dashboard to leave out.
    python3 "$(dirname "$0")/find-hidden-parts.py" "$STAGE/out/Car.qml" "$QT_PREFIX/bin/qml" ||
        echo "Warning: could not tell the car's hidden parts. All of it will be drawn at every step of a turn." >&2
fi

mkdir -p "$(dirname "$OUTPUT")"
rm -rf "$OUTPUT.new" "$OUTPUT.old"
cp -r "$STAGE/out" "$OUTPUT.new"
[[ -e "$OUTPUT" ]] && mv "$OUTPUT" "$OUTPUT.old"
mv "$OUTPUT.new" "$OUTPUT"
rm -rf "$OUTPUT.old"

echo "Imported $(basename "$MODEL") into $OUTPUT ($(du -sh "$OUTPUT" | cut -f1)," \
     "$(grep -c 'Material {' "$OUTPUT/Car.qml") materials)."
echo "Restart the dashboard to show it. For another display, copy the folder as it is:"
echo "  rsync -a --delete '$OUTPUT/' <host>:.config/Tesla-Homedash/car/"
