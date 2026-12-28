import QtQuick
import QtQuick3D
import "Wander.js" as Wander

// In carPlace coordinates. The caller supplies the dashboard's shared clock.
Node {
    id: walker

    property real cameraYaw: 40
    property bool freeRear: true
    readonly property var outing: Wander.create()

    function advance(seconds: real) {
        const f = Wander.advance(outing, Math.min(0.1, seconds), cameraYaw * Math.PI / 180, freeRear)
        walker.x = f.x
        walker.z = f.z
        walker.eulerRotation.y = f.yaw * 180 / Math.PI
        toy.pose(f)
    }

    Component.onCompleted: advance(0)

    Model {
        source: "#Rectangle"
        y: 0.006
        eulerRotation.x: -90
        scale: Qt.vector3d(0.0063, 0.0063, 1)
        materials: PrincipledMaterial {
            lighting: PrincipledMaterial.NoLighting
            alphaMode: PrincipledMaterial.Blend
            baseColorMap: Texture { source: "maps/Footprint.png" }
        }
        castsShadows: false
    }

    DirectionalLight {
        scope: toy
        eulerRotation: Qt.vector3d(-44, 20, 0)
        brightness: 0.35
        ambientColor: "#191615"
    }

    Plush {
        id: toy
        scale: Qt.vector3d(Wander.size, Wander.size, Wander.size)
    }
}
