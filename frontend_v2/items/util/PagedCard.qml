import QtQuick
import frontend_v2

// A card that shows one of several pages, its children, each laid over the whole card:
// a sideways swipe along the bottom strip (`stripHeight` high) moves them under the
// finger, and dots in the strip say which shows. Let go past halfway, or flicked, the
// next page slides in; short of that, the page slides back. The ends give at a third
// of the finger's way. A page reads whether it is the one shown from `page`, set as it
// is let go, so the page leaving stops its work as it slides out. Only the shown page,
// and while they move its neighbour, are visible: Qt Quick does not cull, and would draw
// a page slid out of the card all the same.
//
// Each page keeps its own input above the strip (CarCard's handlers stop at its
// footer, HistoryGraph's `inputBottomInset`): a page's handler that saw a press in the
// strip would take the swipe over — the car's drag did, approved by the strip's own
// DragHandler. The card cannot keep the press from the pages: on Qt 6.12 a clipping
// item skips its children by its rectangle, not by its containmentMask.
Card {
    id: card

    default property alias pages: track.data
    property bool isCurrent: false
    property real stripHeight: 60
    // The page shown, or landing.
    property int page: 0
    // Where the pages stand, in pages: `page` at rest, between two under a swipe.
    property real position: 0

    readonly property int count: track.children.length
    // Where the dots are, in the card's coordinates (a page's too, at rest): a page keeps
    // its own labels off them.
    readonly property rect dotsRect: Qt.rect(strip.x + dots.x, strip.y + dots.y, dots.width, dots.height)

    // To page `to`, sliding there from where the pages stand. Off screen it jumps.
    function show(to) {
        page = Math.max(0, Math.min(count - 1, to))
        if (!isCurrent) {
            slide.stop()
            position = page
            return
        }
        slide.to = page
        slide.restart()
    }

    function layOut() {
        for (let i = 0; i < track.children.length; ++i) {
            const index = i
            const child = track.children[i]
            child.x = Qt.binding(() => (index - card.position) * track.width)
            child.width = Qt.binding(() => track.width)
            child.height = Qt.binding(() => track.height)
            child.visible = Qt.binding(() => Math.abs(index - card.position) < 1)
        }
    }

    // Clipped, so a page sliding in or out shows only inside the card.
    Item {
        anchors.fill: parent
        clip: true

        Item {
            id: track
            anchors.fill: parent
            onChildrenChanged: card.layOut()
        }
    }

    NumberAnimation {
        id: slide
        target: card
        property: "position"
        duration: Theme.pageSlideDuration
        easing.type: Easing.OutCubic
    }

    ReleaseVelocity { id: velocity }

    Item {
        id: strip
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: card.stripHeight

        DragHandler {
            target: null
            yAxis.enabled: false
            enabled: card.count > 1

            property real startPosition

            onActiveChanged: {
                if (active) {
                    slide.stop()
                    startPosition = card.position
                    velocity.start(centroid.scenePosition.x)
                    return
                }
                // A flick goes on to the next page its way, wherever it was let go.
                const v = velocity.release(centroid.scenePosition.x)
                if (v < -400)
                    card.show(Math.floor(card.position) + 1)
                else if (v > 400)
                    card.show(Math.ceil(card.position) - 1)
                else
                    card.show(Math.round(card.position))
            }
            // Counted from where the drag took hold, so the pages do not jump by the
            // drag threshold as it begins.
            onCentroidChanged: {
                if (!active)
                    return
                const last = card.count - 1
                let p = startPosition
                        - (centroid.scenePosition.x - centroid.sceneGrabPosition.x) / card.width
                if (p < 0)
                    p /= 3
                else if (p > last)
                    p = last + (p - last) / 3
                card.position = p
                velocity.move(centroid.scenePosition.x)
            }
        }

        PageDots {
            id: dots
            anchors.centerIn: parent
            count: card.count
            first: Math.max(0, Math.min(card.count - 1, Math.round(card.position)))
        }
    }
}
