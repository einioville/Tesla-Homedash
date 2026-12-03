import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import frontend_v2

// The car card's battery bar, after the Tesla app's: light grey, amber when low, red when
// nearly empty and green while charging, with the charge limit as a tick (none at 100 %,
// where it would only mark the end). While charging, the way still to go to the limit is a
// faint band with chevrons running along it toward the limit.
//
// The chevrons step on a Timer, Theme.carChargeStepMs apart, not an Animation: a car
// charges for hours, and an Animation would redraw the whole dashboard every frame for
// all of them (frontend_v2/CLAUDE.md, *Motion that keeps running*).
Item {
    id: bar

    // Percent.
    property real level: 0
    property real limit: 0
    property bool charging: false
    // Off while nobody sees the dashboard: the chevrons stop.
    property bool active: true

    readonly property real fillWidth: width * Math.max(0, Math.min(100, level)) / 100
    readonly property real limitX: width * Math.max(level, Math.min(100, limit)) / 100
    readonly property real chevronPitch: 10
    property real phase: 0

    implicitWidth: 200
    implicitHeight: 8

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Theme.cardDivider
    }

    // Masked to the bar's rounded end, after RoundedImage: `clip` cuts square, and the
    // chevrons ran on past the end's curve.
    Item {
        visible: bar.charging && bar.limitX > bar.fillWidth
        x: bar.fillWidth - height / 2
        width: bar.limitX - bar.fillWidth + height / 2
        height: parent.height

        Item {
            id: band
            anchors.fill: parent
            visible: false
            layer.enabled: true

            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(Theme.carBatteryCharging.r, Theme.carBatteryCharging.g,
                               Theme.carBatteryCharging.b, 0.19)
            }

            // Built once, a pitch wider than the band can be, and slid one pitch round.
            Shape {
                x: bar.phase - bar.chevronPitch
                width: bar.width + bar.chevronPitch
                height: parent.height

                ShapePath {
                    strokeColor: Qt.rgba(Theme.carBatteryCharging.r, Theme.carBatteryCharging.g,
                                         Theme.carBatteryCharging.b, 0.65)
                    strokeWidth: 1.5
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin

                    PathMultiline {
                        paths: {
                            const h = bar.height
                            const lines = []
                            for (let x = 0; x < bar.width + bar.chevronPitch; x += bar.chevronPitch)
                                lines.push([Qt.point(x + 1.5, h * 0.19), Qt.point(x + 4.5, h / 2),
                                            Qt.point(x + 1.5, h * 0.81)])
                            return lines
                        }
                    }
                }
            }
        }

        Rectangle {
            id: bandShape
            anchors.fill: parent
            radius: height / 2
            visible: false
            layer.enabled: true
        }

        MultiEffect {
            anchors.fill: parent
            source: band
            maskEnabled: true
            maskSource: bandShape
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }
    }

    Rectangle {
        width: bar.fillWidth
        height: parent.height
        radius: height / 2
        color: bar.charging ? Theme.carBatteryCharging
             : bar.level < Theme.carBatteryEmptyPercent ? Theme.carBatteryEmpty
             : bar.level < Theme.carBatteryLowPercent ? Theme.carCaution
             : Theme.carBatteryFill

        Behavior on color {
            enabled: bar.active
            ColorAnimation { duration: Theme.carBatteryColorDuration }
        }
    }

    // 0 until the car has reported a limit.
    Rectangle {
        visible: bar.limit > 0 && bar.limit < 100
        x: bar.width * bar.limit / 100 - width / 2
        y: -3
        width: 2
        height: parent.height + 6
        radius: 1
        color: "#a0ffffff"
    }

    Timer {
        interval: Theme.carChargeStepMs
        repeat: true
        running: bar.charging && bar.active
        onTriggered: bar.phase = (bar.phase + 0.5) % bar.chevronPitch
    }
}
