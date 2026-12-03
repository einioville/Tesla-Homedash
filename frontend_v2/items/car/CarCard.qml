import QtQuick
import frontend_v2
import "../../app/Format.js" as Format

// The car in 3D on the dashboard, turned under the finger as in the car's own screen:
// a sideways drag turns it, an upward or downward one looks at it from higher or lower,
// and a flick spins it on. A double tap, or `Theme.carIdleReturnMs` untouched, turns it
// back to the front three-quarter view. In D or R the camera swings behind it over
// `Theme.carDriveDuration` and the roads round it pass under it, as in the car's driving
// view; the car is not turned by hand then. The model is not in git (CLAUDE.md beside this
// file); without one the card says where it goes.
//
// Round the car, as in the car: the speed top left, the lock top right, the battery
// across the top with the range and charge under it, this month's driving bottom left
// and the odometer bottom right. They lie under the car, which covers them where they
// meet: the 3D view's background is clear.
Card {
    id: card

    property bool isCurrent: false

    // Degrees the car turns per pixel dragged.
    readonly property real degPerPx: 0.45

    readonly property bool atHome: car.pitch === car.homePitch && car.yaw % 360 === 0

    readonly property bool driving: Tesla.gear === "ShiftStateD" || Tesla.gear === "ShiftStateR"

    // To `yaw`, `pitch` and `drive` the short way round, over `duration`. Off screen it
    // jumps, since a running animation redraws the whole window every frame.
    function settle(yaw, pitch, drive, duration) {
        spin.stop()
        idleReturn.stop()
        car.yaw = yaw + ((((car.yaw - yaw) % 360) + 540) % 360 - 180)
        if (!isCurrent) {
            settling.stop()
            car.yaw = yaw
            car.pitch = pitch
            car.drive = drive
            return
        }
        settleYaw.to = yaw
        settlePitch.to = pitch
        settleDrive.to = drive
        settling.duration = duration
        settling.restart()
    }

    // Back to the front three-quarter view, or on the road behind the car while driving.
    function goHome() {
        if (driving)
            settle(car.driveYaw, car.drivePitch, 1, Theme.carDriveDuration)
        else
            settle(0, car.homePitch, 0, car.drive > 0 ? Theme.carDriveDuration : Theme.carHomeDuration)
    }

    onDrivingChanged: goHome()
    Component.onCompleted: if (driving) goHome()
    onIsCurrentChanged: if (!isCurrent && (spin.running || settling.running)) goHome()

    readonly property real inset: 18

    Stat {
        x: card.inset
        y: card.inset - 8
        value: Format.num(Tesla.vehicleSpeed, "", 0)
        caption: qsTr("KM/H")
        valueSize: 52
    }

    Column {
        anchors.horizontalCenter: parent.horizontalCenter
        y: card.inset + 4
        spacing: 9

        BatteryBar {
            level: Tesla.batteryLevel
            limit: Tesla.chargeLimitSoc
            // The backend's test too (charging_loader._is_charging): only the state
            // delivering energy says "charging"; Complete, Stopped and Starting do not.
            charging: Tesla.detailedChargeState.toLowerCase().includes("charging")
            active: card.isCurrent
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
        NumberAnimation {
            id: settleDrive
            target: car; property: "drive"
            duration: settling.duration; easing.type: Easing.InOutCubic
        }
    }

    Timer {
        id: idleReturn
        interval: Theme.carIdleReturnMs
        onTriggered: if (!card.atHome && !card.driving) card.goHome()
    }

    ReleaseVelocity { id: velocity }

    DragHandler {
        id: drag
        target: null
        enabled: car.ready && !card.driving

        property real startYaw
        property real startPitch

        onActiveChanged: {
            if (card.driving)
                return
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
        enabled: car.ready && !card.driving
        onDoubleTapped: card.goHome()
    }
}
