import QtQuick
import frontend_v2

// A value with its unit beside it and a small caps caption under it: the Kartta view's
// live data, the corners of the dashboard's car card and its phase page. `alignRight` lines it
// up on its right edge, for a stat in a right-hand corner.
Column {
    id: stat

    property string value
    property string unit
    property string caption
    property int valueSize: 30
    property int unitSize: 14
    property bool alignRight: false

    spacing: 2

    FontMetrics {
        id: metrics
        font: valueText.font
    }

    Row {
        anchors.right: stat.alignRight ? parent.right : undefined
        spacing: 5
        height: Math.ceil(metrics.height)

        Text {
            id: valueText
            // On the font's own baseline: the narrow space grouping thousands (Format.grouped)
            // comes from a fallback font with a taller line, which would set "1 148" lower than
            // "981" in the stat beside it.
            y: metrics.ascent - baselineOffset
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
            font.pixelSize: stat.unitSize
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
