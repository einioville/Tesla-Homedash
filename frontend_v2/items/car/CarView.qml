import QtQuick
import QtQuick.Shapes
import QtQuick3D

// The car on a turntable over a glossy floor: `yaw` turns it, the camera looks down on it
// from `pitch`. The model is whatever `source` names — the balsam output
// scripts/import-car-model.sh writes (CLAUDE.md beside this file) — so nothing here knows
// its scale or origin: once it has loaded, its bounds are measured, it is scaled and
// centred to a fixed size, and the camera backs off far enough to keep it in frame at any
// yaw. Its studio and its reflection's shader come from the app's resources.
Item {
    id: root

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

    // The floor's height in the scene, under the wheels: the car is centred on the origin.
    readonly property real floorY: -framing.size.y * framing.scale / 2

    // Where a point at height `y` under the car's centre is on screen, as a fraction of the
    // height down from the top, for the camera `distance` from the centre looking down
    // `pitchDeg`. Worked out here rather than asked of the view, which answers from the
    // camera's transform of the moment and can be a step behind a pitch just set.
    function screenFraction(y, pitchDeg, distance) {
        const p = pitchDeg * Math.PI / 180
        const depth = distance - y * Math.sin(p)
        const halfHeight = Math.tan(camera.fieldOfView / 2 * Math.PI / 180) * depth
        return 0.5 - 0.5 * y * Math.cos(p) / Math.max(1e-6, halfHeight)
    }

    // DAE and FBX carry no transparency and no roughness, so every material arrives opaque
    // and a perfect mirror (roughness 0). A material named for glass is tinted, made
    // see-through enough to show the cabin and half as reflective, as Tesla's view shows
    // dark glass: at full strength the overhead light paled the windscreen. Any other still at
    // roughness 0 gets a paint's sheen if plain and goes matte if textured (the tyres, the
    // cabin), which a sheen turned grey. A glTF export keeps its own, which this leaves alone.
    function finish(model) {
        for (let i = 0; i < model.materials.length; ++i) {
            const material = model.materials[i]
            if (!(material instanceof PrincipledMaterial))
                continue
            if (/glass/i.test(material.objectName)) {
                if (material.alphaMode === PrincipledMaterial.Default && material.opacity === 1) {
                    material.alphaMode = PrincipledMaterial.Blend
                    material.baseColor = "#0b0e12"
                    material.opacity = 0.8
                    material.roughness = 0.05
                    material.specularAmount = 0.5
                }
            } else if (material.roughness === 0 && material.metalness === 0) {
                material.roughness = material.baseColorMap ? 0.7 : 0.2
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

    // The scene both views draw: the car, its shadow, the floor's pool of light and the studio
    // it is all lit by. A node of its own that each view imports, as Qt shares one scene
    // between views; owned by one view and imported by the other, it drew in neither.
    Node {
        id: stage

        Texture {
            id: studio
            source: "qrc:/resources/car/studio.hdr"
        }

        // A faint pool of the studio's light on the floor round the car, as under Tesla's.
        // Round, so it need not turn with the car. A hair lower than the shadow, so it is
        // the farther of the two and drawn first, under it; facing up, it is culled from the
        // mirror's camera below and stays out of the reflection.
        Model {
            visible: framing.measured
            source: "#Rectangle"
            y: root.floorY + 0.001
            eulerRotation.x: -90
            // #Rectangle is 100 units a side: this makes the pool 1.9 car lengths across.
            scale: Qt.vector3d(framing.carLength * 1.9 / 100, framing.carLength * 1.9 / 100, 1)
            opacity: 0.14
            materials: PrincipledMaterial {
                lighting: PrincipledMaterial.NoLighting
                alphaMode: PrincipledMaterial.Blend
                baseColorMap: Texture {
                    sourceItem: Shape {
                        width: 256
                        height: 256
                        ShapePath {
                            strokeWidth: -1
                            fillGradient: RadialGradient {
                                centerX: 128; centerY: 128; centerRadius: 128
                                focalX: 128; focalY: 128
                                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 1) }
                                GradientStop { position: 0.45; color: Qt.rgba(1, 1, 1, 0.6) }
                                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
                            }
                            PathRectangle { width: 256; height: 256 }
                        }
                    }
                }
            }
        }

        Node {
            eulerRotation.y: root.yaw + root.frontQuarter

            Node {
                scale: Qt.vector3d(framing.scale, framing.scale, framing.scale)
                position: framing.center.times(-framing.scale)
                // Hidden until measured: the first frame, which loads the mesh, would show it
                // at the model's own size and place.
                visible: framing.measured

                Loader3D {
                    id: loader
                    source: root.source
                    onLoaded: {
                        framing.measured = false
                        for (const m of framing.models()) {
                            root.finish(m)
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
                y: root.floorY + 0.005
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

    // The car's reflection in a glossy floor, as in Tesla's own view: the same scene seen by
    // a camera mirrored below the floor, which turned upside down (carreflection.frag) is the
    // reflection the real camera would see, faded out below the wheels. It shares the car's
    // meshes and materials, so it costs a second draw of the car — at half the resolution
    // and without antialiasing, for a reflection that is soft and faint — and, like the car,
    // only while the car moves.
    View3D {
        id: mirror
        anchors.fill: parent
        importScene: stage
        camera: mirrorCamera
        explicitTextureWidth: Math.ceil(width / 2)
        explicitTextureHeight: Math.ceil(height / 2)
        // Drawn only through the effect: a View3D hidden or at opacity 0 renders nothing.
        layer.enabled: true
        layer.textureSize: Qt.size(explicitTextureWidth, explicitTextureHeight)
        layer.smooth: true
        layer.effect: ShaderEffect {
            property real floorLine: root.screenFraction(root.floorY, root.pitch, camera.z)
            property real reach: 0.3
            property real strength: 0.55
            fragmentShader: "qrc:/resources/shaders/carreflection.frag.qsb"
        }
        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            tonemapMode: SceneEnvironment.TonemapModeFilmic
            lightProbe: studio
            probeExposure: view.environment.probeExposure
            probeOrientation: view.environment.probeOrientation
        }

        Node {
            y: 2 * root.floorY
            eulerRotation.x: root.pitch

            PerspectiveCamera {
                id: mirrorCamera
                fieldOfView: camera.fieldOfView
                clipNear: camera.clipNear
                clipFar: camera.clipFar
                z: camera.z
            }
        }
    }

    View3D {
        id: view
        anchors.fill: parent
        importScene: stage
        camera: camera

        // Lit only by a dark studio that its paint and glass also mirror, with a broad light
        // overhead along the car, the sun (scripts/gen-car-studio.py draws it): the tops bright,
        // the sides falling into shade, as in Tesla's own view. No lights of its own: a light
        // from the front lit the car evenly and flattened that. An HDR file, not
        // ProceduralSkyTextureData, which regenerates its texture on the GUI thread at every
        // property set (220 ms on the dev box for a tinted sky).
        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.Medium
            tonemapMode: SceneEnvironment.TonemapModeFilmic
            lightProbe: studio
            probeExposure: 2.4
            // The studio turns with the car, so its lights keep their place on the body: the
            // light overhead stays along the roof from every side.
            probeOrientation: Qt.vector3d(0, root.yaw + root.frontQuarter, 0)
        }

        Node {
            eulerRotation.x: -root.pitch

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
                    const p = root.maxPitch * Math.PI / 180
                    const tall = (framing.size.y * s * Math.cos(p) + 2 * reach * Math.sin(p)) / 2
                    const vHalf = fieldOfView / 2 * Math.PI / 180
                    const hHalf = Math.atan(Math.tan(vHalf) * view.width / Math.max(1, view.height))
                    return Math.max(reach / Math.tan(hHalf), tall / Math.tan(vHalf)) * 1.04
                }
            }
        }
    }
}
