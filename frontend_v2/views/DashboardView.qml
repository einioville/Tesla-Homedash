import QtQuick
import frontend_v2

// The dashboard: a 10×16 grid (10px margins, 10px gaps) holding the map, the car
// in 3D (or, swiped to, the grid's phases), the media card, the weather panel and the
// climate panel, over
// a backdrop in the playing cover's colours (MediaBackdrop) that the climate
// switch's wave runs across (ClimateWave).
Rectangle {
    id: view

    property bool isCurrent: false

    color: Theme.dashboardBackground

    onIsCurrentChanged: {
        if (!isCurrent) {
            cameraPopup.close()
            warningsPopup.close()
            faultPopup.close()
            homeLayers.open = false
        }
    }

    readonly property real gridMargin: Theme.gridMargin
    readonly property real gridSpacing: 10
    readonly property real cellW: (width - 2 * gridMargin - 15 * gridSpacing) / 16
    readonly property real cellH: (height - 2 * gridMargin - 9 * gridSpacing) / 10

    function cellX(col) { return gridMargin + col * (cellW + gridSpacing) }
    function cellY(row) { return gridMargin + row * (cellH + gridSpacing) }
    function spanW(span) { return span * cellW + (span - 1) * gridSpacing }
    function spanH(span) { return span * cellH + (span - 1) * gridSpacing }

    // The dashboard itself, which the dialogs frost: everything but them and Luna.
    Item {
        id: surface
        anchors.fill: parent

        // Everything under the cards, as one item: the map paints its corners from it.
        Rectangle {
            id: background
            anchors.fill: parent
            color: Theme.dashboardBackground

            // The light lies where the cards let it through: the map and the media card
            // are opaque, so the cover's own colour pools beside the player, in the weather
            // card, as if spilling from it, and the rest spreads over the cards on the right.
            MediaBackdrop {
                id: backdrop
                anchors.fill: parent
                active: view.isCurrent
                // The wave paints by the light's transparency.
                base: climateWave.shown ? "transparent" : background.color
                glows: [
                    { tone: 0, radius: 520, home: Qt.point(430, 640), reach: Qt.point(150, 110),
                      periods: Qt.vector3d(37, 29, 23), phase: 0.0 },
                    { tone: 1, radius: 560, home: Qt.point(1000, 200), reach: Qt.point(200, 120),
                      periods: Qt.vector3d(43, 31, 27), phase: 1.7 },
                    { tone: 2, radius: 480, home: Qt.point(780, 630), reach: Qt.point(220, 130),
                      periods: Qt.vector3d(53, 41, 33), phase: 3.1 },
                    { tone: 0, radius: 460, home: Qt.point(1150, 560), reach: Qt.point(140, 120),
                      periods: Qt.vector3d(47, 34, 29), phase: 4.4 }
                ]
            }

            ClimateWave {
                id: climateWave
                anchors.fill: parent
                backdrop: backdrop
                button: climate.hvacButton
                origin: Qt.point(climate.x + climate.hvacButtonCenter.x, climate.y + climate.hvacButtonCenter.y)
            }
        }

        // The Kartta view's layers but for the warnings and the data card, which need the full
        // screen, switched separately (homeMapLayer*); the radar's minimap sits in the bottom-left
        // corner, clear of the controls and, heading-up, of the road ahead.
        TeslaMap {
            id: map
            x: view.cellX(0); y: view.cellY(0)
            width: view.spanW(8); height: view.spanH(6)
            isCurrent: view.isCurrent
            light: backdrop.light
            // The climate switch's water moves over the light then.
            background: climateWave.shown ? background : null
            showRadar: Settings.values.homeMapLayerRadar === true
            radarInset: Settings.values.homeMapRadarInset === true
            radarOverlay: Settings.values.homeMapRadarOverlay === true
            radarHistoryMin: Settings.values.homeMapRadarHistory
            showRoute: Settings.values.homeMapLayerRoute === true
            showCameras: Settings.values.homeMapLayerCameras === true
            onCameraOpened: (stationId) => cameraPopup.open(stationId)
            interactive: !cameraPopup.visible && !warningsPopup.visible && !faultPopup.visible
        }

        // The map's controls, out of sight until the map is touched.
        MapTouchReveal {
            id: mapControls
            teslaMap: map
            hold: homeLayers.open
        }

        // The controls' frosted glass, made once and only while they show.
        FrostLayer {
            id: mapFrost
            sourceItem: map
            live: view.isCurrent && mapControls.shown
        }

        MapZoomButtons {
            x: homeLayers.toggleButton.x
            y: homeLayers.toggleButton.y - height - 12
            teslaMap: map
            frost: mapFrost
            shown: mapControls.shown
            onUsed: mapControls.poke()
        }

        MapLayerMenu {
            id: homeLayers
            anchors.fill: parent
            backdrop: map
            frost: mapFrost
            margin: 12
            shown: mapControls.shown
            onUsed: mapControls.poke()
            layers: [
                { key: "homeMapLayerRoute", label: qsTr("Ajettu reitti") },
                { key: "homeMapLayerCameras", label: qsTr("Kelikamerat") },
                { key: "homeMapLayerRadar", label: qsTr("Sadetutka"),
                  modes: [{ key: "homeMapRadarInset", label: qsTr("Minikartta") },
                          { key: "homeMapRadarOverlay", label: qsTr("Kartan päällä") }],
                  choice: { key: "homeMapRadarHistory", label: qsTr("Historia"),
                            options: Theme.radarHistoryChoices } }
            ]
        }

        // The car, or the grid's phases: swiped between along the card's bottom.
        PagedCard {
            id: homeCard
            x: view.cellX(8); y: view.cellY(0)
            width: view.spanW(8); height: view.spanH(6)
            // Not while the screensaver hides the views or the panel is off: current all the
            // same, the car would step its weather and chevrons for hours, a charge all night.
            isCurrent: view.isCurrent && view.visible && !Display.off
            stripHeight: carCard.footerHeight

            CarCard {
                id: carCard
                isCurrent: homeCard.isCurrent && homeCard.page === 0
                onChargerFaultRequested: faultPopup.open()
            }
            GridPhaseGraph {
                isCurrent: homeCard.isCurrent && homeCard.page === 1
                inputBottomInset: homeCard.stripHeight
                labelsKeepClear: homeCard.dotsRect
            }
        }

        MediaPlayerCard {
            x: view.cellX(0); y: view.cellY(6)
            width: view.spanW(4); height: view.spanH(4)
            active: view.isCurrent
        }

        MainWeather {
            x: view.cellX(4); y: view.cellY(6)
            width: view.spanW(8); height: view.spanH(4)
            onWarningsRequested: warningsPopup.open()
        }

        ClimateCard {
            id: climate
            x: view.cellX(12); y: view.cellY(6)
            width: view.spanW(4); height: view.spanH(4)
            isCurrent: view.isCurrent
            waveOutTo: climateWave.outTo
        }
    }

    // Luna — a memorial overlay for our dog. Deliberately its OWN full-view layer
    // on top of every card (NOT part of the grid), so she ambles across the
    // foreground of the whole dashboard. Frozen while the view isn't current;
    // toggled entirely by Theme.lunaEnabled. The layer itself carries no MouseArea,
    // so the cards underneath stay tappable everywhere EXCEPT the small moving patch
    // under Luna's own tap hitbox (tap-to-sit / tap-to-wake).
    Item {
        id: lunaLayer
        anchors.fill: parent
        z: 999
        visible: Theme.lunaEnabled

        Luna {
            running: view.isCurrent && Theme.lunaEnabled
        }
    }

    FrostLayer {
        id: popupFrost
        sourceItem: surface
        live: view.isCurrent && (cameraPopup.visible || warningsPopup.visible || faultPopup.visible)
        blurMax: Theme.dialogFrostBlur
        brightness: Theme.dialogFrostBrightness
    }

    RoadCameraPopup {
        id: cameraPopup
        backdrop: surface
        frost: popupFrost
        onShowing: (coordinate) => map.holdAt(coordinate)
        onShownChanged: if (!shown) map.releaseHold()
    }

    WeatherWarningsPopup {
        id: warningsPopup
        backdrop: surface
        frost: popupFrost
        place: Weather.view.meta ? Weather.view.meta.place : ""
        warnings: (Weather.view.warnings || []).filter(w => w.appliesHere)
    }

    ChargerFaultPopup {
        id: faultPopup
        backdrop: surface
        frost: popupFrost
    }
}
