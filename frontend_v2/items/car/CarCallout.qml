import QtQuick
import frontend_v2

// One control over the 3D car: a thin upright line from the point it belongs to up to its
// label, two lines of text beside the line's upper end or an icon on top of it. The line ends
// exactly at `at`, in the parent's coordinates, and line and label move with it as one. How far
// above it the label begins and on which side it lies are the parent's to choose (CarCallouts.qml).
Item {
    id: callout

    property vector3d at
    property bool shown: false
    // How far above the point the label's upper edge is, short of `ceiling`: a point carried up
    // close under it takes the label along only with the last of the line.
    property real rise: 64
    property real ceiling: 0
    readonly property real minLine: 14
    // 1: the text right of the line, -1: left of it.
    property int side: 1

    property string action
    property string name
    property url icon
    property color tint: Theme.dataLabelValue
    // Asked for and not yet done by the car: it takes no more taps.
    property bool waiting: false
    // Whether a tap does anything now: a control that only tells a state takes none.
    property bool tappable: true

    signal tapped

    readonly property bool isIcon: icon.toString() !== ""
    readonly property real labelWidth: isIcon ? 30 : texts.implicitWidth
    readonly property real labelHeight: isIcon ? 30 : texts.implicitHeight
    readonly property int gap: isIcon ? 6 : 9

    // The label and the line, in the parent's coordinates, for a point at `at`.
    function labelAt(at, rise, side) {
        const top = Math.min(Math.max(ceiling, at.y - rise), at.y - minLine - (isIcon ? labelHeight + gap : 0))
        return Qt.rect(isIcon ? at.x - labelWidth / 2 : side > 0 ? at.x + gap : at.x - gap - labelWidth,
                       top, labelWidth, labelHeight)
    }
    function lineFrom(at, rise) {
        const from = labelAt(at, rise, 1).y + (isIcon ? labelHeight + gap : 0)
        return Qt.rect(at.x - 0.5, from, 1, at.y - from)
    }

    opacity: shown ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: Theme.carCalloutFadeDuration; easing.type: Easing.InOutQuad } }

    // A change of place, as when the car's stats grow, is animated only while in sight: one
    // coming up is already where it belongs.
    property real drawnRise: rise
    Behavior on drawnRise {
        enabled: callout.visible
        NumberAnimation { duration: Theme.carCalloutMoveDuration; easing.type: Easing.InOutCubic }
    }
    // The text goes over to the other side of the line unseen.
    property int drawnSide: side
    Behavior on drawnSide {
        enabled: callout.visible
        SequentialAnimation {
            NumberAnimation { target: label; property: "opacity"; to: 0; duration: Theme.pressDuration }
            PropertyAction {}
            NumberAnimation { target: label; property: "opacity"; to: 1; duration: Theme.pressDuration }
        }
    }

    Rectangle {
        readonly property rect place: callout.lineFrom(callout.at, callout.drawnRise)
        x: place.x
        y: place.y
        width: place.width
        height: place.height
        color: Theme.carCalloutLine
    }

    Item {
        id: label

        readonly property rect place: callout.labelAt(callout.at, callout.drawnRise, callout.drawnSide)
        x: Math.round(place.x)
        y: Math.round(place.y)
        width: place.width
        height: place.height
        scale: tap.pressed ? 0.94 : 1
        Behavior on scale { NumberAnimation { duration: Theme.pressDuration } }

        Column {
            id: texts
            visible: !callout.isIcon
            spacing: 1

            Text {
                x: callout.drawnSide < 0 ? callout.labelWidth - width : 0
                text: callout.action
                color: Theme.carCalloutAction
                font.family: Theme.fontFamily
                font.pixelSize: 13
            }
            Text {
                x: callout.drawnSide < 0 ? callout.labelWidth - width : 0
                text: callout.name
                color: Theme.dataLabelValue
                font.family: Theme.fontFamily
                font.pixelSize: 16
            }
        }

        TintedIcon {
            visible: callout.isIcon
            anchors.centerIn: parent
            source: callout.icon
            tint: callout.tint
            iconSize: 28
            opacity: callout.waiting ? 0.4 : 1
            Behavior on opacity { NumberAnimation { duration: Theme.carCalloutFadeDuration } }
        }

        // A finger's 48 px round the label. A drag that starts here is still the car's.
        Item {
            anchors.centerIn: parent
            width: Math.max(48, parent.width + 16)
            height: Math.max(48, parent.height + 12)

            TapHandler {
                id: tap
                enabled: callout.shown && !callout.waiting && callout.tappable
                onTapped: callout.tapped()
            }
        }
    }
}
