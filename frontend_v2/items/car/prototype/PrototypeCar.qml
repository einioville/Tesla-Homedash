// PROTOTYPE — throwaway, not part of the app or its build. A parked-only copy of CarView.qml
// for the prototype windows: the real CarView needs the app's C++ types (the roads, the car's
// motion), which the `qml` tool cannot load. Same model, studio, framing, shadow, pool of
// light and floor reflection; no road and no drive view.
import QtQuick
import QtQuick.Shapes
import QtQuick3D

Item {
    id: root

    property url source
    property real yaw: 0
    readonly property real homePitch: 14
    readonly property real minPitch: 2
    readonly property real maxPitch: 40
    property real pitch: homePitch

    readonly property bool ready: framing.measured
    readonly property real frontQuarter: -35
    readonly property real floorY: -framing.size.y * framing.scale / 2

    function screenFraction(y, pitchDeg, distance) {
        const p = pitchDeg * Math.PI / 180
        const depth = distance - y * Math.sin(p)
        const up = y * Math.cos(p)
        const halfHeight = Math.tan(camera.fieldOfView / 2 * Math.PI / 180) * depth
        return 0.5 - 0.5 * up / Math.max(1e-6, halfHeight)
    }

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
        id: stage

        Texture {
            id: studio
            source: "../../../resources/car/studio.hdr"
        }

        Model {
            visible: framing.measured
            source: "#Rectangle"
            y: root.floorY + 0.001
            eulerRotation.x: -90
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

    View3D {
        id: mirror
        anchors.fill: parent
        importScene: stage
        camera: mirrorCamera
        explicitTextureWidth: Math.ceil(width / 2)
        explicitTextureHeight: Math.ceil(height / 2)
        layer.enabled: true
        layer.textureSize: Qt.size(explicitTextureWidth, explicitTextureHeight)
        layer.smooth: true
        layer.effect: ShaderEffect {
            property real floorLine: root.screenFraction(root.floorY, root.pitch, camera.z)
            property real reach: 0.3
            property real strength: 0.55
            // The app's build compiles it; build the frontend once before running this.
            fragmentShader: "../../../build/.qsb/resources/shaders/carreflection.frag.qsb"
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

        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.Medium
            tonemapMode: SceneEnvironment.TonemapModeFilmic
            lightProbe: studio
            probeExposure: 2.4
            probeOrientation: Qt.vector3d(0, root.yaw + root.frontQuarter, 0)
        }

        Node {
            eulerRotation.x: -root.pitch

            PerspectiveCamera {
                id: camera
                fieldOfView: 28
                clipNear: 0.5
                clipFar: 300
                z: fitted

                readonly property real fitted: {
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
