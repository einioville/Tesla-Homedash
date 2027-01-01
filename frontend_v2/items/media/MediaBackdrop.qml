import QtQuick
import frontend_v2

// A backdrop of the cover's colours (Media.palette) as soft light drifting slowly
// behind a view — the dashboard's cards and the Media view. It follows the music:
// a new cover's colours fade in, and on a pause the drift slows to a stop and the
// light dims, coming back with the playback. Where the light lies is the view's
// to say (`glows`), since it depends on what covers the backdrop there; SoftLight draws it.
//
// Load-bearing:
//  - The drift steps on a MotionTimer, never an Animation. While any Animation runs, Qt
//    Quick redraws the window on every frame, the map and every card with it; a
//    timer redraws it only when a step changes something. Measured on Qt 6.11: an
//    item moved every 50 ms by a Timer, 20 frames a second; by a NumberAnimation,
//    60. The light has no edges and moves a few px a second, so the steps do not
//    show. The pause's slow-down and dimming are stepped by the same timer for the
//    same reason; only a new cover's colours animate, once per track.
//  - Still off screen, under the screensaver (the view host is hidden) and with
//    the panel off; paused and settled, the timer stops as well.
Item {
    id: backdrop

    // The owning view's isCurrent.
    property bool active: true
    // One entry per pool of light, in this item's px: { tone: palette index 0–2,
    // radius, home: point, reach: point, periods: vector3d (s), phase } (see SoftLight).
    property var glows: []
    // A glow's alpha at its centre, before a pause dims it.
    property real strength: Theme.backdropStrength
    // The flat colour it lies over, if nothing else does and nothing reads its transparency: the
    // light is then drawn opaque, for a window's worth of pixels less a redraw (SoftLight).
    property color base: "transparent"
    // What draws it, for what shows part of it elsewhere (TeslaMap's corners).
    readonly property alias light: softLight

    readonly property int tickMs: 50
    readonly property bool live: active && visible && !Display.off
    readonly property real paceTarget: Media.isPlaying ? 1 : 0
    readonly property real glowTarget: Media.isPlaying ? 1 : Theme.backdropPausedGlow

    // Seconds of drift so far; it advances at `pace` (0–1) and the glows' light is
    // at `glow` of full. Both step toward their targets over backdropSettleDuration.
    property real clock: 0
    property real pace: 0
    property real glow: 1

    // The palette's colour i. A cover with fewer distinct colours fills the rest
    // with deeper shades of its own, a little round the hue, rather than a colour
    // that is not in the art.
    function tone(i) {
        var p = Media.palette
        if (i < p.length)
            return p[i]
        var base = p.length > 0 ? p[p.length - 1] : Media.dominantColor
        return shade(base, i % 2 ? 0.03 : -0.03, 0.7)
    }
    function shade(c, dHue, valueScale) {
        var h = c.hsvHue < 0 ? 0 : (c.hsvHue + dHue + 1) % 1
        return Qt.hsva(h, c.hsvSaturation, c.hsvValue * valueScale, 1)
    }
    function toward(value, target, maxStep) {
        return value < target ? Math.min(target, value + maxStep)
                              : Math.max(target, value - maxStep)
    }

    onLiveChanged: if (live) settle()
    Component.onCompleted: settle()

    // Coming into sight, the backdrop is as the music already is.
    function settle() {
        pace = paceTarget
        glow = glowTarget
    }

    MotionTimer {
        interval: backdrop.tickMs
        running: backdrop.live && (backdrop.paceTarget > 0 || backdrop.pace > 0
                                   || backdrop.glow !== backdrop.glowTarget)
        onStep: (ms) => {
            // A late step (a busy frame) catches up, but never by more than a moment.
            var dt = Math.min(0.25, ms / 1000)
            var step = dt * 1000 / Theme.backdropSettleDuration
            backdrop.pace = backdrop.toward(backdrop.pace, backdrop.paceTarget, step)
            backdrop.glow = backdrop.toward(backdrop.glow, backdrop.glowTarget,
                                            step * (1 - Theme.backdropPausedGlow))
            // Eased, so the drift sets off and comes to rest gently.
            var p = backdrop.pace
            backdrop.clock += dt * p * p * (3 - 2 * p)
        }
    }

    component Tone: QtObject {
        required property int index
        property color shown: backdrop.tone(index)
        Behavior on shown {
            enabled: backdrop.live
            ColorAnimation { duration: Theme.backdropFadeDuration; easing.type: Easing.InOutSine }
        }
    }
    readonly property list<Tone> tones: [Tone { index: 0 }, Tone { index: 1 }, Tone { index: 2 }]

    SoftLight {
        id: softLight
        anchors.fill: parent
        glows: backdrop.glows
        tones: [backdrop.tones[0].shown, backdrop.tones[1].shown, backdrop.tones[2].shown]
        clock: backdrop.clock
        strength: backdrop.strength * backdrop.glow
        base: backdrop.base
    }
}
