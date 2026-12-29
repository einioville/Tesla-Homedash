import QtQuick
import frontend_v2
import "ChargerFault.js" as Fault

// The fault the home charger reports, in words: what is wrong, why, and what to do. Opened from the
// car card's warning triangle; the dashboard hosts it and closes it when the view goes, and it closes
// itself once the charger is well again. On frosted glass at reading height, as the weather warnings.
ModalDialog {
    id: popup

    readonly property int fault: Charging.fault
    readonly property var about: Fault.describe(fault)
    property bool shown: false

    function open() { popup.shown = true }
    function close() { popup.shown = false }

    onFaultChanged: if (fault === 0) close()

    visible: shown && fault > 0
    onScrimClicked: popup.close()

    cardWidth: 520
    cardHeight: words.y + words.height + closeButton.height + 42
    // Centred on 40 % of the height.
    cardTopMargin: Math.round(popup.height * 0.4 - cardHeight / 2)

    TintedIcon {
        id: triangle
        x: 22
        y: 22
        source: "qrc:/resources/icons/warning.svg"
        tint: Theme.carBatteryEmpty
        iconSize: 34
    }

    Column {
        id: words
        anchors.left: triangle.right
        anchors.leftMargin: 16
        anchors.right: parent.right
        anchors.rightMargin: 22
        y: 22
        spacing: 12

        Column {
            spacing: 3

            Text {
                text: popup.about.title
                font.family: Theme.fontFamily
                font.pixelSize: 19
                font.bold: true
                color: Theme.dataLabelValue
            }
            Text {
                // 255 is a fault without a number of its own.
                text: qsTr("Laturi") + " · " + (popup.fault < 255 ? qsTr("Vikakoodi %1").arg(popup.fault) : qsTr("Ei vikakoodia"))
                font.family: Theme.fontFamily
                font.pixelSize: 13
                color: Theme.dataLabelTitle
            }
        }

        Repeater {
            model: [popup.about.cause, popup.about.action]

            Text {
                required property string modelData
                width: words.width
                text: modelData
                font.family: Theme.fontFamily
                font.pixelSize: 15
                color: Theme.dataLabelValue
                wrapMode: Text.WordWrap
            }
        }
    }

    DialogButton {
        id: closeButton
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 20
        primary: true
        label: qsTr("Sulje")
        onActivated: popup.close()
    }
}
