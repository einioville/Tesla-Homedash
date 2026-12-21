import QtQuick
import frontend_v2

// The controls over the parked 3D car, after the Tesla app's: the frunk, the trunk and the charge
// port to open and close (with a cable in, the cable to release) and the lock over the roof, each
// on a line up from its point on the model. It shares the coordinates of `carView`, so it has to lie with its corner on the view's.
//
// A control is one piece, label, line and point, and rides its lid: it has one short line length and
// one side for as long as the view stands still, whether the lid is open or shut. They are worked
// out as the controls come up: for each in turn the ones nearest what is wanted with which it is
// clear, shut and open, of the others, of `keepClear`, of the home charger where it can be and,
// where there is room, of the car. One with no place is not shown, nor one whose point is out of
// sight.
Item {
    id: callouts

    required property CarView carView
    property bool shown: true
    // Items beside this one that no label or line may cross.
    property list<Item> keepClear
    property bool locked: false
    property bool frunkOpen: false
    property bool trunkOpen: false
    property bool chargePortOpen: false
    // A cable in the port, which the charge port's control then releases, and whether the car
    // reports it released (its latch open).
    property bool chargeCable: false
    property bool cableReleased: false
    // Where the home charger's box stands on the view; empty without it. A label is kept off it
    // where it can be and goes over it where it cannot, never left out for it.
    property rect chargerBox

    // `part`, "lock", "frunk", "trunk" or "chargePort", is to be locked or opened (on), or the reverse.
    signal asked(string part, bool on)

    // What was asked of this part will not come.
    function drop(part) {
        for (const control of controls)
            if (control.part === part)
                control.waiting = false
    }

    // Under the battery bar's and the corners' stats.
    readonly property real ceiling: 76
    readonly property list<PartCallout> controls: [lock, frunk, trunk, chargePort]
    readonly property var kept: keepClear.filter(item => item.visible)
                                         .map(item => Qt.rect(item.x - 8, item.y, item.width + 16, item.height + 4))
    readonly property var keptOfCharger: chargerBox.width > 0
                                         ? [Qt.rect(chargerBox.x - 4, chargerBox.y, chargerBox.width + 8, chargerBox.height)] : []
    // Whether the labels have their places: not once out of sight, where the car may turn any way.
    property bool arranged: false

    // Once per pass of the event loop, however many things moved in it.
    onShownChanged: Qt.callLater(arrange)
    onKeptChanged: Qt.callLater(arrange)
    onKeptOfChargerChanged: Qt.callLater(arrange)
    onWidthChanged: Qt.callLater(arrange)
    onHeightChanged: Qt.callLater(arrange)

    function apart(a, b, margin) {
        return a.x + a.width + margin <= b.x || b.x + b.width + margin <= a.x
            || a.y + a.height + margin <= b.y || b.y + b.height + margin <= a.y
    }

    // The car's upper edge every 16 px across: the hull of its outline.
    function skyline() {
        const outline = carView.outline()
        const edge = []
        for (let x = 0; x <= width + 16; x += 16) {
            let top = Infinity
            for (const a of outline) {
                for (const b of outline) {
                    if (a.x <= x && b.x >= x && b.x > a.x)
                        top = Math.min(top, a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x))
                }
            }
            edge.push(top)
        }
        return edge
    }
    function overCar(label, edge) {
        for (let i = Math.floor(label.x / 16); i <= Math.ceil((label.x + label.width) / 16); ++i)
            if (label.y + label.height > edge[i])
                return true
        return false
    }

    function arrange() {
        if (!shown || !carView.ready) {
            arranged = false
            return
        }
        const edge = skyline()
        // What the controls placed so far take, with their lids as they stand and either way.
        const now = { lines: [], labels: [] }
        const ever = { lines: [], labels: [] }
        const inSight = at => at.z > 0 && at.x > 0 && at.x < width && at.y > 0 && at.y < height
        let clear = kept
        const fits = (label, line, taken) =>
            label.x >= 8 && label.x + label.width <= width - 8 && label.y >= 8
                && clear.every(box => apart(box, label, 0) && apart(box, line, 0))
                && taken.labels.every(box => apart(box, label, 8) && apart(box, line, 5))
                && taken.lines.every(box => apart(box, label, 5) && apart(box, line, 5))
        // The cheapest rise and side that fit with the point at each of `places`, the shut one
        // first, or null.
        const choose = (control, places, taken) => {
            let best = null
            for (const rise of control.rises) {
                for (const side of control.isIcon ? [1] : [1, -1]) {
                    const cost = Math.abs(rise - control.rises[0]) + (side < 0 ? 12 : 0)
                                 + (!control.isIcon && overCar(control.labelAt(places[0], rise, side), edge) ? 60 : 0)
                    if ((!best || cost < best.cost)
                            && places.every(at => fits(control.labelAt(at, rise, side), control.lineFrom(at, rise), taken)))
                        best = { cost, rise, side }
                }
            }
            return best
        }
        for (const control of controls) {
            const places = control.places.filter(inSight)
            const seen = control.point.facing && inSight(control.restAt)
            clear = kept.concat(keptOfCharger)
            let best = seen ? choose(control, places, ever) ?? choose(control, [control.restAt], now) : null
            if (!best && seen && keptOfCharger.length > 0) {
                clear = kept
                best = choose(control, places, ever) ?? choose(control, [control.restAt], now)
            }
            control.placed = best !== null
            if (!best)
                continue
            control.rise = best.rise
            control.side = best.side
            now.labels.push(control.labelAt(control.restAt, best.rise, best.side))
            now.lines.push(control.lineFrom(control.restAt, best.rise))
            for (const at of places) {
                ever.labels.push(control.labelAt(at, best.rise, best.side))
                ever.lines.push(control.lineFrom(at, best.rise))
            }
        }
        arranged = true
    }

    component PartCallout: CarCallout {
        id: control

        required property string part
        required property CarView.CarPoint point
        // What the car reports: locked, or open.
        required property bool on
        // How far above its point the label may begin, the height wanted first. None is far.
        property list<real> rises: [64, 56, 48, 40, 32, 24, 72, 80, 88, 96, 104, 112]
        property bool placed: false
        // What a tap asks for.
        property bool wanted: !on

        // Where the point stands with its lid shut and open, and once it has swung as it is going.
        readonly property var places: isIcon ? [point.shutAt] : [point.shutAt, point.openAt]
        readonly property vector3d restAt: !isIcon && on ? point.openAt : point.shutAt

        at: point.at
        ceiling: callouts.ceiling
        shown: callouts.shown && callouts.arranged && placed
        onRestAtChanged: Qt.callLater(callouts.arrange)
        onLabelWidthChanged: Qt.callLater(callouts.arrange)
        onActivated: {
            waiting = true
            callouts.asked(part, wanted)
        }
        onOnChanged: waiting = false

        Timer {
            interval: Theme.carCommandTimeoutMs
            running: control.waiting
            onTriggered: control.waiting = false
        }
    }

    component LidCallout: PartCallout {
        action: waiting ? (on ? qsTr("Suljetaan…") : qsTr("Avataan…")) : on ? qsTr("Sulje") : qsTr("Avaa")
    }

    PartCallout {
        id: lock
        part: "lock"
        point: callouts.carView.lockPoint
        on: callouts.locked
        icon: callouts.locked ? "qrc:/resources/icons/lock.svg" : "qrc:/resources/icons/unlock.svg"
        tint: callouts.locked ? Theme.dataLabelValue : Theme.carCaution
        rises: [76, 68, 60, 50, 84, 92, 100]
    }
    LidCallout {
        id: frunk
        part: "frunk"
        point: callouts.carView.frunkPoint
        on: callouts.frunkOpen
        name: qsTr("Etutavaratila")
    }
    LidCallout {
        id: trunk
        part: "trunk"
        point: callouts.carView.trunkPoint
        on: callouts.trunkOpen
        name: qsTr("Tavaratila")
    }
    LidCallout {
        id: chargePort
        part: "chargePort"
        point: callouts.carView.chargePortPoint
        on: callouts.chargePortOpen
        // With a cable in, the port is open and the same command releases the cable; once the car
        // reports it released, the control says so and takes no taps until it is locked again.
        readonly property bool cable: callouts.chargeCable
        readonly property bool released: cable && callouts.cableReleased
        wanted: cable || !on
        tappable: !released
        name: cable ? qsTr("Latauskaapeli") : qsTr("Latausportti")
        action: !cable ? (waiting ? (on ? qsTr("Suljetaan…") : qsTr("Avataan…")) : on ? qsTr("Sulje") : qsTr("Avaa"))
                       : released ? qsTr("Vapautettu") : waiting ? qsTr("Vapautetaan…") : qsTr("Vapauta")
        onCableChanged: waiting = false
        onReleasedChanged: waiting = false
    }
}
