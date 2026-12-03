// PROTOTYPE — throwaway, not part of the app or its build. The car card's charging stats:
// while the car charges, the charging power under the battery bar on the left and the time
// left on the right, a divider, then the range and charge shown at all times. Four takes on
// it in a copy of the card with the real car (PrototypeCar.qml). Run from the repo root,
// after the frontend has been built once (the floor reflection's shader comes from the build):
//     ~/Qt/6.12.0/gcc_64/bin/qml frontend_v2/items/car/prototype/ChargingStatsPrototype.qml
// ← / → (or the arrows on the pill) switch takes; the sliders and the switch stand in for the
// car. Drag the car to turn it, double-click to put it back.
import QtQuick
import QtQuick.Controls
import QtQuick.Shapes
import QtQuick.Window
import QtCore

Window {
    id: win
    width: 665
    height: 790
    visible: true
    color: "#101114"
    title: "PROTOTYPE — car card charging stats"

    property int variant: 0
    readonly property var names: [
        "A   Pelkistetty",
        "B   Kuvatekstit",
        "C   Kuvakkeet",
        "D   Valmistumisaika"
    ]
    readonly property int count: names.length

    FontLoader { id: gotham; source: "../../../resources/fonts/gothamrnd_medium.otf" }
    readonly property string font: gotham.name

    // The app's Theme values.
    readonly property color cardTitle: "#8f9aa6"
    readonly property color cardDivider: "#24ffffff"
    readonly property color unitGrey: "#b8c2cc"
    readonly property color green: "#3ccf6e"

    readonly property bool charging: chargingSwitch.checked
    readonly property real level: levelSlider.value
    readonly property real limit: limitSlider.value
    readonly property real powerKw: powerSlider.value
    readonly property int minutesLeft: Math.round(timeSlider.value)

    // "2 h 15 min" as value/unit pairs, so the numbers and units can be set like Stat's.
    function durationParts(minutes) {
        if (minutes <= 0)
            return [["—", ""]]
        const h = Math.floor(minutes / 60)
        const m = minutes % 60
        return h > 0 ? [[String(h), "h"], [String(m), "min"]] : [[String(m), "min"]]
    }
    function finishClock(minutes) {
        return Qt.formatTime(new Date(Date.now() + minutes * 60000), "hh:mm")
    }

    Shortcut { sequence: "Left"; onActivated: win.variant = (win.variant + win.count - 1) % win.count }
    Shortcut { sequence: "Right"; onActivated: win.variant = (win.variant + 1) % win.count }

    // ---------------------------------------------------------------- pieces

    // The app's BatteryBar, with Theme's colours written out.
    component Bar: Item {
        id: bar
        property real level
        property real limit
        property bool charging
        property real phase: 0
        readonly property real fillWidth: width * Math.max(0, Math.min(100, level)) / 100
        readonly property real limitX: width * Math.max(level, Math.min(100, limit)) / 100
        readonly property real chevronPitch: 10
        width: 200
        height: 8

        Rectangle { anchors.fill: parent; radius: height / 2; color: win.cardDivider }
        Rectangle {
            visible: bar.charging && bar.limitX > bar.fillWidth
            x: bar.fillWidth - height / 2
            width: bar.limitX - bar.fillWidth + height / 2
            height: parent.height
            radius: height / 2
            color: Qt.rgba(win.green.r, win.green.g, win.green.b, 0.19)
            clip: true
            Shape {
                x: bar.phase - bar.chevronPitch
                width: bar.width + bar.chevronPitch
                height: parent.height
                ShapePath {
                    strokeColor: Qt.rgba(win.green.r, win.green.g, win.green.b, 0.65)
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
            width: bar.fillWidth
            height: parent.height
            radius: height / 2
            color: bar.charging ? win.green : bar.level < 10 ? "#ff453a" : bar.level < 20 ? "#f0a030" : "#e3e7ec"
            Behavior on color { ColorAnimation { duration: 300 } }
        }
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
            interval: 50
            repeat: true
            running: bar.charging
            onTriggered: bar.phase = (bar.phase + 0.5) % bar.chevronPitch
        }
    }

    component Caption: Text {
        color: win.cardTitle
        font.family: win.font
        font.pixelSize: 11
        font.letterSpacing: 1.2
    }

    // Value/unit pairs on one baseline, numbers white and units grey, as Stat sets them.
    component ValueRow: Row {
        id: vr
        property var parts: []
        property int valueSize: 18
        spacing: 4
        Repeater {
            model: vr.parts
            Row {
                required property var modelData
                spacing: 4
                Text {
                    id: num
                    text: modelData[0]
                    color: "white"
                    font.family: win.font
                    font.pixelSize: vr.valueSize
                }
                Text {
                    anchors.baseline: num.baseline
                    visible: modelData[1].length > 0
                    text: modelData[1]
                    color: win.unitGrey
                    font.family: win.font
                    font.pixelSize: 13
                }
            }
        }
    }

    // Dazzle-style line icons (24 grid, 2 px round strokes), drawn here since the app's set has
    // neither; the real ones would come from Dazzle Line if this take wins.
    component LineIcon: Item {
        id: icon
        property string path
        property color tint: win.green
        property real size: 16
        width: size
        height: size
        Shape {
            width: 24
            height: 24
            scale: icon.size / 24
            transformOrigin: Item.TopLeft
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: icon.tint
                strokeWidth: 2
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: icon.path }
            }
        }
    }
    readonly property string boltPath: "M13 3 L5 13.5 H11.5 L10.5 21 L19 10.5 H12.5 Z"
    readonly property string clockPath: "M12 7 V12 L15 14 M21 12 A9 9 0 1 1 3 12 A9 9 0 1 1 21 12 Z"

    // The stats under the bar. The charging part opens and closes with the charge, so with the
    // car not charging the column is the app's today: the bar, 9 px, the range and charge.
    component ChargeStats: Column {
        id: stats
        property bool captions: false
        property bool icons: false
        property string leftCaption: "LATAUSTEHO"
        property string rightCaption: "JÄLJELLÄ"
        property int chargeSize: 18
        readonly property real barWidth: 200

        Bar { level: win.level; limit: win.limit; charging: win.charging }
        Item { width: 1; height: 9 }

        Item {
            id: section
            width: stats.barWidth
            height: win.charging ? content.implicitHeight : 0
            opacity: win.charging ? 1 : 0
            clip: true
            Behavior on height { NumberAnimation { duration: 350; easing.type: Easing.InOutCubic } }
            Behavior on opacity { NumberAnimation { duration: 350 } }

            Column {
                id: content
                width: parent.width

                Item {
                    width: parent.width
                    height: Math.max(left.implicitHeight, right.implicitHeight)

                    Column {
                        id: left
                        spacing: 2
                        Row {
                            spacing: 6
                            LineIcon {
                                visible: stats.icons
                                anchors.verticalCenter: parent.verticalCenter
                                path: win.boltPath
                            }
                            ValueRow {
                                valueSize: stats.chargeSize
                                parts: [[win.powerKw > 0 ? win.powerKw.toFixed(1) : "—", win.powerKw > 0 ? "kW" : ""]]
                            }
                        }
                        Caption { visible: stats.captions; text: stats.leftCaption }
                    }

                    Column {
                        id: right
                        anchors.right: parent.right
                        spacing: 2
                        Row {
                            anchors.right: parent.right
                            spacing: 6
                            LineIcon {
                                visible: stats.icons
                                anchors.verticalCenter: parent.verticalCenter
                                path: win.clockPath
                            }
                            ValueRow {
                                valueSize: stats.chargeSize
                                parts: win.durationParts(win.minutesLeft)
                            }
                        }
                        Caption {
                            anchors.right: parent.right
                            visible: stats.captions
                            text: stats.rightCaption
                        }
                    }
                }

                Item { width: 1; height: 9 }
                Rectangle { width: parent.width; height: 1; color: win.cardDivider }
                Item { width: 1; height: 9 }
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 18
            ValueRow { valueSize: 20; parts: [[String(Math.round(win.level * 4.9)), "km"]] }
            ValueRow { valueSize: 20; parts: [[String(Math.round(win.level)), "%"]] }
        }
    }

    // ---------------------------------------------------------------- the card

    Rectangle {
        id: card
        x: 20; y: 20
        width: 625; height: 464
        radius: 14
        color: "#12ffffff"
        border.color: "#24ffffff"

        readonly property real inset: 18

        Column {
            x: card.inset; y: card.inset - 8
            spacing: 2
            Text { text: "0"; color: "white"; font.family: win.font; font.pixelSize: 52 }
            Caption { text: "KM/H" }
        }
        Column {
            anchors.right: parent.right; anchors.rightMargin: card.inset; y: card.inset; spacing: 4
            Image {
                anchors.right: parent.right
                source: "../../../resources/icons/lock.svg"
                sourceSize: Qt.size(30, 30)
            }
            Caption { anchors.right: parent.right; text: "LUKITTU" }
        }

        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            y: card.inset + 4
            width: 200
            ChargeStats { visible: win.variant === 0; chargeSize: 16 }
            ChargeStats { visible: win.variant === 1; captions: true }
            ChargeStats { visible: win.variant === 2; icons: true }
            ChargeStats {
                visible: win.variant === 3
                captions: true
                leftCaption: "TEHO"
                rightCaption: win.minutesLeft > 0 ? "VALMIS KLO " + win.finishClock(win.minutesLeft) : "JÄLJELLÄ"
            }
        }

        Column {
            x: card.inset; anchors.bottom: parent.bottom; anchors.bottomMargin: card.inset - 4
            spacing: 2
            ValueRow { valueSize: 24; parts: [["1 284", "km"]] }
            Caption { text: "TÄSSÄ KUUSSA" }
        }
        Column {
            anchors.right: parent.right; anchors.rightMargin: card.inset
            anchors.bottom: parent.bottom; anchors.bottomMargin: card.inset - 4
            spacing: 2
            ValueRow { anchors.right: parent.right; valueSize: 24; parts: [["55 073", "km"]] }
            Caption { anchors.right: parent.right; text: "MATKAMITTARI" }
        }

        PrototypeCar {
            id: car
            anchors.fill: parent
            anchors.margins: 1
            source: StandardPaths.writableLocation(StandardPaths.GenericConfigLocation) + "/Tesla-Homedash/car/Car.qml"
        }

        DragHandler {
            target: null
            property real startYaw
            property real startPitch
            onActiveChanged: if (active) { startYaw = car.yaw; startPitch = car.pitch }
            onActiveTranslationChanged: {
                car.yaw = startYaw + activeTranslation.x * 0.45
                car.pitch = Math.max(car.minPitch, Math.min(car.maxPitch, startPitch + activeTranslation.y * 0.45))
            }
        }
        TapHandler {
            onDoubleTapped: { car.yaw = 0; car.pitch = car.homePitch }
        }
    }

    // ---------------------------------------------------------------- controls

    component Label: Text {
        width: 150
        color: "white"
        font.pixelSize: 13
        anchors.verticalCenter: parent.verticalCenter
    }

    Column {
        x: 20; y: card.y + card.height + 16
        width: card.width
        spacing: 4

        Row {
            spacing: 12
            Label { text: "Lataa" }
            Switch { id: chargingSwitch; objectName: "chargingSwitch"; checked: true; focusPolicy: Qt.NoFocus }
        }
        Row {
            spacing: 12
            Label { text: "Latausteho " + (powerSlider.value > 0 ? powerSlider.value.toFixed(1) + " kW" : "— (0)") }
            Slider { id: powerSlider; width: 340; from: 0; to: 11; stepSize: 0.1; value: 7.4; focusPolicy: Qt.NoFocus }
        }
        Row {
            spacing: 12
            Label { text: "Jäljellä " + (timeSlider.value > 0 ? Math.round(timeSlider.value) + " min" : "— (0)") }
            Slider { id: timeSlider; width: 340; from: 0; to: 720; stepSize: 5; value: 135; focusPolicy: Qt.NoFocus }
        }
        Row {
            spacing: 12
            Label { text: "Akun taso " + Math.round(levelSlider.value) + " %" }
            Slider { id: levelSlider; width: 340; from: 0; to: 100; value: 64; focusPolicy: Qt.NoFocus }
        }
        Row {
            spacing: 12
            Label { text: "Latausraja " + Math.round(limitSlider.value) + " %" }
            Slider { id: limitSlider; width: 340; from: 50; to: 100; value: 80; stepSize: 5; focusPolicy: Qt.NoFocus }
        }
    }

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom; anchors.bottomMargin: 14
        width: pill.implicitWidth + 24; height: 40; radius: 20
        color: "#f2f2f2"
        Row {
            id: pill
            anchors.centerIn: parent
            spacing: 14
            Text { text: "◀"; font.pixelSize: 18; MouseArea { anchors.fill: parent; anchors.margins: -10; onClicked: win.variant = (win.variant + win.count - 1) % win.count } }
            Text { text: win.names[win.variant]; font.pixelSize: 15; font.bold: true }
            Text { text: "▶"; font.pixelSize: 18; MouseArea { anchors.fill: parent; anchors.margins: -10; onClicked: win.variant = (win.variant + 1) % win.count } }
        }
    }
}
