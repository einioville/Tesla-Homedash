import QtQuick
import frontend_v2

// The car in 3D on the dashboard, turned under the finger as in the car's own screen:
// a sideways drag turns it, an upward or downward one looks at it from higher or lower,
// and a flick spins it on. A double tap, or `Theme.carIdleReturnMs` untouched, turns it
// back to the front three-quarter view. The model is not in git (CLAUDE.md beside this
// file); without one the card says where it goes.
Card {
    id: card

    property bool isCurrent: false

    // Degrees the car turns per pixel dragged.
    readonly property real degPerPx: 0.45

    readonly property bool atHome: car.pitch === car.homePitch && car.yaw % 360 === 0

    // Back to the front three-quarter view the short way round. Off screen it jumps,
    // since a running animation redraws the whole window every frame.
    function goHome() {
        spin.stop()
        car.yaw = ((car.yaw % 360) + 540) % 360 - 180
        if (!isCurrent) {
            settle.stop()
            car.yaw = 0
            car.pitch = car.homePitch
            return
        }
        settle.restart()
    }

    onIsCurrentChanged: if (!isCurrent && (spin.running || settle.running)) goHome()

    CarView {
        id: car
        anchors.fill: parent
        anchors.margins: 1
        source: CarModel.source
        opacity: ready ? 1 : 0

        Behavior on opacity {
            NumberAnimation { duration: Theme.carRevealDuration; easing.type: Easing.OutCubic }
        }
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
        id: settle
        NumberAnimation {
            target: car; property: "yaw"; to: 0
            duration: Theme.carHomeDuration; easing.type: Easing.InOutCubic
        }
        NumberAnimation {
            target: car; property: "pitch"; to: car.homePitch
            duration: Theme.carHomeDuration; easing.type: Easing.InOutCubic
        }
    }

    Timer {
        id: idleReturn
        interval: Theme.carIdleReturnMs
        onTriggered: if (!card.atHome) card.goHome()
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
                settle.stop()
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
