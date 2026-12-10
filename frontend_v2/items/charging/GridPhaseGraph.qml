import QtQuick
import frontend_v2
import "../../app/Format.js" as Format

// The household's grid power, a page of the dashboard's paged card: the power now — the
// whole supply's, large, and each phase's beside a bar in its line's colour — over the past
// hour's per phase, the shared HistoryGraph with its axes inside the plot so the lines get
// the card's room, a line and glow per phase in `Theme.gridPhaseColors`.
// The y-axis rests on 0 and its top fits the highest phase in view; a finger shows every
// phase's value at a time, two zoom. Each reading holds until the next poll's, as a step;
// each line spans its own readings — none is held back over the time before the first,
// which would show readings nobody took.
// The phases are fed only while the page shows: `Charging` seeds them from history and
// the Zappi's stream extends them, a reading a poll (once a minute).
Item {
    id: root

    property bool isCurrent: false
    // The paged card's swipe strip, along the bottom: the graph is drawn under it but
    // inspected above it.
    property real inputBottomInset: 0
    // Where the paged card's dots are: the time labels stay off them.
    property rect labelsKeepClear: Qt.rect(0, 0, 0, 0)

    onIsCurrentChanged: isCurrent ? Charging.startPhases() : Charging.stopPhases()

    readonly property var phases: Charging.phaseSeries
    readonly property var first: phases.length > 0 ? phases[0] : null

    // The total is the grid power the Zappi reports in the same poll, not the phases' sum.
    readonly property real gridWatts: phases.some(p => Format.has(wattsNow(p))) ? Charging.gridPowerW : NaN

    // A phase's last reading, or NaN once it is older than three polls: the charger or the
    // backend has stopped, and an old number would pass for the power now.
    property real clock: Date.now()
    readonly property real staleMs: 3000 * ((Settings.valuesRevision >= 0
        ? Settings.valueOf("myenergi.pollIntervalSeconds") : undefined) || 60)
    function wattsNow(phase) {
        const last = phase.count > 0 ? phase.points[phase.count - 1] : null
        return last !== null && clock - last.x < staleMs ? last.y : NaN
    }
    Timer {
        interval: 15 * 1000
        running: root.isCurrent
        repeat: true
        triggeredOnStart: true
        onTriggered: root.clock = Date.now()
    }

    // By the phase, never by its place in the list, so a missing phase repaints no other.
    function colorOf(phase) {
        return Theme.gridPhaseColors[phase % Theme.gridPhaseColors.length]
    }

    HistoryGraph {
        id: graph
        anchors.fill: parent
        showBackground: false
        axesInside: true
        labelsKeepClear: root.labelsKeepClear
        holdEnds: false
        // Under the title and the power now; room left and below for the ticks crossing the axes.
        plotMarginTop: 92
        plotMarginBottom: 10
        plotMarginLeft: 10
        plotMarginRight: 8
        // A reading is held until the next poll, then steps to it: what the power did
        // between two polls is unknown, and a straight line would claim a steady ramp.
        lineMode: "step"
        zeroBased: true
        unit: "W"
        formatValue: (v) => Format.grouped(v, "W")
        // Three glows overlap: each fainter than a lone line's.
        glowOpacity: 0.18
        lineColor: root.first !== null ? root.colorOf(root.first.phase) : Theme.accent
        seriesLabel: root.first !== null ? root.first.label : ""
        pointsData: root.first !== null ? root.first.points : []
        dataMinX: root.first !== null ? root.first.minX : 0
        dataMaxX: root.first !== null ? root.first.maxX : 1
        dataMinY: root.first !== null ? root.first.minY : 0
        dataMaxY: root.first !== null ? root.first.maxY : 1
        dataCount: root.first !== null ? root.first.count : 0
        dataLoading: Charging.phasesLoading
        inputBottomInset: root.inputBottomInset
        extraSeries: root.phases.slice(1).map(p => ({
            "points": p.points, "color": root.colorOf(p.phase), "label": p.label, "glow": true
        }))
    }

    // The dashboard cards' title (Card's).
    Text {
        x: 14
        y: 10
        text: qsTr("Verkkoteho (W)")
        color: Theme.cardTitle
        font.family: Theme.fontFamily
        font.pixelSize: 12
        font.letterSpacing: 1.2
    }

    Item {
        id: now
        x: 14
        y: 33
        width: root.width - 2 * x
        visible: root.phases.length > 0

        readonly property real phasesX: 182

        Stat {
            y: -3
            value: Format.grouped(root.gridWatts)
            unit: "W"
            caption: qsTr("YHTEENSÄ")
            valueSize: 28
            unitSize: 17
        }
        Repeater {
            model: root.phases

            Row {
                id: phaseNow
                required property var modelData
                x: now.phasesX + modelData.phase * (now.width - now.phasesX) / 3
                spacing: 9

                Rectangle {
                    width: 3
                    height: 44
                    radius: 1.5
                    color: root.colorOf(phaseNow.modelData.phase)
                }
                Stat {
                    value: Format.grouped(root.wattsNow(phaseNow.modelData))
                    unit: "W"
                    caption: phaseNow.modelData.label
                    valueSize: 24
                }
            }
        }
    }

    Connections {
        target: Charging
        function onPhasesReady() { graph.reloadFull() }
        function onPhasesTick() { graph.advanceLive() }
    }
}
