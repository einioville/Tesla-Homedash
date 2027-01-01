import QtQuick
import frontend_v2

// Where the month's energy went: one bar, and its shares in percent under it in even columns. With no
// charger to compare with there is no loss, and the shares are of the battery's energy.
Card {
    id: root

    property var shares: null
    readonly property bool metered: shares !== null && shares.loss !== undefined

    readonly property var parts: shares === null ? [] : [
        { name: qsTr("AJO"), share: shares.driving, color: Theme.recapDriving },
        { name: qsTr("SEISONTA"), share: shares.parked, color: Theme.recapParked },
        { name: qsTr("LATAUSHÄVIÖT"), share: shares.loss, color: Theme.recapLoss }
    ].filter(part => part.share !== undefined)

    title: shares === null || metered ? qsTr("MIHIN LADATTU ENERGIA MENI") : qsTr("MIHIN AKUN ENERGIA MENI")

    Row {
        id: bar
        x: 14
        y: 38
        spacing: 2
        readonly property real room: root.width - 2 * x - spacing * (root.parts.length - 1)

        Repeater {
            id: slices
            model: root.parts

            Rectangle {
                required property var modelData
                required property int index

                width: modelData.share / 100 * bar.room
                height: 28
                color: modelData.color
                topLeftRadius: index === 0 ? 4 : 0
                bottomLeftRadius: topLeftRadius
                topRightRadius: index === slices.count - 1 ? 4 : 0
                bottomRightRadius: topRightRadius
            }
        }
    }

    Row {
        x: bar.x
        y: bar.y + 40

        Repeater {
            id: columns
            model: root.parts

            Column {
                id: column
                required property var modelData

                width: (root.width - 2 * bar.x) / columns.count
                spacing: 3

                Stat {
                    anchors.horizontalCenter: parent.horizontalCenter
                    value: column.modelData.share
                    unit: "%"
                    valueSize: 32
                    unitSize: 16
                }
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 7

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 11
                        height: 11
                        radius: 3
                        color: column.modelData.color
                    }
                    Text {
                        text: column.modelData.name
                        color: Theme.cardTitle
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        font.letterSpacing: 1.2
                    }
                }
            }
        }
    }
}
