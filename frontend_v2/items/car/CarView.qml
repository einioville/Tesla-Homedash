import QtQuick
import QtQuick.Shapes
import QtQuick3D

// The car on a turntable: `yaw` turns it, the camera looks down on it from `pitch`.
// The model is whatever `source` names — the balsam output scripts/import-car-model.sh
// writes (CLAUDE.md beside this file) — so nothing here knows its scale or origin: once
// it has loaded, its bounds are measured, it is scaled and centred to a fixed size, and
// the camera backs off far enough to keep it in frame at any yaw.
//
// Nothing from the app is imported, so the scene can be loaded on its own by path to
// look at a newly imported model.
View3D {
    id: view

    property url source
    // Degrees about the car's vertical axis; 0 is the front three-quarter view.
    property real yaw: 0
    // Degrees the camera looks down from the horizon, within minPitch–maxPitch.
    readonly property real homePitch: 14
    readonly property real minPitch: 2
    readonly property real maxPitch: 40
    property real pitch: homePitch

    readonly property bool ready: framing.measured
    readonly property bool failed: loader.status === Loader3D.Error

    // The model's nose faces +Z (glTF's convention); yaw 0 turns it this far, so the
    // front and the driver's side face the camera.
    readonly property real frontQuarter: -35

    camera: camera

    // Lit by lights alone. A light probe would put a studio in the paint, but Qt takes
    // one only from an HDR file or ProceduralSkyTextureData, which regenerates its
    // texture on the GUI thread at every property set: measured 220 ms for a tinted
    // sky on the dev box, so about a second of the Pi's startup.
    environment: SceneEnvironment {
        backgroundMode: SceneEnvironment.Transparent
        antialiasingMode: SceneEnvironment.MSAA
        antialiasingQuality: SceneEnvironment.Medium
        tonemapMode: SceneEnvironment.TonemapModeFilmic
    }

    // DAE and FBX carry no transparency, so their glass arrives opaque; a material named
    // for glass that came through opaque is tinted and made see-through. A glTF export
    // keeps its own glass, which this leaves alone.
    function clearGlass(model) {
        for (let i = 0; i < model.materials.length; ++i) {
            const material = model.materials[i]
            if (material instanceof PrincipledMaterial && /glass/i.test(material.objectName)
                    && material.alphaMode === PrincipledMaterial.Default && material.opacity === 1) {
                material.alphaMode = PrincipledMaterial.Blend
                material.baseColor = "#0b0e12"
                material.opacity = 0.6
                material.roughness = 0.05
            }
        }
    }

    // After framing the car is `carLength` model units long, centred on the origin.
    QtObject {
        id: framing

        readonly property real carLength: 4.7
        property bool measured: false
        property vector3d center
        property vector3d size: Qt.vector3d(1, 1, 1)
        readonly property real scale: carLength / Math.max(size.x, size.z, 1e-6)

        function models() {
            const found = []
            const walk = node => {
                for (const child of node.children) {
                    if (child instanceof Model)
                        found.push(child)
                    walk(child)
                }
            }
            if (loader.item)
                walk(loader.item)
            return found
        }

        function measure() {
            const models = framing.models()
            if (models.length === 0)
                return
            let lo = Qt.vector3d(Infinity, Infinity, Infinity)
            let hi = Qt.vector3d(-Infinity, -Infinity, -Infinity)
            for (const m of models) {
                const b = m.bounds
                // Empty until the mesh has loaded, on the first frame that draws it.
                if (b.minimum.fuzzyEquals(b.maximum))
                    return
                for (let i = 0; i < 8; ++i) {
                    const corner = Qt.vector3d(i & 1 ? b.maximum.x : b.minimum.x,
                                               i & 2 ? b.maximum.y : b.minimum.y,
                                               i & 4 ? b.maximum.z : b.minimum.z)
                    const p = m.mapPositionToNode(loader, corner)
                    lo = Qt.vector3d(Math.min(lo.x, p.x), Math.min(lo.y, p.y), Math.min(lo.z, p.z))
                    hi = Qt.vector3d(Math.max(hi.x, p.x), Math.max(hi.y, p.y), Math.max(hi.z, p.z))
                }
            }
            center = lo.plus(hi).times(0.5)
            size = hi.minus(lo)
            measured = true
        }
    }

    Node {
        eulerRotation.x: -view.pitch

        PerspectiveCamera {
            id: camera
            // A long lens, as cars are photographed: the near end swells less.
            fieldOfView: 28
            clipNear: 0.5
            clipFar: 100
            // Far enough that the footprint's diagonal fits across at any yaw, and the
            // height plus the footprint tilted into view fits down at maxPitch. One
            // distance for every pitch: fitted to the pitch of the moment, the car
            // shrank as it was tilted toward its roof.
            z: {
                const s = framing.scale
                const reach = Math.hypot(framing.size.x * s, framing.size.z * s) / 2
                const p = view.maxPitch * Math.PI / 180
                const tall = (framing.size.y * s * Math.cos(p) + 2 * reach * Math.sin(p)) / 2
                const vHalf = fieldOfView / 2 * Math.PI / 180
                const hHalf = Math.atan(Math.tan(vHalf) * view.width / Math.max(1, view.height))
                return Math.max(reach / Math.tan(hHalf), tall / Math.tan(vHalf)) * 1.04
            }
        }
    }

    DirectionalLight {
        eulerRotation: Qt.vector3d(-50, -35, 0)
        brightness: 1.3
        ambientColor: Qt.rgba(0.32, 0.33, 0.35, 1)
    }
    DirectionalLight {
        eulerRotation: Qt.vector3d(-15, 140, 0)
        brightness: 0.45
    }
    DirectionalLight {
        eulerRotation: Qt.vector3d(-85, 0, 0)
        brightness: 0.35
    }

    Node {
        eulerRotation.y: view.yaw + view.frontQuarter

        Node {
            scale: Qt.vector3d(framing.scale, framing.scale, framing.scale)
            position: framing.center.times(-framing.scale)
            // Hidden until measured: the first frame, which loads the mesh, would show it
            // at the model's own size and place.
            visible: framing.measured

            Loader3D {
                id: loader
                source: view.source
                onLoaded: {
                    framing.measured = false
                    for (const m of framing.models()) {
                        view.clearGlass(m)
                        m.boundsChanged.connect(framing.measure)
                    }
                    Qt.callLater(framing.measure)
                }
            }
        }

        // A soft shadow under the car in place of shadow mapping: a lit ground would cover
        // the card behind, and a shadow map redrawn at every turn costs the Pi more.
        Model {
            visible: framing.measured
            source: "#Rectangle"
            y: -framing.size.y * framing.scale / 2 + 0.005
            eulerRotation.x: -90
            scale: Qt.vector3d(framing.size.x * framing.scale * 1.25 / 100,
                               framing.size.z * framing.scale * 1.35 / 100, 1)
            materials: PrincipledMaterial {
                lighting: PrincipledMaterial.NoLighting
                alphaMode: PrincipledMaterial.Blend
                baseColorMap: Texture {
                    sourceItem: Shape {
                        width: 128
                        height: 128
                        ShapePath {
                            strokeWidth: -1
                            fillGradient: RadialGradient {
                                centerX: 64; centerY: 64; centerRadius: 64
                                focalX: 64; focalY: 64
                                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.75) }
                                GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, 0.55) }
                                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0) }
                            }
                            PathRectangle { width: 128; height: 128 }
                        }
                    }
                }
            }
        }
    }
}
