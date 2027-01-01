import QtQuick
import frontend_v2

// A stat of the Kooste view's cards: the value, its caption under it, and a word more beside that.
Column {
    id: root

    property string caption
    property string value
    property string unit
    property string more
    property int size: 32

    spacing: 4

    Stat {
        value: root.value
        unit: root.unit
        valueSize: root.size
        unitSize: root.size > 40 ? 20 : 16
    }
    Row {
        spacing: 9

        Text {
            id: name
            text: root.caption
            color: Theme.cardTitle
            font.family: Theme.fontFamily
            font.pixelSize: 12
            font.letterSpacing: 1.2
        }
        Text {
            anchors.baseline: name.baseline
            text: root.more
            color: Theme.carCalloutAction
            font.family: Theme.fontFamily
            font.pixelSize: 13
        }
    }
}
