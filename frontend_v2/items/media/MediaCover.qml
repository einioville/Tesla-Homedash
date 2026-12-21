import QtQuick
import QtQuick.Effects
import frontend_v2

// Album cover art + its dark halo shadow + tap-to-play/pause. Shared by the
// dashboard card and the fullscreen media view. The shadow is scaled from the
// card's 160 px reference (blur 24, spread 6) so it looks the same at any size.
// RoundedImage already loads the art at the display size from the full-resolution
// source, so a larger coverSize is automatically sharper.
//
// A new cover slides in from the right as the old one leaves to the left, or the
// other way when it is a previous one (Media.coverDirection). A change in the
// middle of a slide carries on from where the covers are. A skip changes the cover
// at once when it is in memory; when it is not (Media.coverWaits), the old cover
// moves holdOffset out of the way and the new one slides in when it comes, or the
// old one springs back when none does.
//
// With `swipe` on (the Media view) a sideways swipe over the cover skips: to the
// left the next track, to the right the previous one, the way the new cover then
// comes in. The cover follows the finger, easing off towards swipeReach. Let go
// short of a skip, it springs back; past one, it goes on from where it is. A tap
// plays or pauses.
Item {
    id: root

    property real coverSize: 160
    // Corner radius of the art (and its halo); the fullscreen view overrides it
    // for gentler, larger rounding.
    property int coverRadius: Theme.coverRadius
    // The owning view's isCurrent: a hidden view swaps the cover in place, since
    // an animation renders the whole window while it runs.
    property bool active: true
    property bool swipe: false

    // A swipe skips past swipeCommit px of finger travel, or when flicked that way
    // at swipeFlick px/s. The cover moves swipeFollow of the finger's distance at
    // first, easing off towards swipeReach, which it never passes.
    readonly property real swipeCommit: coverSize * 0.18
    readonly property real swipeFlick: 600
    readonly property real swipeFollow: 0.8
    readonly property real swipeReach: coverSize * 0.55
    property real dragX: 0
    // The finger travel the cover's position at the drag's start stands for, so a
    // cover caught away from the centre does not jump.
    property real dragOrigin: 0
    property CoverLayer dragged: null
    readonly property ReleaseVelocity swipeSpeed: ReleaseVelocity {}

    readonly property real shadowBlur: coverSize * (24 / 160)
    readonly property real shadowSpread: coverSize * (6 / 160)
    // A cover and a gap: the covers move in step, side by side like pages, and never
    // overlap — two translucent covers over each other turn to mud.
    readonly property real slideDistance: coverSize + 48
    readonly property int slideMs: 560
    readonly property real holdOffset: coverSize * 0.3
    readonly property int restMs: 320

    // The layers take turns: `front` shows the current cover, and a new one loads
    // into `spare` before it slides in. Three, so that a skip in the middle of a
    // slide has one to load into while the two in motion go on.
    readonly property list<CoverLayer> layers: [layerA, layerB, layerC]
    property int frontIndex: 0
    readonly property CoverLayer front: layers[frontIndex]
    readonly property CoverLayer spare: layers[(frontIndex + 1) % layers.length]
    property bool pending: false

    // What plays next is asked for while a cover shows, so that a skip finds its
    // cover in memory: at once when nothing is known to be next, and a few seconds
    // into each Spotify track, since the queue can lag the change.
    readonly property bool asksNext: active && Server.connected && Media.mediaType > 0

    implicitWidth: coverSize
    implicitHeight: coverSize

    onAsksNextChanged: askNextIfUnknown()
    onActiveChanged: if (!active) settle(Media.coverArtId)

    component CoverLayer: Item {
        id: layer

        property alias source: image.source
        readonly property alias status: image.status
        // Where the latest glide ends.
        property real restX: 0
        readonly property alias gliding: glideAnim.running

        width: root.coverSize
        height: root.coverSize

        function glide(toX, toOpacity, ms, fadeMs, easing) {
            glideAnim.stop()
            restX = toX
            moveX.to = toX
            moveX.duration = ms
            moveX.easing.type = easing
            fade.to = toOpacity
            fade.duration = fadeMs
            glideAnim.start()
        }

        function place(atX, atOpacity) {
            glideAnim.stop()
            restX = atX
            x = atX
            opacity = atOpacity
        }

        ParallelAnimation {
            id: glideAnim
            NumberAnimation {
                id: moveX
                target: layer
                property: "x"
                easing.overshoot: 1
            }
            NumberAnimation {
                id: fade
                target: layer
                property: "opacity"
            }
        }

        RectangularShadow {
            anchors.fill: image
            radius: root.coverRadius
            blur: root.shadowBlur
            spread: root.shadowSpread
            offset: Qt.vector2d(0, 0)
            color: "#ff000000"
        }

        RoundedImage {
            id: image
            anchors.fill: parent
            radius: root.coverRadius
        }
    }

    CoverLayer { id: layerA }
    CoverLayer { id: layerB; opacity: 0 }
    CoverLayer { id: layerC; opacity: 0 }

    Component.onCompleted: {
        settle(Media.coverArtId)
        askNextIfUnknown()
    }

    Connections {
        target: Media

        function onCoverArtIdChanged() {
            // The first picture has nothing to slide in over.
            if (!root.active || root.front.source.toString().length === 0)
                root.settle(Media.coverArtId)
            else
                root.slideTo(Media.coverArtId)
        }
        function onCoverWaitsChanged() { root.rest() }
        function onCoverDirectionChanged() { root.rest() }
        function onNextChanged() { root.askNextIfUnknown() }
        function onTitleChanged() {
            if (root.asksNext && Media.mediaType === 2)
                askNextTimer.restart()
        }
    }

    Connections {
        target: root.spare
        enabled: root.pending

        function onStatusChanged() {
            if (root.spare.status === Image.Ready) {
                root.startSlide()
            } else if (root.spare.status === Image.Error) {
                root.pending = false
                root.rest()
            }
        }
    }

    function askNextIfUnknown() {
        if (asksNext && Media.nextTitle.length === 0)
            askUnknownTimer.restart()
    }

    // Shows a cover in place, nothing moving.
    function settle(source) {
        pending = false
        for (const layer of layers)
            layer.place(0, layer === front ? 1 : 0)
        front.source = source
    }

    // Slides a cover in once it has loaded, from wherever the shown one is.
    function slideTo(source) {
        pending = true
        spare.place(0, 0)
        spare.source = source
        // A picture still in the pixmap cache has started it from within that line.
        if (pending && spare.status === Image.Ready)
            startSlide()
    }

    function startSlide() {
        pending = false
        const outgoing = front
        const incoming = spare
        const entry = outgoing.x + Media.coverDirection * slideDistance
        const restsAt = waitingX()
        for (const layer of layers) {
            layer.z = layer === incoming ? 1 : 0
            // A page apart all the way, the one a slide before sent off too.
            if (layer !== incoming && layer.opacity > 0)
                layer.glide(layer.x + restsAt - entry, 0, slideMs, slideMs * 0.7, Easing.OutCubic)
        }
        incoming.place(entry, 0)
        // In early, since it starts most of the way on screen.
        incoming.glide(restsAt, followOpacity(restsAt), slideMs, slideMs * 0.4, Easing.OutCubic)
        frontIndex = layers.indexOf(incoming)
    }

    // Where the shown cover belongs: out of the way of one a skip waits for, else 0.
    function waitingX() {
        return Media.coverWaits ? -Media.coverDirection * holdOffset : 0
    }

    function followOpacity(x) {
        return 1 - 0.25 * Math.abs(x) / swipeReach
    }

    // Takes the shown cover where it belongs, unless it is under a finger, about to
    // leave or on its way there.
    function rest() {
        if (!active || dragged === front || pending)
            return
        const x = waitingX()
        if (front.gliding ? front.restX === x : front.x === x)
            return
        front.glide(x, followOpacity(x), restMs, restMs,
                    x === 0 ? Easing.OutBack : Easing.OutCubic)
    }

    // Moves the swiped cover, unless a slide has taken it over.
    function follow() {
        if (dragged !== front)
            return
        const x = swipeReach * Math.tanh((dragOrigin + dragX) * swipeFollow / swipeReach)
        dragged.place(x, followOpacity(x))
    }

    function endSwipe(speed) {
        const flicked = Math.abs(speed) >= swipeFlick && Math.sign(speed) === Math.sign(dragX)
        const skips = Math.abs(dragX) >= swipeCommit || flicked && Math.abs(dragX) > 12
        dragged = null
        if (skips) {
            if (dragX < 0)
                Media.skipForward()
            else
                Media.skipBackward()
        }
        // No skip, or one that keeps the cover: a restart, a track off the same album.
        rest()
    }

    // A new track or player comes in several packets, each a change: one ask for them all.
    Timer {
        id: askUnknownTimer
        interval: 100
        onTriggered: if (root.asksNext && Media.nextTitle.length === 0) Media.requestNext()
    }

    Timer {
        id: askNextTimer
        interval: 3000
        onTriggered: if (root.asksNext) Media.requestNext()
    }

    // A drag past the threshold cancels the tap.
    TapHandler {
        onTapped: Media.pausePlay()
    }

    DragHandler {
        enabled: root.swipe
        target: null
        yAxis.enabled: false

        onActiveChanged: {
            if (active) {
                root.dragged = root.front
                const at = Math.max(-0.99, Math.min(0.99, root.front.x / root.swipeReach))
                root.dragOrigin = Math.atanh(at) * root.swipeReach / root.swipeFollow
                root.dragX = activeTranslation.x
                root.swipeSpeed.start(root.dragX)
                root.follow()
            } else {
                root.endSwipe(root.swipeSpeed.release(root.dragX))
            }
        }
        onActiveTranslationChanged: {
            if (!active)
                return
            root.dragX = activeTranslation.x
            root.swipeSpeed.move(root.dragX)
            root.follow()
        }
    }
}
