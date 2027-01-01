import QtQuick
import QtQuick3D
import "Cable.js" as Cable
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
    // Which side doors of the real car stand open.
    property bool openFL: false
    property bool openFR: false
    property bool openRL: false
    property bool openRR: false
    // Whether she is to keep off the car's top.
    property bool barred: false
    // How far open, of 1, the frunk's lid is on the screen.
    property real lidOpen: 0
    // How far down, of 1, the window she asked for is.
    property real paneDown: 0
    // Where the home charger's cable really is, "in" the car or "out" of it; "" with no charger beside the car.
    property string realCable: ""
    readonly property var outing: Wander.create()
    // Whether she is in the car, and the side door she needs open to get in or out: front left, front
    // right, rear left, rear right, -1 for none.
    property bool aboard: false
    property int door: -1
    // The back door she got in by, or whose window she has gone to since.
    property int seat: 2
    // Whether she is on the back seat with the doors shut, and the back door whose window she wants down, -1
    // for none.
    property bool inside: false
    property int window: -1
    // How far open, of 1, she needs the frunk's lid.
    property real lid: 0
    // Where the charger's plug is to wait for her, "in" the car or "out" of it, "" if it is not; whether its
    // cable is hers, to be shown as `outing.cable` has it and not as the model does, and then whether the plug
    // has come loose; and whether she is round the charger, which may stand before her.
    property string plugWaits: ""
    property bool cableLoose: false
    property bool plugOut: false
    property bool byCharger: false
    // Whether she stands where she no longer may: the rear closed while she was there.
    // Set at each step rather than bound, which would judge her new x with her old z.
    property bool astray: false
    // Whether she sleeps, when half the steps are enough.
    property bool calm: false
    // Where her head is, wherever she leans it, tips it over the car's edge or folds it over her knees.
    property real headX: 0
    property real headY: 0.5
    property real headZ: 0

    // Beside the driver's door again; for the caller, once she is out of sight.
    function reappear() {
        outing.aboard = false
        outing.freeRear = freeRear
        outing.doors = doors()
        outing.cable = null
        Wander.restart(outing, Wander.start(outing))
        advance(0)
    }
    // In the car at once, until alight() or hopOut(); for the caller, while she is out of sight.
    function ride() {
        outing.cable = null
        Wander.putIn(outing, eye())
        advance(0)
    }
    // Out of the back of the car by one of its doors, and into it by the nearer.
    function alight(door: int) {
        Wander.alight(outing, door)
        advance(0)
    }
    function board() {
        Wander.want(outing)
    }
    // Out again from the window she waits at, as the car did not leave.
    function hopOut() {
        Wander.hopOut(outing)
        advance(0)
    }
    // The driver left again before she was in.
    function stay() {
        Wander.relent(outing)
    }
    // Whether she would leave what she is at for the charger's plug.
    function fetches(): bool {
        return !cableLoose && Wander.fetches(outing)
    }
    // The real cable went into the car, or came out of it: she goes to do the same with the charger's plug,
    // between the two poses of the model given (Cable.create()).
    function fetch(rest: var, end: var, goesIn: bool) {
        Wander.fetch(outing, Cable.create(rest, end, goesIn ? rest : end), goesIn ? "in" : "out")
        plugWaits = goesIn ? "out" : "in"
    }
    // Where a scene in a doorway leads, at once: nobody watches it.
    function settle() {
        if (aboard)
            return
        if (outing.wanted)
            ride()
        else if (door >= 0 || lid > 0 || walker.y > 0 || plugWaits !== "" || byCharger || cableLoose)
            reappear()
    }
    // She was tapped: she waves, runs behind the car and peeks round it, climbs into the frunk or hops into the car.
    function call() {
        Wander.call(outing, eye())
    }
    function doors() {
        return [openFL, openFR, openRL, openRR]
    }
    function eye() {
        return { x: eyeX, y: eyeY, z: eyeZ, wide: eyeWide, tall: eyeTall }
    }
    // Whether the car stands between the camera and her body, and her head. On the back seat only her head is
    // up at the window, on its side.
    function bodyCovered(): bool {
        if (inside)
            return true
        return Wander.covered(walker.x, walker.y + 0.3, walker.z, eye())
    }
    function headCovered(): bool {
        if (inside)
            return eyeX * walker.x < 0
        return Wander.covered(headX, headY, headZ, eye())
    }
    function advance(seconds: real) {
        const f = Wander.advance(outing, Math.min(0.15, seconds), eye(), freeRear, doors(),
                                 barred, lidOpen, paneDown, realCable)
        const lead = outing.cable
        const loose = lead !== null && Cable.advance(lead, Math.min(0.15, seconds), f, realCable === "in")
        plugOut = lead !== null && lead.out
        if (lead !== null && !loose && Wander.emptyHanded(outing))
            outing.cable = null
        walker.position = Qt.vector3d(f.x, f.y, f.z)
        walker.eulerRotation = Qt.vector3d(0, f.yaw * 180 / Math.PI, 0)
        toy.pose(f)
        // On the car it lies on the bonnet or the roof, held up a little from what curves under it.
        const back = -0.09 * f.sit
        shadow.y = f.ground - f.y + (f.ground > 0 ? 0.03 : 0.006) + back * Math.tan(f.slope)
        shadow.z = back
        // Fainter the higher she is over it, and gone before her view ends short of it.
        shadow.opacity = Wander.clamp(1.3 - (f.y - f.ground) / 0.35, 0, 1)
        shadow.eulerRotation = Qt.vector3d(-90 - f.slope * 180 / Math.PI, 0, 0)
        aboard = outing.aboard
        seat = outing.seat
        door = f.door
        lid = f.lid
        inside = f.inside
        window = f.window ? outing.seat : -1
        cableLoose = loose
        plugWaits = !outing.waits ? "" : outing.errand === "in" ? "out" : "in"
        byCharger = outing.byCharger
        const aside = 0.2 * f.lean, ahead = 0.5 * Math.sin(f.tilt) + 0.05 * f.duck
        headX = f.x + aside * Math.cos(f.yaw) + ahead * Math.sin(f.yaw)
        headY = f.y + 0.5 * Math.cos(f.tilt) - 0.26 * f.duck
        headZ = f.z - aside * Math.sin(f.yaw) + ahead * Math.cos(f.yaw)
        calm = Wander.calm(outing)
        astray = Wander.astray(outing)
    }

    // Unless she was put in the car as this was made.
    Component.onCompleted: if (!aboard) reappear()

    Model {
        id: shadow
        source: "#Rectangle"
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
