import QtQuick
import QtPositioning
import frontend_v2
import "../../app/Format.js" as Format
import "../weather/WeatherUtil.js" as WeatherUtil

// The car in 3D on the dashboard, turned under the finger as in the car's own screen:
// a sideways drag turns it, an upward or downward one looks at it from higher or lower
// (a drag does the one it starts out as, both from a diagonal start or once it heads
// clearly the other way), and a
// sideways flick spins it on. Two fingers pinch the camera nearer or farther, as does the
// wheel. A double tap, or `Theme.carIdleReturnMs` untouched, turns it back to the front
// three-quarter view and the zoom back. In D or R the camera swings behind it over
// `Theme.carDriveDuration` and the roads round it pass under it, as in the car's driving
// view, and stays there: no hand turns or zooms it then, as the Pi cannot keep up with that.
// The model is not in git (CLAUDE.md beside this file); without one the card says where it goes.
//
// Round the car, as in the car: the speed top left, the lock top right, the battery
// across the top with the range and charge under it (and, while charging, the power and
// the time left between the two), this month's driving bottom left
// and the odometer bottom right. They lie under the car, which covers them where they
// meet: the 3D view's background is clear. While the home charger reports a fault, a red warning
// triangle stands left of the battery bar, over the car, and a press on it asks for the fault in words.
//
// In park, with the view standing still, the controls of the frunk, the trunk, the charge port
// (with a cable in, the cable) and the lock stand over the car (CarCallouts.qml). A tap commands
// the real car, and the model follows the car's own telemetry.
//
// Parked at home, the home charger stands beside the car, its cable in the car while one is
// plugged in and its lamp on between sunset and sunrise (CLAUDE.md beside this file).
//
// The first page of the dashboard's PagedCard, which draws the card: the bottom stats'
// height (`footerHeight`) is its swipe strip, where the car takes no input.
Item {
    id: card

    property bool isCurrent: false
    // The triangle was pressed: the host shows the charger's fault.
    signal chargerFaultRequested
    readonly property real footerHeight: height - Math.min(monthStat.y, odometerStat.y)

    // Degrees the car turns per pixel dragged.
    readonly property real degPerPx: 0.45
    // A drag that starts within this many degrees of sideways only turns the car, one within
    // it of upright only tilts it, and one in between does both, as a scroll view's
    // directional lock: a finger swiping sideways rises or falls a little, which would tilt
    // the car all through the turn. A drag that later heads within that angle of the other way
    // moves both from there on, so one drag can turn the car and then tilt it: its way is that of
    // its last `axisFreePx` or so, each pixel weighing less the farther back it lies, so a turn
    // of the finger shows after about that much movement and a swipe's slow drift never does.
    readonly property real axisLockDeg: 30
    readonly property real axisFreePx: 24

    readonly property bool driving: Tesla.gear === "ShiftStateD" || Tesla.gear === "ShiftStateR"

    readonly property bool parked: Tesla.gear === "ShiftStateP"
    // The white front and red rear lights, as on the real car: on in gear or in N, and in park while
    // someone sits in the driver's seat. Nothing the car streams tells of them.
    readonly property bool lightsOn: driving || Tesla.gear === "ShiftStateN" || Tesla.driverSeatOccupied
    // Whether the car's turn signal flashes on the side `state` names; with the hazards both do.
    function signals(state) {
        return Tesla.lightsHazardsActive || Tesla.lightsTurnSignal === "TurnSignalStateBoth"
            || Tesla.lightsTurnSignal === state
    }
    // Whether the view is being turned or zoomed, by hand or on its own way back.
    readonly property bool turning: drag.active || pinch.active || wheel.active
                                    || spin.running || settling.running || driveSwing.running

    // Whether a hand may turn and zoom the car.
    readonly property bool handled: car.ready && !driving

    // How near the pinch and the wheel may bring the camera, as `car.zoom`: at the nearest it
    // stays clear of the car at every turn and tilt, as near at home, where it rests farther off for
    // the charger, as anywhere. Never farther than the rest view, which already holds the whole car.
    readonly property real maxZoom: 2.5 * car.backedOff
    function zoomTo(zoom) { car.zoom = Math.max(1, Math.min(maxZoom, zoom)) }
    onMaxZoomChanged: if (car.zoom > maxZoom) car.zoom = maxZoom

    // Where the car rests when no one turns it: the front three-quarter view, or from behind
    // while driving. Functions, not bindings: onDrivingChanged runs before a binding on
    // `driving` has caught up, and a stale rest pose left the car facing forward on the road.
    function restYaw() { return driving ? car.driveYaw : 0 }
    function restPitch() { return driving ? car.drivePitch : car.homePitch }
    function atRest() {
        return car.pitch === restPitch() && (car.yaw - restYaw()) % 360 === 0 && car.zoom === 1
    }

    // To `yaw`, `pitch` and `drive` the short way round and the zoom back, over `duration`.
    // Off screen it jumps, since a running animation redraws the whole window every frame.
    function settle(yaw, pitch, drive, duration) {
        spin.stop()
        idleReturn.stop()
        car.yaw = yaw + ((((car.yaw - yaw) % 360) + 540) % 360 - 180)
        if (!isCurrent) {
            settling.stop()
            driveSwing.stop()
            car.yaw = yaw
            car.pitch = pitch
            car.drive = drive
            car.zoom = 1
            return
        }
        settleYaw.to = yaw
        settlePitch.to = pitch
        settling.duration = duration
        settling.restart()
        if (car.drive !== drive || driveSwing.running) {
            driveSwing.to = drive
            driveSwing.duration = duration
            driveSwing.restart()
        }
    }

    // Back to where the car rests: the front three-quarter view, or behind it while driving.
    // Already there, nothing is started: a running animation redraws the whole window.
    function goHome() {
        if (atRest() && car.drive === (driving ? 1 : 0) && !driveSwing.running && !spin.running)
            return
        const shifting = (car.drive > 0) !== driving || driveSwing.running
        settle(restYaw(), restPitch(), driving ? 1 : 0, shifting ? Theme.carDriveDuration : Theme.carHomeDuration)
    }

    onDrivingChanged: goHome()
    Component.onCompleted: if (driving) goHome()
    onIsCurrentChanged: if (!isCurrent && (spin.running || settling.running || driveSwing.running)) goHome()

    readonly property real inset: 18

    Stat {
        id: speedStat
        x: card.inset
        y: card.inset - 8
        value: Format.num(Tesla.vehicleSpeed, "", 0)
        caption: qsTr("KM/H")
        valueSize: 52
    }

    // The backend's test too (charging_loader._is_charging): only the state delivering
    // energy says "charging"; Complete, Stopped and Starting do not.
    readonly property bool charging: Tesla.detailedChargeState.toLowerCase().includes("charging")
    // A cable in the port: any charge state but Disconnected, charging or not, and none before the
    // backend's snapshot.
    readonly property bool pluggedIn: Tesla.detailedChargeState !== ""
                                      && Tesla.detailedChargeState !== "DetailedChargeStateDisconnected"
    // Whether that is known from this connection to the backend: what is kept from the last one may be old,
    // and a cable that went in meanwhile is not news to be played (CarView.cableKnown).
    property bool chargeStateHeard: Tesla.detailedChargeState !== ""
    Connections {
        target: Tesla
        // Told for every report, also one that changes nothing.
        function onDetailedChargeStateChanged() { card.chargeStateHeard = Tesla.detailedChargeState !== "" }
    }
    Connections {
        target: Server
        function onConnectedChanged() {
            if (!Server.connected)
                card.chargeStateHeard = false
        }
    }
    // Within Theme.carHomeRadiusM of the home set in the Options view.
    readonly property bool atHome: {
        const home = Settings.valuesRevision >= 0 ? Settings.valueOf("home") : null
        const car = Tesla.location
        if (!home || home.lat === undefined || !car || car.latitude === undefined)
            return false
        return QtPositioning.coordinate(car.latitude, car.longitude)
                   .distanceTo(QtPositioning.coordinate(home.lat, home.lon)) <= Theme.carHomeRadiusM
    }
    // Between sunset and sunrise at the home, by the Weather view's sun times (WeatherUtil.dayness),
    // looked at once a minute while the car is at home.
    property date clock: new Date()
    Timer {
        interval: 60000
        repeat: true
        running: card.atHome
        onTriggered: card.clock = new Date()
    }
    readonly property bool night: WeatherUtil.dayness(clock, Weather.view.astro) < 0.5
    // How far a window is down for the model: a window part way down is shown a quarter down.
    function windowDown(state) {
        return state === "WindowStateOpened" ? 1 : state === "WindowStatePartiallyOpen" ? 0.25 : 0
    }

    Column {
        id: battery
        anchors.horizontalCenter: parent.horizontalCenter
        y: card.inset + 4

        BatteryBar {
            id: bar
            level: Tesla.batteryLevel
            limit: Tesla.chargeLimitSoc
            charging: card.charging
            active: card.isCurrent
        }

        Item { width: 1; height: 9 }

        // While charging: the power on the left, the time left to the charge limit on the
        // right, and a divider over the range and charge, which show at all times. Both read 0
        // until the car reports them, shown "—". ACChargingPower is AC only, so a DC charge
        // shows no power.
        Item {
            width: bar.width
            height: card.charging ? chargeStats.implicitHeight : 0
            opacity: card.charging ? 1 : 0
            clip: true

            Behavior on height {
                enabled: card.isCurrent
                NumberAnimation { duration: Theme.carChargeStatsDuration; easing.type: Easing.InOutCubic }
            }
            Behavior on opacity {
                enabled: card.isCurrent
                NumberAnimation { duration: Theme.carChargeStatsDuration }
            }

            Column {
                id: chargeStats
                width: parent.width

                Item {
                    width: parent.width
                    height: power.implicitHeight

                    Stat {
                        id: power
                        value: Tesla.aCChargingPower > 0 ? Format.num(Tesla.aCChargingPower, "", 1) : "—"
                        unit: "kW"
                        valueSize: 16
                    }
                    Row {
                        anchors.right: parent.right
                        spacing: 5

                        Repeater {
                            model: Tesla.timeToFullCharge > 0 ? Format.durationParts(Tesla.timeToFullCharge * 3600)
                                                              : [["—", ""]]
                            Stat {
                                required property var modelData
                                value: modelData[0]
                                unit: modelData[1]
                                valueSize: 16
                            }
                        }
                    }
                }

                Item { width: 1; height: 9 }
                Rectangle { width: parent.width; height: 1; color: Theme.cardDivider }
                Item { width: 1; height: 9 }
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 18

            Stat { value: Format.num(Tesla.predictedRange, "", 0); unit: "km"; valueSize: 20 }
            Stat { value: Format.num(Tesla.batteryLevel, "", 0); unit: "%"; valueSize: 20 }
        }
    }

    Column {
        id: lockStat
        anchors.right: parent.right
        anchors.rightMargin: card.inset
        y: card.inset
        spacing: 4

        TintedIcon {
            anchors.right: parent.right
            source: Tesla.locked ? "qrc:/resources/icons/lock.svg" : "qrc:/resources/icons/unlock.svg"
            tint: Tesla.locked ? Theme.dataLabelValue : Theme.carCaution
            iconSize: 30
        }
        Text {
            anchors.right: parent.right
            text: Tesla.locked ? qsTr("LUKITTU") : qsTr("LUKITSEMATTA")
            color: Tesla.locked ? Theme.cardTitle : Theme.carCaution
            font.family: Theme.fontFamily
            font.pixelSize: 11
            font.letterSpacing: 1.2
        }
    }

    Stat {
        id: monthStat
        x: card.inset
        anchors.bottom: parent.bottom
        anchors.bottomMargin: card.inset - 4
        value: Format.grouped(Tesla.drivenThisMonth, "")
        unit: "km"
        caption: qsTr("TÄSSÄ KUUSSA")
        valueSize: 24
    }

    Stat {
        id: odometerStat
        anchors.right: parent.right
        anchors.rightMargin: card.inset
        anchors.bottom: parent.bottom
        anchors.bottomMargin: card.inset - 4
        value: Format.grouped(Tesla.odometer, "")
        unit: "km"
        caption: qsTr("ODOMETER")
        valueSize: 24
        alignRight: true
    }

    // Moves with the map's car, every frame only while the drive view shows.
    CarMotion {
        id: carMotion
        source: Tesla
        live: card.isCurrent && card.driving
    }

    CarView {
        id: car
        anchors.fill: parent
        anchors.margins: 1
        source: CarModel.source
        motion: carMotion
        parked: card.parked
        reversing: Tesla.gear === "ShiftStateR"
        // None once the car's telemetry stops coming: the last speed heard would run the road on
        // for good.
        roadSpeed: carMotion.fresh ? (car.reversing ? -1 : 1) * Tesla.vehicleSpeed / 3.6 : 0
        live: card.isCurrent
        turning: card.turning
        pointsFollowed: callouts.inSight
        driverDoorOpen: Tesla.doorDriverFront
        passengerDoorOpen: Tesla.doorPassengerFront
        rearLeftDoorOpen: Tesla.doorDriverRear
        rearRightDoorOpen: Tesla.doorPassengerRear
        frunkOpen: Tesla.doorTrunkFront
        trunkOpen: Tesla.doorTrunkRear
        chargePortOpen: Tesla.chargePortDoorOpen
        windowFL: card.windowDown(Tesla.fdWindow)
        windowFR: card.windowDown(Tesla.fpWindow)
        windowRL: card.windowDown(Tesla.rdWindow)
        windowRR: card.windowDown(Tesla.rpWindow)
        maskSource: CarModel.maskSource
        driverSeated: Tesla.driverSeatOccupied
        chargerSource: CarModel.chargerSource
        chargerShown: card.atHome && card.parked
        cableConnected: card.pluggedIn
        cableKnown: card.chargeStateHeard
        charging: card.charging
        chargerLampOn: card.night
        chargerLight: Theme.carChargerLights[Charging.light]
        drl: card.lightsOn
        runningLights: card.lightsOn
        highBeams: Tesla.lightsHighBeams
        braking: Tesla.brakePedal
        turnLeft: card.signals("TurnSignalStateLeft")
        turnRight: card.signals("TurnSignalStateRight")
        weather: CarWeather {}
    }

    Text {
        anchors.centerIn: parent
        width: parent.width - 60
        visible: CarModel.source.toString() === "" || car.failed
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: car.failed ? qsTr("Automallin lataus epäonnistui")
                         : qsTr("Automallia ei ole tuotu\n%1").arg(CarModel.folder)
        color: Theme.cardNote
        font.family: Theme.fontFamily
        font.pixelSize: 13
        lineHeight: 1.3
    }

    NumberAnimation {
        id: spin
        target: car
        property: "yaw"
        duration: Theme.carSpinDuration
        // OutCubic starts at three times the average speed, so the spin carries on at
        // the speed it was let go at and slows to a stop.
        easing.type: Easing.OutCubic
        onStopped: idleReturn.restart()
    }

    ParallelAnimation {
        id: settling

        property int duration

        NumberAnimation {
            id: settleYaw
            target: car; property: "yaw"
            duration: settling.duration; easing.type: Easing.InOutCubic
        }
        NumberAnimation {
            id: settlePitch
            target: car; property: "pitch"
            duration: settling.duration; easing.type: Easing.InOutCubic
        }
        NumberAnimation {
            target: car; property: "zoom"; to: 1
            duration: settling.duration; easing.type: Easing.InOutCubic
        }
    }

    // The camera's swing out to the road and back, apart from the turn: a finger that takes
    // the car on the way back stops the turn, and the road still goes all the way out.
    NumberAnimation {
        id: driveSwing
        target: car
        property: "drive"
        easing.type: Easing.InOutCubic
    }

    Timer {
        id: idleReturn
        interval: Theme.carIdleReturnMs
        onTriggered: if (!card.atRest()) card.goHome()
    }

    ReleaseVelocity { id: velocity }

    // The car's input, above the bottom stats: their height is the paged card's swipe
    // strip, which a drag of the car would take over.
    Item {
        anchors.fill: parent
        anchors.bottomMargin: card.footerHeight

        DragHandler {
            id: drag
            target: null
            enabled: card.handled

            property real startYaw
            property real startPitch
            // Which of the two this drag moves, from the way it started (`card.axisLockDeg`); and
            // the way it is heading of late (`card.axisFreePx`), from its last point.
            property bool turns
            property bool tilts
            property vector2d heading
            property point last

            onActiveChanged: {
                if (active) {
                    spin.stop()
                    settling.stop()
                    idleReturn.stop()
                    startYaw = car.yaw
                    startPitch = car.pitch
                    // Press to take-hold: the drag threshold's way, the finger's first direction.
                    const way = Math.atan2(Math.abs(centroid.sceneGrabPosition.y - centroid.scenePressPosition.y),
                                           Math.abs(centroid.sceneGrabPosition.x - centroid.scenePressPosition.x))
                                * 180 / Math.PI
                    turns = way < 90 - card.axisLockDeg
                    tilts = way > card.axisLockDeg
                    heading = Qt.vector2d(0, 0)
                    last = centroid.scenePosition
                    velocity.start(centroid.position.x)
                    return
                }
                // Cut short by the car setting off: it is on its way behind the car (goHome()).
                if (card.driving)
                    return
                const v = turns ? velocity.release(centroid.position.x) : 0
                if (Math.abs(v) < 50) {
                    idleReturn.restart()
                    return
                }
                spin.from = car.yaw
                spin.to = car.yaw + v * card.degPerPx * Theme.carSpinDuration / 3000
                spin.restart()
            }
            // Counted from where the drag took hold, not from the press as activeTranslation is:
            // that includes the drag threshold, and the car would jump by it as each drag begins.
            onActiveTranslationChanged: {
                if (!active)
                    return
                const at = centroid.scenePosition
                const step = Qt.vector2d(at.x - last.x, at.y - last.y)
                heading = heading.times(Math.exp(-step.length() / card.axisFreePx)).plus(step)
                last = at
                if (!(turns && tilts) && heading.length() >= card.axisFreePx / 2) {
                    const way = Math.atan2(Math.abs(heading.y), Math.abs(heading.x)) * 180 / Math.PI
                    // Taken up from where the car is, so it does not jump by the way just moved.
                    if (!turns && way < card.axisLockDeg) {
                        turns = true
                        startYaw = car.yaw - (at.x - centroid.sceneGrabPosition.x) * card.degPerPx
                    }
                    if (!tilts && way > 90 - card.axisLockDeg) {
                        tilts = true
                        startPitch = car.pitch - (at.y - centroid.sceneGrabPosition.y) * card.degPerPx
                    }
                }
                if (turns)
                    car.yaw = startYaw + (centroid.scenePosition.x - centroid.sceneGrabPosition.x) * card.degPerPx
                if (tilts)
                    car.pitch = Math.max(car.minPitch, Math.min(car.maxPitch,
                                         startPitch + (centroid.scenePosition.y - centroid.sceneGrabPosition.y)
                                                      * card.degPerPx))
                velocity.move(centroid.position.x)
            }
        }

        // Two fingers take over from the drag's one (a handler of another kind may), and the
        // camera moves in or out with their spread.
        PinchHandler {
            id: pinch
            target: null
            enabled: card.handled

            property real startZoom: 1

            onActiveChanged: {
                if (active) {
                    // A drag cut short by the second finger may have just set the car spinning.
                    spin.stop()
                    settling.stop()
                    idleReturn.stop()
                    startZoom = car.zoom
                } else if (!card.driving) {
                    idleReturn.restart()
                }
            }
            onActiveScaleChanged: if (active) card.zoomTo(startZoom * activeScale)
        }

        // A notch of the wheel 20 % nearer or farther, for the dev box's mouse.
        WheelHandler {
            id: wheel
            target: null
            enabled: card.handled
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                spin.stop()
                settling.stop()
                card.zoomTo(car.zoom * Math.pow(1.2, event.angleDelta.y / 120))
                idleReturn.restart()
            }
        }

        // A tap on Nasu calls her, at once, not after the wait that would tell a double one, and a second
        // one there does not turn the car home, though the first may have made her duck.
        TapHandler {
            enabled: card.handled

            // Whether the finger came down on something over the car, which hears of it first. Looked up
            // then: a label shrinks under the finger, and may have let go of it by the end of the tap.
            property bool onControl
            property bool afterNasu

            function onNasu(point) {
                const at = car.mapFromItem(parent, point.position)
                return !onControl && car.visitorAt(at.x, at.y)
            }
            onPressedChanged: {
                if (pressed)
                    onControl = faultTap.pressed || callouts.controls.some(control => control.pressed)
            }
            onSingleTapped: (point) => {
                afterNasu = onNasu(point)
                if (afterNasu)
                    car.callVisitor()
            }
            onDoubleTapped: (point) => {
                if (!afterNasu && !onNasu(point))
                    card.goHome()
            }
        }
    }

    // Over the car's input, and exactly over its view, down to the swipe strip.
    CarCallouts {
        id: callouts
        x: car.x
        y: car.y
        width: car.width
        height: card.height - card.footerHeight - y
        carView: car
        shown: car.ready && card.parked && !card.turning
        keepClear: [speedStat, battery, lockStat]
        locked: Tesla.locked
        frunkOpen: Tesla.doorTrunkFront
        trunkOpen: Tesla.doorTrunkRear
        chargePortOpen: Tesla.chargePortDoorOpen || card.pluggedIn
        chargeCable: card.pluggedIn
        cableReleased: Tesla.chargePortLatch === "ChargePortLatchDisengaged"
        chargerBox: car.home === 1 && !card.turning && car.width > 0 ? car.chargerRect() : Qt.rect(0, 0, 0, 0)
        onAsked: (part, on) => {
            // It has no motor: the car can open it, and a hand has to close it.
            if (part === "frunk" && !on) {
                drop(part)
                Notifications.post("car_command", qsTr("Etutavaratila suljetaan käsin"))
                return
            }
            Tesla.commandCar(part, on)
        }
    }

    // The home charger's fault, wherever the car is.
    TintedIcon {
        id: faultTriangle
        visible: opacity > 0
        opacity: Charging.fault > 0 ? 1 : 0
        Behavior on opacity {
            enabled: card.isCurrent
            NumberAnimation { duration: Theme.carCalloutFadeDuration }
        }
        x: battery.x - 10 - width
        y: battery.y + bar.height / 2 - height / 2
        source: "qrc:/resources/icons/warning.svg"
        tint: Theme.carBatteryEmpty
        iconSize: 26
        scale: faultTap.pressed ? 0.9 : 1
        Behavior on scale { NumberAnimation { duration: Theme.pressDuration } }

        // A finger's 48 px. A drag that starts here is still the car's.
        Item {
            anchors.centerIn: parent
            width: 48
            height: 48

            TapHandler {
                id: faultTap
                enabled: Charging.fault > 0
                onTapped: card.chargerFaultRequested()
            }
        }
    }

    Connections {
        target: Tesla
        function onCarCommandFailed(part) {
            callouts.drop(part)
            Notifications.post("car_command", qsTr("Auto ei vahvistanut komentoa"))
        }
    }
}
