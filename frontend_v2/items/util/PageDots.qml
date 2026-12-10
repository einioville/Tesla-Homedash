import QtQuick

// Where the shown pages sit among all of them: a dot per page, the shown ones drawn
// long. The Weather view's days (three shown at a time) and the dashboard's paged card.
Row {
    id: dots

    property int count: 0
    // The first page shown, and how many show at once.
    property int first: 0
    property int shown: 1

    spacing: 4

    Repeater {
        model: dots.count

        Rectangle {
            required property int index
            readonly property bool lit: index >= dots.first && index < dots.first + dots.shown

            width: lit ? 10 : 5
            height: 5
            radius: 2.5
            color: lit ? "#d0ffffff" : "#40ffffff"

            Behavior on width { NumberAnimation { duration: 150 } }
        }
    }
}
