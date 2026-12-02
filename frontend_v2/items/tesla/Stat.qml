import QtQuick
import frontend_v2

// A value with its unit beside it and a small caps caption under it: the Kartta view's
// live data and the corners of the dashboard's car card. `alignRight` lines it up on its
// right edge, for a stat in a right-hand corner.
Column {
    id: stat

    property string value
    property string unit
    property string caption
    property int valueSize: 30
    property bool alignRight: false

    spacing: 2

    Row {
        anchors.right: stat.alignRight ? parent.right : undefined
        spacing: 5

        Text {
            id: valueText
            text: stat.value
            color: "white"
            font.family: Theme.fontFamily
            font.pixelSize: stat.valueSize
        }
        Text {
            anchors.baseline: valueText.baseline
            visible: stat.value !== "—" && stat.unit.length > 0
            text: stat.unit
            color: "#b8c2cc"
            font.family: Theme.fontFamily
            font.pixelSize: 14
        }
    }
    Text {
        anchors.right: stat.alignRight ? parent.right : undefined
        visible: stat.caption.length > 0
        text: stat.caption
        color: Theme.cardTitle
        font.family: Theme.fontFamily
        font.pixelSize: 11
        font.letterSpacing: 1.2
    }
}
