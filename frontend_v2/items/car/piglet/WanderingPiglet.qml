import QtQuick
import QtQuick3D
import "Wander.js" as Wander

// In carPlace coordinates. The caller supplies the dashboard's shared clock.
Node {
    id: walker

    // Where the camera stands, from the floor under the car's middle. Numbers, as they are read at
    // every step (../../../CLAUDE.md, *QML ↔ C++ traps*).
    property real eyeX: 6
    property real eyeY: 4
    property real eyeZ: 7
    // How far its picture reaches to a side and up, a metre before it.
    property real eyeWide: 0.4
    property real eyeTall: 0.3
    property bool freeRear: true
    readonly property var outing: Wander.create()
    // Whether she stands where she no longer may: the rear closed while she was there.
    // Set at each step rather than bound, which would judge her new x with her old z.
    property bool astray: false
    // Whether she sleeps, when half the steps are enough.
    property bool calm: false
    // Where her head is over the floor, wherever she leans it.
    property real headX: 0
    property real headZ: 0

    // Beside the driver's door again; for the caller, once she is out of sight.
    function reappear() {
        Wander.restart(outing, Wander.start())
        advance(0)
    }
    // She was tapped: she waves, or runs behind the car and peeks round it.
    function call() {
        Wander.call(outing, eye())
    }
    function eye() {
        return { x: eyeX, y: eyeY, z: eyeZ, wide: eyeWide, tall: eyeTall }
    }
    // Whether the car stands between the camera and her body, and her head.
    function bodyCovered(): bool {
        return Wander.covered(walker.x, 0.3, walker.z, eye())
    }
    function headCovered(): bool {
        return Wander.covered(headX, 0.5, headZ, eye())
    }
    function advance(seconds: real) {
        const f = Wander.advance(outing, Math.min(0.15, seconds), eye(), freeRear)
        walker.position = Qt.vector3d(f.x, 0, f.z)
        walker.eulerRotation.y = f.yaw * 180 / Math.PI
        toy.pose(f)
        shadow.z = -0.09 * f.sit
        headX = f.x + 0.2 * f.lean * Math.cos(f.yaw)
        headZ = f.z - 0.2 * f.lean * Math.sin(f.yaw)
        calm = Wander.calm(outing)
        astray = Wander.astray(outing)
    }

    Component.onCompleted: advance(0)

    Model {
        id: shadow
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
