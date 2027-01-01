import QtQuick
import frontend_v2

// A value a day over a month, as bars, with a second one on top of the first where there is
// one (`extra`: the charging loss over what reached the battery). Not a HistoryGraph, which
// draws a logged value's line over time: a day's sum has no value between two days.
//
// A click on a day keeps it picked and another lets it go; a finger sliding over the days
// only peeks. The view holds the day, as both its graphs show the same one.
Card {
    id: root

    property int days: 30           // in the month
    property var values: []         // one for each day so far
    property var extra: []
    property color barColor
    property color extraColor
    property var legend: []         // [{ name, color }]
    property int day: 0             // the one shown, 0 for none
    property string reading         // its values in words
    property string remark          // in the same place while none is
    property string emptyText

    signal peeked(int day)          // 0 as the finger leaves
    signal clicked(int day)

    readonly property int upto: values.length
    readonly property real peak: Math.max(0, ...values.map((value, i) => value + (extra[i] || 0)))
    // The axis in two to four round steps.
    readonly property real tick: {
        if (peak <= 0)
            return 10
        const scale = Math.pow(10, Math.floor(Math.log10(peak / 3)))
        return [1, 2, 2.5, 5, 10].map(step => step * scale).find(step => step * 4 >= peak * 1.04)
    }
    readonly property real axisMax: Math.max(tick, Math.ceil(peak * 1.04 / tick) * tick)

    readonly property real plotX: 48
    readonly property real plotY: 62
    readonly property real plotWidth: width - plotX - 16
    readonly property real plotHeight: height - plotY - 34
    readonly property real slot: plotWidth / days

    function xOf(d) {
        return plotX + (d - 0.5) * slot
    }
    function yOf(value) {
        return plotY + plotHeight * (1 - value / axisMax)
    }

    Text {
        anchors.right: parent.right
        anchors.rightMargin: 16
        y: 9
        readonly property bool picked: root.day > 0
        text: picked ? root.reading : root.remark
        color: picked ? "white" : Theme.cardNote
        font.family: Theme.fontFamily
        font.pixelSize: picked ? 16 : 12
    }

    Row {
        x: 14
        y: 33
        spacing: 18

        Repeater {
            model: root.legend

            Row {
                id: key
                required property var modelData
                spacing: 7

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 10
                    height: 10
                    radius: 3
                    color: key.modelData.color
                }
                Text {
                    text: key.modelData.name
                    color: Theme.carCalloutAction
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                }
            }
        }
    }

    Repeater {
        model: Math.round(root.axisMax / root.tick) + 1

        Item {
            id: rule
            required property int index
            readonly property real value: index * root.tick

            Rectangle {
                x: root.plotX
                y: Math.round(root.yOf(rule.value))
                width: root.plotWidth
                height: 1
                color: rule.index === 0 ? "#40ffffff" : "#14ffffff"
            }
            Text {
                width: root.plotX - 10
                y: root.yOf(rule.value) - height / 2
                horizontalAlignment: Text.AlignRight
                text: root.tick % 1 ? rule.value.toFixed(1) : rule.value
                color: Theme.cardTitle
                font.family: Theme.fontFamily
                font.pixelSize: 12
            }
        }
    }

    Repeater {
        model: root.days

        Text {
            required property int index
            readonly property int d: index + 1
            readonly property bool picked: d === root.day

            visible: d === 1 || d % 5 === 0 || picked
            // The picked day's number beside a fixed one: the fixed one gives way.
            opacity: !picked && root.day > 0 && Math.abs(d - root.day) < 2 ? 0 : 1
            x: root.xOf(d) - width / 2
            y: root.height - 26
            text: d
            color: picked ? "white" : Theme.cardTitle
            font.family: Theme.fontFamily
            font.pixelSize: 12
        }
    }

    Rectangle {
        visible: root.day > 0
        x: root.xOf(root.day) - root.slot / 2
        y: root.plotY - 6
        width: root.slot
        height: root.plotHeight + 6
        color: "#1affffff"
        radius: 4
    }

    component Glide: NumberAnimation {
        duration: Theme.recapBarDuration
        easing.type: Easing.OutCubic
    }
    component Bar: Rectangle {
        property real from: 0
        property real to: 0
        // The ends glide, each on its own, and the height is only what lies between them. A
        // height gliding after a gliding top trails it, and the foot drops under the axis.
        property real head: root.yOf(to)
        property real foot: root.yOf(from)

        x: -width / 2
        y: head
        width: Math.min(16, root.slot - 6)
        height: Math.max(0, foot - head)
        topLeftRadius: 4
        topRightRadius: topLeftRadius

        Behavior on head { Glide {} }
        Behavior on foot { Glide {} }
    }

    // A bar for every day there can be, unused ones at nothing: a model that follows the month's
    // length makes them all anew with it, and a new bar stands at once where the others glide.
    Repeater {
        model: 31

        Item {
            id: column
            required property int index
            readonly property int d: index + 1
            readonly property real value: root.values[index] || 0
            readonly property real extra: root.extra[index] || 0

            visible: d <= root.upto
            x: root.xOf(d)
            opacity: root.day > 0 && root.day !== d ? 0.45 : 1

            Bar {
                to: column.value
                color: root.barColor
                topLeftRadius: column.extra > 0 ? 0 : 4
            }
            // 2 px clear of what it stands on.
            Bar {
                visible: column.extra > 0
                from: column.value + 2 / root.plotHeight * root.axisMax
                to: Math.max(column.value + column.extra, from)
                color: root.extraColor
            }
        }
    }

    Text {
        visible: root.upto > 0 && root.peak <= 0
        x: root.plotX + (root.plotWidth - width) / 2
        y: root.plotY + (root.plotHeight - height) / 2
        text: root.emptyText
        color: Theme.cardTitle
        font.family: Theme.fontFamily
        font.pixelSize: 16
    }

    MouseArea {
        property real pressX
        property int pressDay
        property bool sliding

        x: root.plotX
        y: root.plotY - 10
        width: root.plotWidth
        height: root.height - y
        enabled: root.upto > 0
        preventStealing: true

        function dayAt(px) {
            return Math.max(1, Math.min(root.upto, Math.floor(px / root.slot) + 1))
        }

        onPressed: (event) => {
            pressX = event.x
            pressDay = dayAt(event.x)
            sliding = false
            root.peeked(pressDay)
        }
        onPositionChanged: (event) => {
            sliding = sliding || Math.abs(event.x - pressX) > Theme.recapSlideThreshold
            if (sliding)
                root.peeked(dayAt(event.x))
        }
        onReleased: {
            root.peeked(0)
            if (!sliding)
                root.clicked(pressDay)
        }
        onCanceled: root.peeked(0)
    }
}
