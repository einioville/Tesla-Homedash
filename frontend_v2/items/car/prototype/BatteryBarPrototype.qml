// PROTOTYPE — throwaway, not part of the app or its build. Battery bars for the car card:
// variant D (picked from five) and three takes on it in the home screen's look, shown in a
// copy of the card with the real car. Run from the repo root:
//     ~/Qt/6.12.0/gcc_64/bin/qml frontend_v2/items/car/prototype/BatteryBarPrototype.qml
// ← / → (or the arrows on the pill) switch variants; the sliders and the switch stand in
// for the car. "kuvia/s" counts the window's frames: the whole dashboard redraws at that
// rate while a car charges, for hours.
import QtQuick
import QtQuick.Controls
import QtQuick.Window
import QtQuick.Effects
import QtCore
import ".."

Window {
    id: win
    width: 665
    height: 700
    visible: true
    color: "#121212"
    title: "PROTOTYPE — car card battery bar"

    property int variant: 0
    readonly property var names: [
        "D   Alkuperäinen",
        "D1  Kotinäkymän värit (soittimen palkki)",
        "D2  D1 + hehku (kuten ilmastointi)",
        "D3  Kansikuvan väri"
    ]
    readonly property int count: names.length
    // A stand-in for the playing cover's colour (Media.dominantColor) for D3.
    property color cover: "#2e86de"

    property int frames: 0
    property int fps: 0
    onFrameSwapped: frames++
    Timer { interval: 1000; running: true; repeat: true; onTriggered: { win.fps = win.frames; win.frames = 0 } }

    FontLoader { id: gotham; source: "../../../resources/fonts/gothamrnd_medium.otf" }
    readonly property string font: gotham.name

    Shortcut { sequence: "Left"; onActivated: win.variant = (win.variant + win.count - 1) % win.count }
    Shortcut { sequence: "Right"; onActivated: win.variant = (win.variant + 1) % win.count }

    // ---------------------------------------------------------------- D and its takes
    // D: the fill grey, amber then red when low, green while charging; the way to the
    // charge limit a faint band with chevrons running toward it (20 Hz timer). The
    // limit's tick is left out at 100 %. The takes only restyle it.
    component BarD: Item {
        id: d
        property real level
        property bool charging
        property real limit
        property real phase: 0
        // The look.
        property real barHeight: 8
        property color groove: "#24ffffff"
        property color idle: "#e3e7ec"
        property color low: "#f0a030"
        property color empty: "#ff453a"
        property color charge: "#3ccf6e"
        property bool glow: false
        property real glowIdle: 0.35

        readonly property color fillColor: charging ? charge : level < 10 ? empty : level < 20 ? low : idle
        readonly property real fillW: width * level / 100
        readonly property real limitX: width * Math.max(level, limit) / 100
        width: 200; height: 8

        Item {
            id: art
            width: d.width; height: d.barHeight
            anchors.verticalCenter: parent.verticalCenter
            visible: !d.glow

            Rectangle { anchors.fill: parent; radius: height / 2; color: d.groove }
            Rectangle {
                visible: d.charging && d.limitX > d.fillW
                x: d.fillW - height / 2; width: d.limitX - d.fillW + height / 2
                height: parent.height; radius: height / 2
                color: Qt.rgba(d.charge.r, d.charge.g, d.charge.b, 0.2)
                clip: true
                Row {
                    x: d.phase - 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Repeater {
                        model: 30
                        Canvas {
                            width: 6; height: 8
                            property color tone: d.charge
                            onPaint: {
                                const g = getContext("2d")
                                g.strokeStyle = Qt.rgba(tone.r, tone.g, tone.b, 0.7); g.lineWidth = 1.5; g.lineCap = "round"
                                g.beginPath(); g.moveTo(1.5, 1.5); g.lineTo(4.5, 4); g.lineTo(1.5, 6.5); g.stroke()
                            }
                        }
                    }
                }
            }
            Rectangle {
                width: d.fillW; height: parent.height; radius: height / 2
                color: d.fillColor
                Behavior on color { ColorAnimation { duration: 450 } }
            }
            Rectangle {
                visible: d.limit < 100
                x: d.width * d.limit / 100 - 1
                y: -3; width: 2; height: parent.height + 6; radius: 1
                color: "#a0ffffff"
            }
        }

        MultiEffect {
            visible: d.glow
            source: art
            anchors.fill: art
            autoPaddingEnabled: true
            shadowEnabled: true
            shadowBlur: 1.0
            blurMax: 18
            shadowHorizontalOffset: 0
            shadowVerticalOffset: 0
            shadowColor: d.fillColor
            shadowOpacity: d.charging || d.level < 20 ? 0.9 : d.glowIdle
        }

        Timer {
            interval: 50; repeat: true
            running: d.charging && d.visible
            onTriggered: d.phase = (d.phase + 0.5) % 10
        }
    }

    // ---------------------------------------------------------------- the card
    Rectangle { anchors.fill: parent; color: "#121212" }

    Rectangle {
        id: card
        x: 20; y: 20
        width: 625; height: 464
        radius: 14
        color: "#12ffffff"
        border.color: "#24ffffff"

        component Caption: Text {
            color: "#8f9aa6"; font.family: win.font; font.pixelSize: 11; font.letterSpacing: 1.2
        }

        Column {
            x: 18; y: 10
            Text { text: "0"; color: "white"; font.family: win.font; font.pixelSize: 52 }
            Caption { text: "KM/H" }
        }
        Column {
            anchors.right: parent.right; anchors.rightMargin: 18; y: 18; spacing: 4
            Image { anchors.right: parent.right; source: "../../../resources/icons/lock.svg"; sourceSize: Qt.size(30, 30) }
            Caption { anchors.right: parent.right; text: "LUKITTU" }
        }

        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 22
            spacing: 9

            Item {
                width: 200; height: 8
                BarD { visible: win.variant === 0; level: levelSlider.value; charging: chargingSwitch.checked; limit: limitSlider.value }
                // The media card's seek bar: thinner, a white fill on its groove; the
                // climate card's red, yellow and green.
                BarD {
                    visible: win.variant === 1; level: levelSlider.value; charging: chargingSwitch.checked; limit: limitSlider.value
                    barHeight: 5; groove: "#66333333"; idle: "#ffffff"
                    low: "#ffd42a"; empty: "#ff5555"; charge: "#00ff00"
                }
                // D1 glowing as the climate button and the ± arrows do: faint at rest,
                // full while charging or low.
                BarD {
                    visible: win.variant === 2; level: levelSlider.value; charging: chargingSwitch.checked; limit: limitSlider.value
                    barHeight: 5; groove: "#66333333"; idle: "#ffffff"
                    low: "#ffd42a"; empty: "#ff5555"; charge: "#00ff00"
                    glow: true
                }
                // At rest the fill is the cover's colour, as the backdrop and the media
                // card are; low and charging keep the climate card's colours.
                BarD {
                    visible: win.variant === 3; level: levelSlider.value; charging: chargingSwitch.checked; limit: limitSlider.value
                    barHeight: 5; groove: "#66333333"; idle: Qt.lighter(win.cover, 1.25)
                    low: "#ffd42a"; empty: "#ff5555"; charge: "#00ff00"
                    glow: true; glowIdle: 0.6
                }
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 18
                Text { text: Math.round(levelSlider.value * 4.9) + " km"; color: "white"; font.family: win.font; font.pixelSize: 20 }
                Text { text: Math.round(levelSlider.value) + " %"; color: "white"; font.family: win.font; font.pixelSize: 20 }
            }
        }

        Column {
            x: 18; anchors.bottom: parent.bottom; anchors.bottomMargin: 14
            Text { text: "1 284 km"; color: "white"; font.family: win.font; font.pixelSize: 24 }
            Caption { text: "TÄSSÄ KUUSSA" }
        }
        Column {
            anchors.right: parent.right; anchors.rightMargin: 18
            anchors.bottom: parent.bottom; anchors.bottomMargin: 14
            Text { anchors.right: parent.right; text: "48 316 km"; color: "white"; font.family: win.font; font.pixelSize: 24 }
            Caption { anchors.right: parent.right; text: "MATKAMITTARI" }
        }

        CarView {
            anchors.fill: parent
            anchors.margins: 1
            source: StandardPaths.writableLocation(StandardPaths.GenericConfigLocation) + "/Tesla-Homedash/car/Car.qml"
        }
    }

    // ---------------------------------------------------------------- controls
    Column {
        x: 20; y: card.y + card.height + 16
        width: card.width
        spacing: 6

        Row {
            spacing: 12
            Text { width: 120; text: "Akun taso " + Math.round(levelSlider.value) + " %"; color: "white"; anchors.verticalCenter: parent.verticalCenter }
            Slider { id: levelSlider; width: 300; from: 0; to: 100; value: 64; focusPolicy: Qt.NoFocus }
            Switch { id: chargingSwitch; checked: true; focusPolicy: Qt.NoFocus }
            Text { text: "Lataa"; color: "white"; anchors.verticalCenter: parent.verticalCenter }
        }
        Row {
            spacing: 12
            Text { width: 120; text: "Latausraja " + Math.round(limitSlider.value) + " %"; color: "white"; anchors.verticalCenter: parent.verticalCenter }
            Slider { id: limitSlider; width: 300; from: 50; to: 100; value: 80; stepSize: 5; focusPolicy: Qt.NoFocus }
            Text { text: "kuvia/s " + win.fps; color: "#f0a030"; anchors.verticalCenter: parent.verticalCenter }
        }
        Row {
            spacing: 12
            visible: win.variant === 3
            Text { width: 120; text: "Kansikuva (D3)"; color: "white"; anchors.verticalCenter: parent.verticalCenter }
            Repeater {
                model: ["#2e86de", "#c0392b", "#8e44ad", "#f6b93b", "#16a085"]
                Rectangle {
                    required property string modelData
                    width: 28; height: 28; radius: 14; color: modelData
                    border.color: win.cover === Qt.color(modelData) ? "white" : "transparent"; border.width: 2
                    MouseArea { anchors.fill: parent; onClicked: win.cover = parent.modelData }
                }
            }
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
