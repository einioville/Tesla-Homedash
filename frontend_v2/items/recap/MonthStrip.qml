import QtQuick
import frontend_v2

// The month on show between its arrows, with a line under it for one still going on or one
// that did not come.
Card {
    id: root

    component Arrow: Item {
        id: arrow

        property int step
        property bool available
        property alias source: icon.source

        width: 84
        height: parent.height
        opacity: available ? 1 : 0.2

        TintedIcon {
            id: icon
            anchors.centerIn: parent
            iconSize: 36
        }
        TapHandler {
            enabled: arrow.available
            onTapped: Recap.step(arrow.step)
        }
    }

    Arrow {
        step: -1
        available: Recap.hasPrevious
        source: "qrc:/resources/icons/arrow_left.svg"
    }
    Arrow {
        anchors.right: parent.right
        step: 1
        available: Recap.hasNext
        source: "qrc:/resources/icons/arrow_right.svg"
    }

    Column {
        anchors.centerIn: parent
        spacing: 3

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            readonly property string name: Qt.locale("fi_FI").standaloneMonthName(Recap.month - 1)
            text: Recap.year > 0 ? name.charAt(0).toUpperCase() + name.slice(1) + " " + Recap.year : "—"
            color: "white"
            font.family: Theme.fontFamily
            font.pixelSize: 24
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: text.length > 0
            text: {
                if (Recap.failed)
                    return qsTr("Tietoja ei saatu")
                const upto = Recap.data.upto
                if (!Recap.ready || upto === Recap.data.days)
                    return ""
                return upto === 1 ? qsTr("1. päivä") : qsTr("1.–%1. päivä").arg(upto)
            }
            color: Theme.cardTitle
            font.family: Theme.fontFamily
            font.pixelSize: 13
        }
    }
}
