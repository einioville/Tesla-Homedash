import QtQuick
import QtQuick.Shapes
import QtQuick.Effects
import QtGraphs
import frontend_v2

// Interactive line graph for one property's history — and every other graph in the
// app: further lines can share its axes (`extraSeries`, the Järjestelmän tila graphs).
//
//  - Data, axis bounds and point count are DATA-SOURCE-AGNOSTIC: they come from the
//    pointsData / dataMinX… / dataCount / dataLoading properties, which default to the
//    History singleton but can be bound to any source (the Trips view feeds them from
//    the Trips singleton's per-trip series). The owning view drives reloadFull() on a
//    fresh load and advanceLive() on a live tick, so the graph itself subscribes to no
//    singleton and two independent instances never share state.
//  - The visible x-window [viewMinX, viewMaxX] can be panned/zoomed; the y-axis
//    auto-fits the visible data (with a little padding) so nothing clips. The x-axis
//    is time: tick marks + labels snap to nice clock boundaries and adapt to the window
//    (times for hour-scale spans, dates for day-scale). Only faint horizontal gridlines
//    show behind the line (gridLineColor); vertical ones are off.
//
// Interaction:
//   Touch  — one finger moves the inspection line; two fingers pinch to zoom the
//            x-window and slide to pan it.
//   Mouse  — hover moves the inspection line; the wheel zooms the x-window around
//            the cursor (when wheelZoom); left-drag pans it.
//   A "Palauta" button restores the full extent of the loaded range.
Item {
    id: root

    property string unit: ""

    // How consecutive readings are connected. "step" (default): hold the previous value
    // horizontally, then jump — right for sampled / held signals (VehicleSpeed, setpoints)
    // where telemetry only sends on change and the in-between is unknown. "linear": a
    // straight point-to-point line — right for accumulators / continuous quantities
    // (Odometer, energy counters, OutsideTemp) whose value genuinely tracks ~linearly
    // between readings. Sourced per-property from config.json; GraphSeries builds the path
    // and answers valueAt() by it, and the glow / y-fit / live marker follow from those two.
    property string lineMode: "step"
    // Pin the y-axis bottom to 0 for a quantity that cannot go negative (#42), and pad
    // only the top. A fitted axis would otherwise show impossible values (a parked car
    // graphs at -1…1 km/h) and blow a 2-point battery drift up to the full plot height,
    // so a change reads as a collapse. Per property, never blanket: OutsideTemp and grid
    // power are signed. Data that dips below 0 anyway falls back to the ordinary fit
    // rather than being clipped.
    property bool zeroBased: false

    // --- Gradient glow under the line -----------------------------------------
    // A translucent area fill under the line that fades to transparent toward the plot
    // floor — the "glow" that makes the graph read as modern instead of a bare stroke.
    // Colour tracks the line (Theme.accent) by default; a host can override per graph.
    // glowOpacity is the alpha directly under the line (the fade bottoms out at 0).
    property color glowColor: root.lineColor
    property real glowOpacity: 0.35

    // --- Further lines over the same axes ---------------------------------------
    // Every graph in the app is this one. The Järjestelmän tila graphs draw several
    // lines (CPU per core, disk read / write, network down / up), the dashboard's phase
    // graph one per grid phase: the main series is the first, these the rest — each
    // { points: [Qt.point(x, y)] ascending (or a QList<QPointF> as a model hands it),
    // color, label, dashed, glow }. Joined as `lineMode` says, with no decimation: they are
    // the small rolling series; `glow` gives one the main line's glow in its own colour. Traced
    // with the main line and drawn under it, moved by its transforms and uncovered by its
    // draw-in. Inspecting puts a dot on each and lists them all in the readout. Empty for
    // every single-line graph.
    property var extraSeries: []
    // The main line's colour (the glow follows it unless set apart) and its name in
    // a multi-line readout.
    property color lineColor: Theme.accent
    property string seriesLabel: ""
    // A fixed y-range instead of the fit, for a bounded quantity (0–100 %). NaN = fit.
    property real fixedMinY: NaN
    property real fixedMaxY: NaN
    // Formats a readout value; null = two decimals and the unit.
    property var formatValue: null
    // Whether the mouse wheel zooms. Off inside a scrolling page, where the wheel
    // belongs to the page (a left-drag still pans, a pinch still zooms).
    property bool wheelZoom: true
    // The axes drawn inside the plot, for a card too small to give them room of their own
    // (the dashboard's phase graph): Qt Graphs' axes are off, so the plot takes all but the
    // plotMargin*s, and the axis lines run along its left and bottom edges with ticks across
    // them, each label just inside — a value level with its tick, right of it, a time
    // above the x-axis over its tick, in the readout's format. 0, where the axes meet, gets
    // no label, and a label that would crowd another, leave the plot or cover
    // `labelsKeepClear` (in the graph's coordinates; the paged card's dots) is left out.
    property bool axesInside: false
    property rect labelsKeepClear: Qt.rect(0, 0, 0, 0)
    // The main line's first and last readings held out to the window's edges, as a value
    // held until now. Off for sampled readings, where nothing is known before the first:
    // every line then spans its own readings, as the extra lines always do, and inspecting
    // outside them shows nothing.
    property bool holdEnds: true
    // A band along the bottom that takes no input: the inspect line, the pinch and the
    // pan start above it. The dashboard's phase graph keeps its card's swipe strip so.
    property real inputBottomInset: 0

    function formatReadout(v) {
        if (isNaN(v))
            return ""
        return root.formatValue !== null ? root.formatValue(v)
                                         : v.toFixed(2) + (root.unit ? " " + root.unit : "")
    }

    // Horizontal gridline colour. ~25% white so the lines read over the plain dark card, not
    // just where the brighter gradient sits behind them (10% is invisible on the dark areas).
    property color gridLineColor: "#40ffffff"

    // Draw-in animation: on every fresh load the line (and its fill glow) is DRAWN from left to
    // right over ~0.5 s, rather than fading in — revealFrac sweeps 0 → 1 and the line and glow
    // show up to revealX. Driven by revealAnim, which reloadFull restarts; a live tick
    // (advanceLive) deliberately does NOT restart it, so the rolling window keeps advancing
    // smoothly instead of re-drawing. 1 = fully drawn (the resting state).
    property real revealFrac: 1
    // How far the draw-in has got, in data x; Infinity once fully drawn.
    readonly property real revealX: revealFrac >= 1 ? Infinity
                                  : buildMinX + revealFrac * (buildMaxX - buildMinX)

    // Live "now" marker: when true, a pulsing dot is drawn at the latest value (the rolling
    // right edge). Hosts set it for graphs whose newest point really is "now" — the History
    // view in live mode, the rolling Charging past-hour graphs and the single-line
    // Järjestelmän tila graphs — and leave it false for static graphs (a past trip), where a
    // pulsing "now" would be misleading.
    property bool live: false

    // --- Viewport level-of-detail (LOD) decimation ----------------------------
    // The graph keeps the full series (GraphSeries' snapshot) but only ever RENDERS a
    // pixel-matched subset of it, rebuilt for the current zoom window when the data changes or
    // the window SETTLES (reloadFull / advanceLive / rebuildDecimated). This keeps zoom/pan
    // cost proportional to what's visible (~1 point per plot pixel) instead of the full
    // dataset, and naturally shows more detail as you zoom in. Panning/zooming within the
    // built window only moves the traced paths, never rebuilds them. The work is GraphSeries'
    // (core/graphseries.hh), in C++: none of it runs per point in JavaScript.

    // The x-range the path was last built for: the visible window grown by renderMarginFrac
    // each side (clamped to the full extent). The path is clamped to this, so panning
    // within the margin needs no rebuild — the margin-built path just remaps to the new axis.
    property real buildMinX: 0
    property real buildMaxX: 1

    // LOD tunables (safe to iterate on after measuring):
    //  renderMarginFrac — how far past the visible window each side is pre-built, as a fraction
    //    of the visible span. 0.5 → a half-screen pan or a ~2x zoom-out shows no empty edge
    //    before the settle rebuild catches up.
    //  settleMs — debounce after the last zoom/pan step before the detailed rebuild fires.
    //  bucketsPerPx — render density: M4 buckets per pixel of the VISIBLE plot, each keeping
    //    up to four points. 1.0 reproduces the line pixel-exactly; <= 0 disables decimation.
    //  sensitivity — multiplier on pan/zoom response. The 10" touch panel needs more
    //    travel per gesture than a mouse does; 1.0 is finger-exact (Theme.graphSensitivity).
    // Defaults come from Theme, which binds them to the Options view's settings —
    // the right values are hardware-dependent (the Pi wants a coarser density and a
    // longer settle than a desktop). An instance can still override them locally.
    property real renderMarginFrac: Theme.graphRenderMarginFrac
    property int settleMs: Theme.graphSettleMs
    property real bucketsPerPx: Theme.graphBucketsPerPx
    property real sensitivity: Theme.graphSensitivity

    // Tightest allowed zoom: the visible window can never be narrower than this (ms). A flat
    // 1-minute floor (capped at the loaded span for a shorter range) — stops zooming into
    // sub-minute empty space, independent of the range's total length. clampWidth enforces it.
    property real minZoomSpanMs: Theme.graphMinZoomSpanMs

    // The line and its glow (series.linePath / glowPath), traced by buildPaths() each time
    // the path is rebuilt — a load, a settled gesture, a live tick — in the plot pixels of
    // that moment (the bases), and seldom in between. A Shape processes its whole path on the
    // GUI thread whenever the path changes: on the dev box the glow's fill took 20–80 ms for a
    // few thousand points, the line's stroke up to 60. Re-traced on every frame of a pan, a
    // zoom or the draw-in, they would stall the whole UI (#81). Between builds a transform
    // carries each to the current axes instead: the curve renderer draws a moved or stretched
    // path without processing it again. The glow is a fill and stretches cleanly; the line
    // (with the extra lines) is re-traced alone when it stretches unevenly (lineStretchLimit).
    // The axes and plot size each path was traced in: { x0, xSpan, yTop, ySpan, w, h }; null
    // while there is no path.
    property var lineBase: null
    property var glowBase: null

    // Traced pixels → current plot pixels, from where the axes and the plot stand now.
    function transformFor(b) {
        const a = graph.plotArea
        const xSpan = xAxis.max - xAxis.min
        const ySpan = yAxis.max - yAxis.min
        if (b === null || xSpan <= 0 || ySpan <= 0 || a.width <= 0 || a.height <= 0)
            return { sx: 1, sy: 1, tx: 0, ty: 0 }
        return {
            sx: b.xSpan * a.width / (b.w * xSpan),
            tx: (b.x0 - xAxis.min) * a.width / xSpan,
            sy: b.ySpan * a.height / (b.h * ySpan),
            ty: (yAxis.max - b.yTop) * a.height / ySpan
        }
    }
    readonly property var lineTransform: transformFor(lineBase)
    readonly property var glowTransform: transformFor(glowBase)
    Scale {
        id: lineScale
        xScale: root.lineTransform.sx
        yScale: root.lineTransform.sy
    }
    Translate {
        id: lineShift
        x: root.lineTransform.tx
        y: root.lineTransform.ty
    }
    Scale {
        id: glowScale
        xScale: root.glowTransform.sx
        yScale: root.glowTransform.sy
    }
    Translate {
        id: glowShift
        x: root.glowTransform.tx
        y: root.glowTransform.ty
    }

    // The line's cosmetic stroke keeps its 2 px under a uniform scale only: the curve
    // renderer corrects it by one factor, the root of the transform's determinant, so a
    // stretch of x against y widens the segments across it by the root of the ratio
    // (vertical steps grow, flat runs thin as a pinch zooms in). Past this ratio — the
    // width off by ~14 % — the line is traced again, on the next event-loop pass, so one
    // pass of gesture steps costs one trace. A continuous pinch re-traces it every few
    // frames; a pan, the draw-in and a uniform change never do.
    readonly property real lineStretchLimit: 1.3
    onLineTransformChanged: {
        const r = lineTransform.sx / lineTransform.sy
        if (r > lineStretchLimit || r < 1 / lineStretchLimit)
            Qt.callLater(root.retraceLine)
    }

    // The plot's width up to the draw-in's sweep: the line and glow layers clip to it.
    readonly property real revealWidth: isFinite(revealX)
        ? Math.max(0, Math.min(graph.plotArea.width, timeToPixel(revealX) - graph.plotArea.x))
        : graph.plotArea.width

    // The built-in card background: the same minimalistic translucent-grey card the Trips,
    // Charging and Järjestelmän tila graph cards draw, so every graph surface shares one look.
    // Those cards set this false and supply their own (identical) card; the History view
    // keeps this built-in one.
    property bool showBackground: true

    // Card padding: the gap between the card edge and the plot area, per side — the space
    // where the card's own frame (its translucent fill + rounded border) shows around the
    // graph. These map straight to GraphsView's own margins, which default to a chunky 20px
    // all round — pure padding ON TOP OF the axis-label area (plotArea already excludes the
    // axis areas). We drive them ourselves and pair them with a transparent graph background
    // (below), so this is the ONLY inset: the graph itself adds no padding of its own and
    // blends into the card instead of floating an opaque rectangle inside it. A host that
    // overlays a title on the graph (the Trip / Charging cards) bumps plotMarginTop to
    // reserve room for it; the History view has no inner title and keeps the default.
    property real plotMarginTop: 16
    property real plotMarginBottom: 16
    property real plotMarginLeft: 16
    property real plotMarginRight: 16

    // Data source (defaults to the History singleton; the other hosts override these).
    // pointsData is a QList<QPointF> (x = epoch ms) ascending, bound from the source model
    // straight into the C++ series; the bounds fit the axes.
    property alias pointsData: series.points
    property real dataMinX: History.minX
    property real dataMaxX: History.maxX
    property real dataMinY: History.minY
    property real dataMaxY: History.maxY
    property int dataCount: History.pointCount
    property bool dataLoading: History.loading

    // Full extent of the loaded range, and the currently visible sub-window.
    property real fullMinX: 0
    property real fullMaxX: 1
    property real viewMinX: 0
    property real viewMaxX: 1

    // True while the user is panning/zooming. In live mode this suspends auto-
    // follow so a per-second tick doesn't yank the view from under them; "Palauta"
    // (viewFull) and a fresh load (resetView) clear it.
    property bool userControlled: false

    // y-fit over the visible window (recomputed when the window or data changes).
    readonly property var yFit: fitY(viewMinX, viewMaxX)
    readonly property bool yFloorAtZero: zeroBased && yFit.min >= 0
    // Padding relative to the span actually SHOWN, so a zero-based 61–63 % battery gets
    // headroom proportional to 0–63 rather than to its 2-point wiggle. A flat series
    // (zero span) gets 1.0, so a car parked all day reads as 0…1 km/h.
    readonly property real yPad: {
        const span = yFit.max - (yFloorAtZero ? 0 : yFit.min)
        return span > 0 ? span * 0.08 : 1.0
    }
    readonly property bool viewIsFull:
        Math.abs(viewMinX - fullMinX) < 1 && Math.abs(viewMaxX - fullMaxX) < 1

    // Adaptive x-axis (time) ticks over the visible window: ~5 marks snapped to nice clock
    // boundaries. The step drives BOTH the axis tick spacing (xAxis.tickInterval, set by
    // showWindow) and the label format — a day-scale step shows a date, a smaller step a
    // time — so labels can never duplicate.
    readonly property real xTickStep: niceTimeStep((viewMaxX - viewMinX) / 5)

    // Inspection state, exposed so a host can mirror the cursor elsewhere (the Trips
    // view drops a marker on the map at the inspected time). inspectTime is the epoch-ms
    // time under the cursor; only meaningful while `inspecting`.
    readonly property bool inspecting: overlay.inspecting
    readonly property real inspectTime: overlay.dataX

    Rectangle {
        anchors.fill: parent
        visible: root.showBackground
        radius: Theme.tripCardRadius
        color: Theme.tripCardBg
        border.width: 1
        border.color: Theme.tripCardBorder
    }

    // The axes inside the plot (axesInside), under the lines and their glow.
    readonly property real insideAxisY: graph.plotArea.y + graph.plotArea.height
    // ~4 values at a 1-2-2.5-5 step above the axis's 0, and the time ticks the outside
    // axis would have.
    readonly property var insideYTicks: {
        if (!root.axesInside || !(yAxis.max > yAxis.min))
            return []
        const raw = (yAxis.max - yAxis.min) / 4
        const magnitude = Math.pow(10, Math.floor(Math.log10(raw)))
        const step = [1, 2, 2.5, 5, 10].find(f => f * magnitude >= raw) * magnitude
        const ticks = []
        for (let i = Math.floor(yAxis.min / step) + 1; i * step <= yAxis.max; ++i)
            ticks.push(i * step)
        return ticks
    }
    // Written by showWindow, never bound: between its two writes a binding would see one end
    // of the old window and one of the new, and a graph turning empty (0–1) would freeze
    // the app over three million ticks from 1970 to now.
    property var insideXTicks: []
    // Whether a label at r keeps clear of the axis corner, the plot's edges and
    // labelsKeepClear (6 px round it).
    function insideLabelFits(r) {
        const a = graph.plotArea
        const k = root.labelsKeepClear
        const clearOfKeep = k.width <= 0 || r.x + r.width < k.x - 6 || r.x > k.x + k.width + 6
                            || r.y + r.height < k.y - 6 || r.y > k.y + k.height + 6
        return r.x >= a.x + 4 && r.x + r.width <= a.x + a.width - 2 && r.y >= a.y && clearOfKeep
    }

    Item {
        anchors.fill: graph
        visible: root.axesInside && root.dataCount > 0

        Rectangle {
            x: graph.plotArea.x
            y: graph.plotArea.y
            width: 1
            height: graph.plotArea.height
            color: root.gridLineColor
        }
        Rectangle {
            x: graph.plotArea.x
            y: root.insideAxisY
            width: graph.plotArea.width
            height: 1
            color: root.gridLineColor
        }

        Repeater {
            model: root.insideYTicks

            Item {
                id: yTick
                required property real modelData
                readonly property real at: Math.round(root.valueToPixel(modelData))

                Rectangle {
                    x: graph.plotArea.x - 4
                    y: yTick.at
                    width: 9
                    height: 1
                    color: root.gridLineColor
                }
                Text {
                    x: graph.plotArea.x + 11
                    y: yTick.at - height / 2
                    // Clear of the time labels along the bottom.
                    visible: y + height < root.insideAxisY - 18
                             // The top tick's may reach half its height above the plot.
                             && root.insideLabelFits(Qt.rect(x, Math.max(y, graph.plotArea.y), width, height))
                    text: root.formatReadout(yTick.modelData)
                    color: Theme.cardTitle
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                }
            }
        }

        Repeater {
            model: root.insideXTicks

            Item {
                id: xTick
                required property real modelData
                readonly property real at: Math.round(root.timeToPixel(modelData))

                Rectangle {
                    x: xTick.at
                    y: root.insideAxisY - 4
                    width: 1
                    height: 9
                    color: root.gridLineColor
                }
                Text {
                    x: xTick.at - width / 2
                    y: root.insideAxisY - height - 3
                    visible: root.insideLabelFits(Qt.rect(x, y, width, height))
                    text: root.formatTimeTick(xTick.modelData, root.xTickStep)
                    color: Theme.cardTitle
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                }
            }
        }
    }

    // Gradient glow under the line, drawn as ONE clean filled Shape rather than a QtGraphs
    // AreaSeries — the area renderer triangulates our stepped path (points share x on every
    // vertical jump) into visible diagonal streaks. glowClip is pinned to the plot area and
    // clips, so panned/zoomed content outside the window can't spill; during the draw-in it
    // ends at revealX, uncovering the glow with the line. The ShapePath traces glowPath,
    // closed down to a floor far below, filled with a vertical LinearGradient that fades to
    // transparent across the plot. Declared BEFORE the GraphsView so its gridlines and the
    // line (lineClip, after it) sit on top of the glow.
    Item {
        id: glowClip
        visible: root.dataCount > 0 && root.glowBase !== null && root.glowOpacity > 0
        x: graph.plotArea.x
        y: graph.plotArea.y
        width: root.revealWidth
        height: graph.plotArea.height
        clip: true

        Shape {
            width: graph.plotArea.width
            height: graph.plotArea.height
            preferredRendererType: Shape.CurveRenderer
            transform: [glowScale, glowShift]

            ShapePath {
                strokeWidth: 0
                strokeColor: "transparent"
                // From the plot's top to its bottom on screen, so in the path's own pixels
                // through the inverse of the transform (a change here is no re-triangulation).
                fillGradient: LinearGradient {
                    x1: 0
                    y1: -root.glowTransform.ty / root.glowTransform.sy
                    x2: 0
                    y2: (glowClip.height - root.glowTransform.ty) / root.glowTransform.sy
                    GradientStop { position: 0.0; color: Qt.rgba(root.glowColor.r, root.glowColor.g, root.glowColor.b, root.glowOpacity) }
                    GradientStop { position: 0.55; color: Qt.rgba(root.glowColor.r, root.glowColor.g, root.glowColor.b, root.glowOpacity * 0.22) }
                    GradientStop { position: 1.0; color: Qt.rgba(root.glowColor.r, root.glowColor.g, root.glowColor.b, 0.0) }
                }
                PathPolyline { path: series.glowPath }
            }
        }

        // The extra lines' glows, each as the main one in its own colour.
        Repeater {
            model: root.extraSeries.length

            Shape {
                id: extraGlow
                required property int index
                readonly property var entry: root.extraSeries[index]
                readonly property color tint: entry !== undefined ? entry.color : "transparent"
                visible: entry !== undefined && entry.glow === true
                width: graph.plotArea.width
                height: graph.plotArea.height
                preferredRendererType: Shape.CurveRenderer
                transform: [glowScale, glowShift]

                ShapePath {
                    strokeWidth: 0
                    strokeColor: "transparent"
                    fillGradient: LinearGradient {
                        x1: 0
                        y1: -root.glowTransform.ty / root.glowTransform.sy
                        x2: 0
                        y2: (glowClip.height - root.glowTransform.ty) / root.glowTransform.sy
                        GradientStop { position: 0.0; color: Qt.rgba(extraGlow.tint.r, extraGlow.tint.g, extraGlow.tint.b, root.glowOpacity) }
                        GradientStop { position: 0.55; color: Qt.rgba(extraGlow.tint.r, extraGlow.tint.g, extraGlow.tint.b, root.glowOpacity * 0.22) }
                        GradientStop { position: 1.0; color: Qt.rgba(extraGlow.tint.r, extraGlow.tint.g, extraGlow.tint.b, 0.0) }
                    }
                    PathPolyline { path: series.extraGlowPaths[extraGlow.index] ?? [] }
                }
            }
        }
    }

    GraphsView {
        id: graph
        anchors.fill: parent
        marginTop: root.plotMarginTop
        marginBottom: root.plotMarginBottom
        marginLeft: root.plotMarginLeft
        marginRight: root.plotMarginRight

        // Transparent background so the card behind the graph shows through — the
        // translucent-grey Rectangle (History's built-in one, or the host's card). Without
        // this the default theme paints an opaque rectangle over the card, which reads
        // as "the card disappeared". Beyond the two background flags only the grid is
        // styled; axis line / label colours keep the default theme. The lines set their
        // own colours.
        theme: GraphsTheme {
            backgroundVisible: false
            plotAreaBackgroundVisible: false
            // Whisper-faint horizontal gridlines (only the Y axis enables its grid, below)
            // so a value can be read off the axis without dropping the inspect line. Kept
            // very low-alpha so it adds depth without clutter; no sub-grid.
            grid.mainColor: root.gridLineColor
            grid.mainWidth: 1
        }

        axisX: ValueAxis {
            id: xAxis
            // Time axis; its range and ticks are written by showWindow(), never bound. Tick
            // MARKS sit on clock boundaries (tickInterval/tickAnchor); the labels are drawn
            // by labelDelegate, which the axis positions natively UNDER
            // each tick (no hand-placed overlay to misalign). labelFormat emits the raw
            // epoch-ms as a plain full-precision integer ("%.0f") that the delegate reparses
            // and formats as a time or date per the step — so labels never duplicate.
            // Hidden, an axis gives up its labels' room but still draws its line.
            visible: !root.axesInside
            lineVisible: !root.axesInside
            labelsVisible: true
            labelFormat: "%.0f"
            gridVisible: false     // no vertical gridlines (only the Y axis's faint horizontals)
            subGridVisible: false
            labelDelegate: Item {
                id: xLabelDelegate
                property string text   // assigned by the axis: the epoch-ms label value
                implicitWidth: xLabelText.implicitWidth
                implicitHeight: xLabelText.implicitHeight
                Text {
                    id: xLabelText
                    anchors.centerIn: parent
                    text: {
                        const ms = parseFloat(xLabelDelegate.text)
                        return isNaN(ms) ? "" : root.formatTimeTick(ms, root.xTickStep)
                    }
                    color: Theme.dataLabelTitle
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                }
            }
        }
        axisY: ValueAxis {
            id: yAxis
            min: !isNaN(root.fixedMinY) ? root.fixedMinY
                 : root.yFloorAtZero ? 0 : root.yFit.min - root.yPad
            max: !isNaN(root.fixedMaxY) ? root.fixedMaxY : root.yFit.max + root.yPad
            // Faint horizontal gridlines aligned with the value labels (colour from the
            // theme's grid.mainColor above); the X axis keeps its grid off so only
            // horizontals show. No minor gridlines.
            visible: !root.axesInside
            lineVisible: !root.axesInside
            gridVisible: !root.axesInside
            subGridVisible: false
        }
    }

    // The main line: a Shape of our own rather than a LineSeries, which Qt Graphs would
    // re-stroke on every frame the axes move. Over the GraphsView's gridlines, clipped and
    // moved like the glow. The path is the one GraphSeries builds per lineMode — "step"
    // holds each reading then jumps (telemetry only sends on change), "linear" connects
    // readings for accumulators — so straight segments draw exactly that. (A smooth spline
    // is the wrong fit: it turns a flat, held value into a wobble.) The cap and join are a
    // LineSeries' defaults. The extra lines are Shapes beneath it, styled the same.
    Item {
        id: lineClip
        visible: root.dataCount > 0 && root.lineBase !== null
        x: graph.plotArea.x
        y: graph.plotArea.y
        width: root.revealWidth
        height: graph.plotArea.height
        clip: true

        Repeater {
            model: root.extraSeries.length

            Shape {
                id: extraLine
                required property int index
                readonly property var entry: root.extraSeries[index]
                width: graph.plotArea.width
                height: graph.plotArea.height
                preferredRendererType: Shape.CurveRenderer
                transform: [lineScale, lineShift]

                ShapePath {
                    strokeColor: extraLine.entry !== undefined ? extraLine.entry.color : "transparent"
                    strokeWidth: 2
                    cosmeticStroke: true
                    strokeStyle: extraLine.entry !== undefined && extraLine.entry.dashed
                                 ? ShapePath.DashLine : ShapePath.SolidLine
                    dashPattern: [2, 1.5]
                    fillColor: "transparent"
                    capStyle: ShapePath.SquareCap
                    joinStyle: ShapePath.BevelJoin
                    PathPolyline { path: series.extraPaths[extraLine.index] ?? [] }
                }
            }
        }

        Shape {
            width: graph.plotArea.width
            height: graph.plotArea.height
            preferredRendererType: Shape.CurveRenderer
            transform: [lineScale, lineShift]

            ShapePath {
                strokeColor: root.lineColor
                strokeWidth: 2
                cosmeticStroke: true
                fillColor: "transparent"
                capStyle: ShapePath.SquareCap
                joinStyle: ShapePath.BevelJoin
                PathPolyline { path: series.linePath }
            }
        }
    }

    GraphSeries {
        id: series
        points: History.points
        lineMode: root.lineMode
        holdEnds: root.holdEnds
        extraPoints: root.extraSeries.map(entry => entry.points)
    }

    // A fresh load: reset the view to the full extent and rebuild the line. The
    // owning view calls this when its data source signals new data (History.onHistoryReady
    // / Trips.onSeriesReady).
    function reloadFull() {
        root.resetView()
        series.snapshot()
        root.revealFrac = 0   // build the left-edge prefix first, then sweep the draw-in
        root.rebuildDecimated()
        revealAnim.restart()
    }

    // The draw-in: sweeps revealFrac 0 → 1 so the line traces in from the left over ~0.5 s.
    // restart() re-fires it from the start on each fresh load.
    NumberAnimation {
        id: revealAnim
        target: root
        property: "revealFrac"
        from: 0.0
        to: 1.0
        duration: 500
        easing.type: Easing.InOutQuad
    }
    // Debounce for the detailed LOD rebuild. A zoom/pan step restarts it (via setView); when
    // the user pauses, it fires one rebuildDecimated() for the settled window. During the
    // gesture the margin-built path just remaps to the new axis, so no per-frame re-stepping.
    Timer {
        id: settleTimer
        interval: root.settleMs
        repeat: false
        onTriggered: root.rebuildDecimated()
    }
    // A layout change (initial size, resize, or the y-axis label column widening as values
    // grow) changes plotArea and thus the target bucket density — refresh detail once it
    // settles. Debounced so a resize drag or per-frame label jitter doesn't thrash.
    Connections {
        target: graph
        function onPlotAreaChanged() { if (root.dataCount > 0) settleTimer.restart() }
    }
    // A live window advanced one tick: redraw and follow "now" unless the user is
    // inspecting (then keep their window; the bounds still update so panning stays
    // clamped to the rolled data). Never resetView here — that would clobber the
    // user's zoom every tick. Called by the rolling hosts: History's live mode, the
    // Charging past-hour graphs and the Järjestelmän tila graphs.
    function advanceLive() {
        root.fullMinX = root.dataMinX
        root.fullMaxX = root.dataMaxX
        if (!root.userControlled)
            root.showWindow(root.dataMinX, root.dataMaxX)
        // Re-snapshot: the live roller appended/dropped points in pointsData. advanceLive moves
        // the window with showWindow, not setView, so it never trips the settle debounce; stop
        // any pending settle since this rebuild supersedes it.
        series.snapshot()
        settleTimer.stop()
        root.rebuildDecimated()
    }
    Component.onCompleted: {
        showWindow(viewMinX, viewMaxX)
        if (root.dataCount > 0) { resetView(); series.snapshot(); revealFrac = 0; rebuildDecimated(); revealAnim.restart() }
    }

    // Interactive overlay: pointer handlers for inspect + pan/zoom. Sized to the
    // GraphsView so handler positions share the plotArea coordinate space (the input
    // inset only shortens it, from the bottom).
    Item {
        id: overlay
        anchors.fill: graph
        anchors.bottomMargin: root.inputBottomInset

        readonly property bool inspecting:
            root.dataCount > 0 && !pinch.active && !mousePan.active
            && (hoverH.hovered || touchH.active)
        readonly property real cursorX:
            touchH.active ? touchH.point.position.x : hoverH.point.position.x
        readonly property real clampedX: root.clampToPlot(cursorX)
        readonly property real dataX: root.pixelToTime(clampedX)
        readonly property real dataY: root.valueAt(dataX)
        // Pixel y of the inspected value (overlay coords = graph coords) — so the highlight dot
        // lands exactly on the line.
        readonly property real dataYPixel: root.valueToPixel(dataY)

        // Mouse hover → inspect.
        HoverHandler { id: hoverH }

        // One-finger touch → inspect.
        PointHandler {
            id: touchH
            acceptedDevices: PointerDevice.TouchScreen
        }

        // Two-finger touch → pinch-zoom + pan the x-window. target:null so we
        // drive the view ourselves from the gesture: zoom around the point under the
        // starting centroid, pan as the centroid moves (applyPinch). This is the
        // ONLY pan on a touchscreen — one finger inspects.
        PinchHandler {
            id: pinch
            target: null
            property real startMinX: 0
            property real startMaxX: 0
            property real startFocalT: 0
            property real startFrac: 0

            onActiveChanged: {
                if (active) {
                    startMinX = root.viewMinX
                    startMaxX = root.viewMaxX
                    const a = graph.plotArea
                    const x = root.clampToPlot(centroid.position.x)
                    startFocalT = root.pixelToTime(x)
                    startFrac = a.width > 0 ? (x - a.x) / a.width : 0
                } else {
                    // Gesture ended: refresh detail for the final window now, don't wait out the debounce.
                    settleTimer.stop()
                    root.rebuildDecimated()
                }
            }
            onActiveScaleChanged: root.applyPinch(pinch)
            onActiveTranslationChanged: if (pinch.active) root.applyPinch(pinch)
            onCentroidChanged: if (pinch.active) root.applyPinch(pinch)
        }

        // Mouse wheel → zoom the x-window around the cursor.
        WheelHandler {
            id: wheelH
            target: null
            enabled: root.wheelZoom
            acceptedDevices: PointerDevice.Mouse
            onWheel: (event) => {
                const step = 1 + 0.2 * root.sensitivity
                const factor = event.angleDelta.y > 0 ? (1 / step) : step
                root.zoomAround(wheelH.point.position.x, factor)
            }
        }

        // Mouse left-drag → pan the x-window (content follows the cursor).
        DragHandler {
            id: mousePan
            target: null
            acceptedDevices: PointerDevice.Mouse
            acceptedButtons: Qt.LeftButton
            property real lastTx: 0
            onActiveChanged: {
                if (active) {
                    lastTx = 0
                } else {
                    // Gesture ended: refresh detail for the final window now, don't wait out the debounce.
                    settleTimer.stop()
                    root.rebuildDecimated()
                }
            }
            onActiveTranslationChanged: {
                const dx = activeTranslation.x - lastTx
                lastTx = activeTranslation.x
                root.panByPixels(dx * root.sensitivity)
            }
        }

        // Vertical inspect cursor.
        Rectangle {
            visible: overlay.inspecting
            width: 2
            color: "#ffffff"
            x: overlay.clampedX - width / 2
            y: graph.plotArea.y
            height: graph.plotArea.height
        }

        // Highlight where the inspect line meets the graph line: a soft accent halo behind a
        // crisp white dot ringed in the accent colour, tying it to the line + glow.
        Rectangle {
            visible: overlay.inspecting && !isNaN(overlay.dataY)
            width: 22
            height: 22
            radius: width / 2
            color: Qt.rgba(root.glowColor.r, root.glowColor.g, root.glowColor.b, 0.30)
            x: overlay.clampedX - width / 2
            y: overlay.dataYPixel - height / 2
        }
        Rectangle {
            visible: overlay.inspecting && !isNaN(overlay.dataY)
            width: 12
            height: 12
            radius: width / 2
            color: "#ffffff"
            border.width: 2
            border.color: root.glowColor
            x: overlay.clampedX - width / 2
            y: overlay.dataYPixel - height / 2
        }

        // The same highlight on each extra line, in its own colour.
        Repeater {
            model: root.extraSeries.length

            Item {
                required property int index
                readonly property var entry: root.extraSeries[index]
                readonly property real value: overlay.inspecting && entry !== undefined
                                              ? root.extraValueAt(index, overlay.dataX) : NaN

                visible: !isNaN(value)
                x: overlay.clampedX
                y: isNaN(value) ? 0 : root.valueToPixel(value)

                Rectangle {
                    anchors.centerIn: parent
                    width: 22
                    height: 22
                    radius: width / 2
                    color: entry !== undefined ? Qt.rgba(entry.color.r, entry.color.g, entry.color.b, 0.30)
                                               : "transparent"
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 12
                    height: 12
                    radius: width / 2
                    color: "#ffffff"
                    border.width: 2
                    border.color: entry !== undefined ? entry.color : "transparent"
                }
            }
        }

        // Live "now" marker: a solid accent core with a slow radar-style pulse ring, at the
        // latest value (the rolling right edge). Shown only when the host marks the graph live
        // AND "now" is inside the visible window (hidden once the user pans back into history).
        // Independent of `inspecting`, so it keeps pulsing whether or not the cursor is down.
        Item {
            id: liveDot
            readonly property real liveT: root.dataMaxX
            readonly property real liveV: root.valueAt(root.dataMaxX)
            visible: root.live && root.dataCount > 0 && !isNaN(liveV)
                     && liveT >= root.viewMinX && liveT <= root.viewMaxX
            x: root.timeToPixel(liveT)
            y: root.valueToPixel(liveV)

            // Expanding + fading pulse ring, looped while the marker is visible.
            Rectangle {
                id: livePulse
                anchors.centerIn: parent
                width: 12
                height: 12
                radius: width / 2
                color: root.glowColor
                SequentialAnimation {
                    running: liveDot.visible
                    loops: Animation.Infinite
                    ParallelAnimation {
                        NumberAnimation { target: livePulse; property: "scale"; from: 1.0; to: 3.2; duration: 1500; easing.type: Easing.OutQuad }
                        NumberAnimation { target: livePulse; property: "opacity"; from: 0.5; to: 0.0; duration: 1500; easing.type: Easing.OutQuad }
                    }
                }
            }
            // Solid core dot with a white ring (accent-filled, so it reads as the live point
            // distinct from the white-filled inspect dot).
            Rectangle {
                anchors.centerIn: parent
                width: 11
                height: 11
                radius: width / 2
                color: root.glowColor
                border.width: 2
                border.color: "#ffffff"
            }
        }

        // Inspect readout: time at the cursor + held value, in a "liquid glass" pill matching
        // the notification pill (GlassPanel + a floating drop shadow). It has no frost: what
        // lies behind it is the graph, an ancestor, whose capture would hold the readout too.
        // Without a `frost` GlassPanel is the glass alone — dark translucent tint, bright white
        // rim, specular highlight — which reads cleanly over the dark card.
        RectangularShadow {
            anchors.fill: readout
            visible: readout.visible
            radius: readout.radius
            blur: 24
            spread: 0
            offset: Qt.vector2d(0, 6)
            color: Theme.notificationShadow
        }

        GlassPanel {
            id: readout
            visible: overlay.inspecting && !isNaN(overlay.dataY)
            radius: Theme.notificationRadius
            width: readoutCol.implicitWidth + 28
            height: readoutCol.implicitHeight + 20
            x: Math.min(overlay.clampedX + 12,
                        graph.plotArea.x + graph.plotArea.width - width)
            y: graph.plotArea.y + 6

            Column {
                id: readoutCol
                anchors.centerIn: parent
                spacing: 2

                Text {
                    text: isNaN(overlay.dataX) ? ""
                          : Qt.formatDateTime(new Date(overlay.dataX), "dd.MM HH:mm:ss")
                    color: Theme.dataLabelTitle
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                }
                Text {
                    visible: root.extraSeries.length === 0
                    text: root.formatReadout(overlay.dataY)
                    color: Theme.notificationText
                    font.family: Theme.fontFamily
                    font.pixelSize: 16
                    font.bold: true
                }

                // Several lines: one row each, its colour beside its name and value.
                Repeater {
                    model: root.extraSeries.length > 0 ? root.extraSeries.length + 1 : 0

                    Row {
                        id: readoutRow

                        required property int index
                        readonly property var entry: index > 0 ? root.extraSeries[index - 1] : null
                        readonly property real value: index === 0 ? overlay.dataY
                            : entry !== undefined && entry !== null
                              ? root.extraValueAt(index - 1, overlay.dataX) : NaN

                        spacing: 6

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 8
                            height: 8
                            radius: 4
                            color: readoutRow.index === 0 ? root.lineColor
                                 : readoutRow.entry !== undefined && readoutRow.entry !== null
                                   ? readoutRow.entry.color : "transparent"
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: readoutRow.index === 0 ? root.seriesLabel
                                : readoutRow.entry !== undefined && readoutRow.entry !== null
                                  ? readoutRow.entry.label : ""
                            color: Theme.dataLabelTitle
                            font.family: Theme.fontFamily
                            font.pixelSize: 13
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: isNaN(readoutRow.value) ? "—" : root.formatReadout(readoutRow.value)
                            color: Theme.notificationText
                            font.family: Theme.fontFamily
                            font.pixelSize: 14
                            font.bold: true
                        }
                    }
                }
            }
        }
    }

    // Restore the full extent of the loaded range. Declared after the overlay so
    // its tap is not intercepted by the overlay's handlers.
    TextButton {
        visible: !root.viewIsFull && root.dataCount > 0
        anchors.right: graph.right
        anchors.top: graph.top
        anchors.margins: 18
        label: qsTr("Palauta")
        onClicked: root.viewFull()
    }

    // Placeholder while empty: distinguishes "loading" from "no stored history".
    Text {
        anchors.centerIn: graph
        visible: root.dataCount === 0
        text: root.dataLoading ? "Ladataan…" : "Ei dataa"
        color: Theme.viewLabel
        font.family: Theme.fontFamily
        font.pixelSize: 20
    }

    // --- View management ------------------------------------------------------
    // The one writer of the visible window and of the x-axis showing it. Qt Graphs
    // re-measures an axis on every write to it, walking from tickAnchor to min one
    // tickInterval at a time (AxisRenderer::updateAxisMeasurements in Qt 6.12). Bound one
    // by one, the four values would meet half-updated: a graph's first load would move min
    // from the 1970 placeholder window to now while the step was still 1 s — 1.8 billion
    // steps, seconds of frozen UI (#81). Written here in this order, every walk is short:
    // a step wider than any jump first, then the anchor (local midnight, so ticks land on
    // round clock times) and the range, then the real step, within a day of its anchor.
    function showWindow(min, max) {
        viewMinX = min
        viewMaxX = max
        xAxis.tickInterval = 1e13   // ~300 years
        xAxis.tickAnchor = localMidnight(min)
        xAxis.min = min
        xAxis.max = max
        xAxis.tickInterval = root.xTickStep
        xLabelsStale = true
        insideXTicks = root.axesInside && max > min ? timeTicks(min, max, root.xTickStep) : []
    }

    // The same measurement offsets the x labels from the first tick, scaled by the tick
    // spacing in pixels — and Qt Graphs takes that spacing from its last polish, not from
    // the values just written. After a change of span every label lands outside the axis
    // and is hidden (after a load the old spacing was the empty 0–1 window's, a million px
    // a tick), and stays so until the axis is measured again. So once the polish that
    // follows showWindow has run, the axis is measured again, with that polish's spacing.
    property bool xLabelsStale: false
    Connections {
        target: root.Window.window
        enabled: root.xLabelsStale
        function onAfterAnimating() {
            root.xLabelsStale = false
            const step = xAxis.tickInterval
            xAxis.tickInterval = 2 * step
            xAxis.tickInterval = step
        }
    }
    function resetView() {
        root.userControlled = false
        fullMinX = root.dataMinX
        fullMaxX = root.dataMaxX
        showWindow(root.dataMinX, root.dataMaxX)
    }
    function viewFull() {
        // "Palauta" re-engages live auto-follow.
        root.userControlled = false
        showWindow(fullMinX, fullMaxX)
        // Programmatic view change: rebuild detail immediately (the series is already snapshotted).
        settleTimer.stop()
        root.rebuildDecimated()
    }
    function clampWidth(w) {
        const fullSpan = fullMaxX - fullMinX
        // Floor the zoom at minZoomSpanMs (1 min), but never below the loaded span itself
        // (a range shorter than a minute can still be viewed whole).
        const minSpan = Math.min(fullSpan, root.minZoomSpanMs)
        return Math.max(minSpan, Math.min(w, fullSpan))
    }
    function setView(newMin, newMax) {
        // The single funnel for every gesture (zoomAround / panByPixels / applyPinch). Arm the
        // settle debounce here so the detailed LOD rebuild fires once the user pauses; during
        // the gesture the margin-built path just remaps to the new axis window. Programmatic
        // view changes (resetView / viewFull / advanceLive) call showWindow directly, bypassing
        // this, and rebuild immediately instead.
        settleTimer.restart()
        const fullSpan = fullMaxX - fullMinX
        const width = newMax - newMin
        if (width >= fullSpan) { showWindow(fullMinX, fullMaxX); return }
        if (newMin < fullMinX) { newMin = fullMinX; newMax = newMin + width }
        if (newMax > fullMaxX) { newMax = fullMaxX; newMin = newMax - width }
        showWindow(newMin, newMax)
    }
    function zoomAround(focalPx, factor) {
        root.userControlled = true
        const a = graph.plotArea
        if (a.width <= 0) return
        const oldWidth = viewMaxX - viewMinX
        if (oldWidth <= 0) return
        const focalT = pixelToTime(clampToPlot(focalPx))
        const newWidth = clampWidth(oldWidth * factor)
        const frac = (focalT - viewMinX) / oldWidth
        const newMin = focalT - frac * newWidth
        setView(newMin, newMin + newWidth)
    }
    function panByPixels(dxPixels) {
        root.userControlled = true
        const a = graph.plotArea
        if (a.width <= 0) return
        const span = viewMaxX - viewMinX
        // Dragging right shows earlier data, so the content follows the cursor.
        const dt = -dxPixels / a.width * span
        setView(viewMinX + dt, viewMaxX + dt)
    }
    function applyPinch(p) {
        if (!p.active) return
        root.userControlled = true
        const a = graph.plotArea
        if (a.width <= 0) return
        const startWidth = p.startMaxX - p.startMinX
        // Sensitivity exponentiates the gesture's own scale and multiplies the centroid's
        // travel, so 1.0 is exactly the finger-follows-the-data behaviour (the point under
        // the fingers stays under them) and higher values zoom further per pinch and pan
        // further per stroke. Scaling only the zoom would leave the touchscreen's one pan at
        // 1:1 whatever the setting says.
        const newWidth = clampWidth(startWidth / Math.pow(p.activeScale, root.sensitivity))
        const curFrac = (clampToPlot(p.centroid.position.x) - a.x) / a.width
        const panFrac = p.startFrac + (curFrac - p.startFrac) * root.sensitivity
        const newMin = p.startFocalT - panFrac * newWidth
        setView(newMin, newMin + newWidth)
    }

    // --- Viewport LOD decimation ----------------------------------------------
    // The one place the path and the line's geometry are regenerated: decimate the series
    // to the current window (grown by the render margin), build the path through it, and
    // trace the paths. Called immediately on programmatic view changes (load, live tick,
    // viewFull) and after a gesture settles (settleTimer) or ends. The y-fit follows the
    // rebuild (series.revision) before the paths are traced, so they are traced in the
    // axes they will be shown in.
    function rebuildDecimated() {
        const span = Math.max(0, root.viewMaxX - root.viewMinX)
        const margin = span * root.renderMarginFrac
        root.buildMinX = Math.max(root.fullMinX, root.viewMinX - margin)
        root.buildMaxX = Math.min(root.fullMaxX, root.viewMaxX + margin)
        series.rebuild(root.buildMinX, root.buildMaxX, root.viewMaxX - root.viewMinX,
                       graph.plotArea.width, root.bucketsPerPx)
        root.buildPaths()
    }

    // The axes and plot size as they stand: what a path traced now is traced in.
    function currentBase() {
        const a = graph.plotArea
        return { x0: xAxis.min, xSpan: xAxis.max - xAxis.min, yTop: yAxis.max,
                 ySpan: yAxis.max - yAxis.min, w: a.width, h: a.height }
    }

    // Both paths, the extra lines with the line.
    function buildPaths() {
        const b = currentBase()
        root.lineBase = root.glowBase =
            series.trace(b.x0, b.xSpan, b.yTop, b.ySpan, b.w, b.h, true) ? b : null
    }

    // The line alone (with the extra lines), when the axes have stretched it unevenly
    // (lineStretchLimit).
    function retraceLine() {
        const b = currentBase()
        root.lineBase = series.trace(b.x0, b.xSpan, b.yTop, b.ySpan, b.w, b.h, false) ? b : null
    }

    // The lookups below are C++ invokables, which register no binding dependency; reading
    // series.revision makes a binding that calls them re-evaluate when what they answer
    // from changes.

    // Value at x for the inspect readout and the live marker, consistent with the line:
    // held from the last reading ("step") or interpolated ("linear").
    function valueAt(dx) {
        const revision = series.revision
        return series.valueAt(dx)
    }

    // Extra line `line` interpolated at x.
    function extraValueAt(line, dx) {
        const revision = series.revision
        return series.extraValueAt(line, dx)
    }

    // Min/max y over a time window, held edge values and extra lines included, so the line
    // stays inside the re-fitted y-axis; the data's bounds when the window holds none.
    function fitY(tMin, tMax) {
        const revision = series.revision
        const f = series.fitY(tMin, tMax, root.dataMinY, root.dataMaxY)
        return { min: f.x, max: f.y }
    }

    // --- Pixel <-> data mapping (GraphsView has no built-in conversion) -------
    function clampToPlot(px) {
        const a = graph.plotArea
        return Math.max(a.x, Math.min(px, a.x + a.width))
    }
    function pixelToTime(px) {
        const a = graph.plotArea
        if (a.width <= 0)
            return xAxis.min
        return xAxis.min + (px - a.x) / a.width * (xAxis.max - xAxis.min)
    }
    // Forward maps (data → plot pixels), the inverse of pixelToTime, using the same axis
    // range the line is drawn with. Shared by the inspect highlight dot and the live marker.
    function timeToPixel(t) {
        const a = graph.plotArea
        const span = xAxis.max - xAxis.min
        return span <= 0 ? a.x : a.x + (t - xAxis.min) / span * a.width
    }
    function valueToPixel(v) {
        const a = graph.plotArea
        const span = yAxis.max - yAxis.min
        return span <= 0 ? a.y : a.y + (yAxis.max - v) / span * a.height
    }

    // --- Adaptive x-axis time ticks -------------------------------------------
    // Smallest "nice" clock step (ms) >= raw, from 1s up to ~4 weeks, so a ~5-tick target
    // lands on round times/dates instead of arbitrary epoch values.
    function niceTimeStep(raw) {
        const steps = [1000, 2000, 5000, 10000, 15000, 30000,           // seconds
                       60000, 120000, 300000, 600000, 900000, 1800000,  // minutes
                       3600000, 7200000, 10800000, 21600000, 43200000,  // hours
                       86400000, 172800000, 604800000, 1209600000, 2419200000]  // days
        for (let i = 0; i < steps.length; ++i)
            if (steps[i] >= raw)
                return steps[i]
        return steps[steps.length - 1]
    }
    // Epoch-ms of the local-time midnight at or before t — the tick anchor, so ticks fall
    // on round clock boundaries in the display timezone. (Day-scale ticks step by a fixed
    // 24h from here, so they can drift an hour across a DST change; harmless for a date label.)
    function localMidnight(t) {
        const d = new Date(t)
        d.setHours(0, 0, 0, 0)
        return d.getTime()
    }
    // The clock boundaries `step` apart within [min, max].
    function timeTicks(min, max, step) {
        const anchor = localMidnight(min)
        const ticks = []
        for (let t = anchor + Math.ceil((min - anchor) / step) * step; t <= max; t += step)
            ticks.push(t)
        return ticks
    }
    // Label for one tick, chosen by the step: day-scale steps read as a date, minute/hour
    // steps as a time, second steps as a time with seconds. Format follows the step, so
    // adjacent labels are always distinct.
    function formatTimeTick(t, step) {
        const d = new Date(t)
        if (step >= 86400000)
            return Qt.formatDateTime(d, "dd.MM")
        if (step >= 60000)
            return Qt.formatDateTime(d, "HH:mm")
        return Qt.formatDateTime(d, "HH:mm:ss")
    }
}
