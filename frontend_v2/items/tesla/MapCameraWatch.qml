import QtQuick

// The cue to redo work that depends on a map's view — fetching for it, choosing what shows in
// it — without redoing it every frame of a map that follows the car: `changed()` fires once
// the camera of `geoMap` has rested `restMs`, and every `paceMs` while it keeps moving.
// RadarLayer, PlaceLabels and RoadCameras watch their map with one.
Item {
    id: root

    // Not `map`: a binding `map: map` can read this property itself.
    property Item geoMap: null
    property bool active: true
    property int restMs: 400
    property int paceMs: 1500

    signal changed()

    // When the camera last moved, ms since the epoch.
    property double movedMs: 0

    // Called every frame of a map that follows the car, so it touches no running timer, and starts
    // one only once the frame's work is over: starting a Timer ticks every animation there and then
    // if a millisecond has passed since the last tick, as on a slow machine it has. From in here
    // that moved the car, and the map with it, a second time within the same step of the car.
    function moved() {
        if (!active)
            return
        movedMs = Date.now()
        if (!rest.running || !pace.running)
            Qt.callLater(root.arm)
    }
    function arm() {
        if (!rest.running) {
            rest.interval = restMs
            rest.start()
        }
        if (!pace.running)
            pace.start()
    }

    Connections {
        target: root.geoMap
        function onCenterChanged() { root.moved() }
        function onZoomLevelChanged() { root.moved() }
        function onBearingChanged() { root.moved() }
        function onWidthChanged() { root.moved() }
        function onHeightChanged() { root.moved() }
        function onMapReadyChanged() { root.changed() }
    }

    // Runs its time out, then on for what is left since the last move, if it moved meanwhile.
    Timer {
        id: rest
        onTriggered: {
            const left = root.movedMs + root.restMs - Date.now()
            if (left > 0 && left <= root.restMs) {
                interval = left
                start()
            } else {
                root.changed()
            }
        }
    }

    Timer {
        id: pace
        interval: root.paceMs
        onTriggered: root.changed()
    }
}
