import QtQuick
import frontend_v2
import "../../app/Format.js" as Format

// The car in 3D on the dashboard, turned under the finger as in the car's own screen:
// a sideways drag turns it, an upward or downward one looks at it from higher or lower,
// and a flick spins it on. A double tap, or `Theme.carIdleReturnMs` untouched, turns it
// back to the front three-quarter view. In D or R the camera swings behind it over
// `Theme.carDriveDuration` and the roads round it pass under it, as in the car's driving
// view; turned by hand then, it comes back to behind the car the same ways. The model is not in git (CLAUDE.md beside this
// file); without one the card says where it goes.
//
// Round the car, as in the car: the speed top left, the lock top right, the battery
// across the top with the range and charge under it (and, while charging, the power and
// the time left between the two), this month's driving bottom left
// and the odometer bottom right. They lie under the car, which covers them where they
// meet: the 3D view's background is clear.
Card {
    id: card

    property bool isCurrent: false

    // Degrees the car turns per pixel dragged.
    readonly property real degPerPx: 0.45

    readonly property bool driving: Tesla.gear === "ShiftStateD" || Tesla.gear === "ShiftStateR"

    // Where the car rests when no one turns it: the front three-quarter view, or from behind
    // while driving. Functions, not bindings: onDrivingChanged runs before a binding on
    // `driving` has caught up, and a stale rest pose left the car facing forward on the road.
    function restYaw() { return driving ? car.driveYaw : 0 }
    function restPitch() { return driving ? car.drivePitch : car.homePitch }
    function atRest() { return car.pitch === restPitch() && (car.yaw - restYaw()) % 360 === 0 }

    // To `yaw`, `pitch` and `drive` the short way round, over `duration`. Off screen it
    // jumps, since a running animation redraws the whole window every frame.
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
    function goHome() {
        const shifting = (car.drive > 0) !== driving || driveSwing.running
        settle(restYaw(), restPitch(), driving ? 1 : 0, shifting ? Theme.carDriveDuration : Theme.carHomeDuration)
    }

    onDrivingChanged: goHome()
    Component.onCompleted: if (driving) goHome()
    onIsCurrentChanged: if (!isCurrent && (spin.running || settling.running || driveSwing.running)) goHome()

    readonly property real inset: 18

    Stat {
        x: card.inset
        y: card.inset - 8
        value: Format.num(Tesla.vehicleSpeed, "", 0)
        caption: qsTr("KM/H")
        valueSize: 52
    }

    // The backend's test too (charging_loader._is_charging): only the state delivering
    // energy says "charging"; Complete, Stopped and Starting do not.
    readonly property bool charging: Tesla.detailedChargeState.toLowerCase().includes("charging")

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

            Stat { value: Format.num(Tesla.ratedRange, "", 0); unit: "km"; valueSize: 20 }
            Stat { value: Format.num(Tesla.batteryLevel, "", 0); unit: "%"; valueSize: 20 }
        }
    }

    Column {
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
        x: card.inset
        anchors.bottom: parent.bottom
        anchors.bottomMargin: card.inset - 4
        value: Format.grouped(Tesla.drivenThisMonth, "")
        unit: "km"
        caption: qsTr("TÄSSÄ KUUSSA")
        valueSize: 24
    }

    Stat {
        anchors.right: parent.right
        anchors.rightMargin: card.inset
        anchors.bottom: parent.bottom
        anchors.bottomMargin: card.inset - 4
        value: Format.grouped(Tesla.odometer, "")
        unit: "km"
        caption: qsTr("MATKAMITTARI")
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
        roadSpeed: (Tesla.gear === "ShiftStateR" ? -1 : 1) * Tesla.vehicleSpeed / 3.6
        roadLive: card.isCurrent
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
    }

    // The camera's swing out to the road and back, apart from the turn: a finger that takes
    // the car mid-swing stops the turn, and the road still comes all the way in.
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

    DragHandler {
        id: drag
        target: null
        enabled: car.ready

        property real startYaw
        property real startPitch

        onActiveChanged: {
            if (active) {
                spin.stop()
                settling.stop()
                idleReturn.stop()
                startYaw = car.yaw
                startPitch = car.pitch
                velocity.start(centroid.position.x)
                return
            }
            const v = velocity.release(centroid.position.x)
            if (Math.abs(v) < 50) {
                idleReturn.restart()
                return
            }
            spin.from = car.yaw
            spin.to = car.yaw + v * card.degPerPx * Theme.carSpinDuration / 3000
            spin.restart()
        }
        onActiveTranslationChanged: {
            if (!active)
                return
            car.yaw = startYaw + activeTranslation.x * card.degPerPx
            car.pitch = Math.max(car.minPitch, Math.min(car.maxPitch,
                                 startPitch + activeTranslation.y * card.degPerPx))
            velocity.move(centroid.position.x)
        }
    }

    TapHandler {
        enabled: car.ready
        onDoubleTapped: card.goHome()
    }
}
