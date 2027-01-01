import QtQuick
import QtQuick.Shapes
import QtQuick.Timeline
import QtQuick3D
import frontend_v2
import "piglet"

// The car on a turntable over a glossy floor: `yaw` turns it, the camera looks down on it
// from `pitch`. Driving (`drive`), the floor gives way to a road running past the car. The
// model is whatever `source` names — the balsam output scripts/import-car-model.sh writes
// (CLAUDE.md beside this file) — so nothing here knows its scale or origin: once it has
// loaded, its bounds are measured, it is scaled and centred to a fixed size, and the camera
// backs off far enough to keep it in frame at any yaw. Its studio, its reflection's shader
// and the road's come from the app's resources.
Item {
    id: root

    property url source
    property bool parked: false
    // Degrees about the car's vertical axis; 0 is the front three-quarter view.
    property real yaw: 0
    // Degrees the camera looks down from the horizon, within minPitch–maxPitch.
    readonly property real homePitch: 20
    readonly property real minPitch: 2
    readonly property real maxPitch: 40
    property real pitch: homePitch
    // How many times nearer than its rest distance the camera stands: above 1 zoomed in, below
    // it out. Camera and pivot come in together, so the picture grows about the car, and the
    // roads' fades and the weather's box keep their place on screen.
    property real zoom: 1

    // 0 parked, 1 driving: the camera pulled back and aimed down the road ahead, the floor's
    // pool and reflection gone and the road in their place. The pose that goes with it —
    // yaw at driveYaw, pitch at drivePitch — is the caller's to set, as CarCard animates both.
    property real drive: 0
    // Where the car is, which puts it on the map's roads; until they are there, the plain road
    // runs back past it at roadSpeed, metres a second, negative while reversing. In R the car is
    // where the maps show it, not driven along a road (RoadGeometry.reversing): the gear's, as
    // roadSpeed drops to 0 when the telemetry stops.
    property CarMotion motion
    property real roadSpeed: 0
    property bool reversing: false
    // Whether the plain road and the weather may move; still, they render nothing.
    property bool live: false
    // Whether the view is being turned or zoomed: the car is then drawn in less detail (`camera`).
    property bool turning: false
    // Which doors and lids stand open. Each swings as the model animates it; a model without
    // its animation keeps it shut.
    property bool driverDoorOpen: false
    property bool passengerDoorOpen: false
    property bool rearLeftDoorOpen: false
    property bool rearRightDoorOpen: false
    property bool frunkOpen: false
    property bool trunkOpen: false
    property bool chargePortOpen: false
    // How far each window is down, 0 shut to 1 all the way, as the model's Window_*_Down plays it.
    property real windowFL: 0
    property real windowFR: 0
    property real windowRL: 0
    property real windowRR: 0
    // The home charger (CarModel.chargerSource): its place by the car is in the model's own
    // coordinates, so it is loaded beside the car under the same scale and centring, never fitted
    // on its own. Shown while `chargerShown`, the camera taking it in as `home` comes to 1.
    property url chargerSource
    // The car's surface alone (CarModel.maskSource), for the car to hide parts of Nasu.
    property url maskSource
    // Whether someone sits in the driver's seat.
    property bool driverSeated: false
    property bool chargerShown: false
    // A cable in the car: the port opens, and with the charger shown its plug then goes in.
    property bool cableConnected: false
    // The car taking charge: with the charger shown and its plug in, pulses run along its cable.
    property bool charging: false
    // Whether cableConnected is the car's report: the first one heard is shown as it is, not played.
    property bool cableKnown: true
    // The charger's lamp, a warm glow on the glass of the car's roof (`lampGlow`), and what the light on
    // its front shows, transparent while dark: the bolt itself, a pixel or two at rest, and a pool of
    // it on the floor round the pole's foot.
    property bool chargerLampOn: false
    property color chargerLight: "transparent"
    Behavior on chargerLight {
        enabled: root.live
        ColorAnimation { duration: Theme.carChargerLightDuration }
    }
    // Which of its exterior lights are on, each the model's own lamps (`lampLight`). Both turn
    // signals are the hazards. The rear running lights stay on under the brake lights. The car
    // streams nothing of its low beams, so nothing sets them but a review (CLAUDE.md, *The lights*).
    property bool drl: true
    property bool runningLights: true
    property bool lowBeams: false
    property bool highBeams: false
    property bool braking: false
    property bool turnLeft: false
    property bool turnRight: false
    // How far the front wheels are turned on the road, degrees between them, left positive: not the
    // angle at the steering wheel. The car streams neither, so nothing sets it but a review.
    property real steeringAngle: 0
    // The model's named points, where the card's controls attach (CarCallouts.qml).
    readonly property CarPoint frunkPoint: CarPoint { name: "Frunk" }
    readonly property CarPoint trunkPoint: CarPoint { name: "Trunk" }
    readonly property CarPoint chargePortPoint: CarPoint { name: "ChargePort" }
    readonly property CarPoint lockPoint: CarPoint { name: "Lock" }
    // The weather round the car (CarWeather.qml): what falls, the wind, the floor wet or under
    // snow, fog and lightning.
    required property CarWeather weather

    // The weather's floor and air as shown, 0–1, eased with what falls (`Fade`, below): the floor
    // wet, under snow, and the fog.
    readonly property real wet: wetFade.shown
    readonly property real snowCover: snowCoverFade.shown
    readonly property real fog: fogFade.shown
    readonly property color hazeColor: "#8a939b"

    // Where the car is and how it is turned in the camera's frame, which trails it on the map's
    // roads; nothing while parked or on the plain road, which is drawn in the car's own frame.
    // Numbers, as everything read at each step here is: a vector or matrix read from an object leaves
    // a listener on it until the garbage collector runs (../../CLAUDE.md, *QML ↔ C++ traps*).
    readonly property real carX: mapRoads.carX * drive * mapRoad.shown
    readonly property real carZ: mapRoads.carZ * drive * mapRoad.shown
    readonly property real carTurn: mapRoads.carTurn * drive * mapRoad.shown

    // Seen driving as in Tesla's own view: from straight behind and above, the nose away
    // from the camera, looking driveAhead metres in front of the car from driveZoom times the
    // turntable's distance — pulled well back, so the roads round the car show.
    // The roads' fades (road.frag, maproad.frag) were fitted at fadeZoom; a picture taken from
    // farther, with the point looked at farther ahead in step, is the same picture larger, so
    // the fades take the ratio (`reachScale`). A change of drivePitch needs them fitted again.
    readonly property real driveYaw: 180 - frontQuarter
    readonly property real drivePitch: 30
    readonly property real driveZoom: 3.4
    readonly property real driveAhead: 4.0
    readonly property real fadeZoom: 2.1

    readonly property bool ready: framing.measured
    readonly property bool failed: loader.status === Loader3D.Error

    // The model's nose faces +Z (glTF's convention); yaw 0 turns it this far, so the
    // driver's side and the front face the camera. It and homePitch were set by the user
    // against the Tesla app's view of the car.
    readonly property real frontQuarter: -40

    // The floor's height in the scene, under the wheels: the car is centred on the origin.
    readonly property real floorY: -framing.size.y * framing.scale / 2

    // The point the camera turns about, on the axis away from it: the car's centre parked,
    // driveAhead in front of it driving; and the camera's distance from it, in the turntable's
    // fitted distances. Both scaled by the zoom.
    readonly property real pivotZ: -driveAhead * drive / zoom
    // Leave floor space for the toy at rest. The driving camera keeps its own fit.
    property real floorMargin: parked ? 0.13 : 0
    Behavior on floorMargin {
        enabled: root.live && root.ready
        NumberAnimation { duration: Theme.carDriveDuration; easing.type: Easing.InOutCubic }
    }
    readonly property real distanceScale: (1 + floorMargin + (driveZoom - 1) * drive) / zoom

    // Where a point at height `y` under the car's centre is on screen, as a fraction of the
    // height down from the top, for the camera `distance` from its pivot looking down
    // `pitchDeg`, the pivot `back` in front of the point. Worked out here rather than asked of
    // the view, which answers from the camera's transform of the moment and can be a step
    // behind a pitch just set.
    function screenFraction(y, pitchDeg, distance, back) {
        const p = pitchDeg * Math.PI / 180
        const depth = distance - y * Math.sin(p) - back * Math.cos(p)
        const up = y * Math.cos(p) - back * Math.sin(p)
        const halfHeight = Math.tan(camera.fieldOfView / 2 * Math.PI / 180) * depth
        return 0.5 - 0.5 * up / Math.max(1e-6, halfHeight)
    }

    // Whether the named points are followed: only while a control on one is in sight.
    property bool pointsFollowed: true

    // One of the model's named points, followed as the car and the camera move. Nothing is
    // worked out while both stand still, nor while no control shows, driving or being turned: it
    // takes some twenty projections at each step, and every one leaves listeners behind on the
    // transforms it read (../../CLAUDE.md, *QML ↔ C++ traps*).
    component CarPoint: QtObject {
        // As in the model, without its POI_.
        required property string name
        readonly property Node node: root.pointsFollowed && root.drive < 1 ? framing.points[name]?.node ?? null : null
        // In this view's pixels, z its distance past the camera's near plane, negative behind it:
        // where it is, and where it stands with its lid shut and open.
        readonly property vector3d at: project(node?.scenePosition)
        readonly property vector3d shutAt: node ? project(framing.points[name].shut, loader.sceneTransform) : project()
        readonly property vector3d openAt: node ? project(framing.points[name].open, loader.sceneTransform) : project()
        function project(place, carTransform) {
            return place ? root.toView(place, carTransform, camera.sceneTransform, view.width, view.height)
                         : Qt.vector3d(0, 0, -1)
        }
        readonly property bool facing: node !== null
                && root.faces(node.scenePosition, camera.scenePosition, loader.sceneTransform)
    }

    // View3D's own projection of a point, in the scene or, given the car's transform, in the
    // model. A method registers no dependency, so what moves its answer is handed in, for the
    // calling binding to read.
    function toView(point, carTransform, cameraTransform, width, height) {
        return view.mapFrom3DScene(carTransform ? loader.mapPositionToScene(point) : point)
    }

    // Whether a point on one of the car's flanks is turned toward the camera at `eye`: on the
    // far one the car itself hides it. One along the car's middle always is.
    function faces(point, eye, carTransform) {
        const p = loader.mapPositionFromScene(point)
        const toEye = loader.mapPositionFromScene(eye).minus(p)
        const side = p.x - framing.center.x
        return Math.abs(side) < framing.size.x / 10 || Math.sign(side) * toEye.x > 0.05 * toEye.length()
    }

    // The car's outline as seen, shut, for what should keep off it: points in this view's pixels
    // whose hull is about the car's upper edge.
    function outline() {
        return framing.corners.map(corner => view.mapFrom3DScene(loader.mapPositionToScene(corner)))
    }

    // Where the charger's box and the zappi stand on this view, for the controls to keep off: not its
    // pole or lamp, which a label may cross. Empty while the charger is not all there. A binding on
    // it follows the camera, by toView(): `home` is 1 before its last step out is taken, a long one
    // where frames are slow, and the box as seen from there is somewhere else. And the turn, by each
    // part's own `sceneTransform`: the car's changes first, while the parts still have their old one.
    function chargerRect() {
        if (home < 1 || !homeFrame.known)
            return Qt.rect(0, 0, 0, 0)
        let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity
        const found = [chargerLoader.item]
        for (let n = 0; n < found.length; ++n) {
            const node = found[n]
            for (const child of node.children)
                found.push(child)
            if (!(node instanceof Model) || !["Zappi_WeatherShield", "Zappi_Charger", "Zappi_Coils"].includes(node.objectName))
                continue
            const b = node.bounds, place = node.sceneTransform
            for (let i = 0; i < 8; ++i) {
                const at = toView(place.times(
                    Qt.vector3d(i & 1 ? b.maximum.x : b.minimum.x, i & 2 ? b.maximum.y : b.minimum.y,
                                i & 4 ? b.maximum.z : b.minimum.z)), null, camera.sceneTransform, view.width, view.height)
                left = Math.min(left, at.x)
                right = Math.max(right, at.x)
                top = Math.min(top, at.y)
                bottom = Math.max(bottom, at.y)
            }
        }
        return left < right ? Qt.rect(left, top, right - left, bottom - top) : Qt.rect(0, 0, 0, 0)
    }

    // A clear-coated metal is the car's paint: it is drawn by paintMaterial in its colour, one
    // material per source (`paints`, shared across the model's parts), as Qt's own drew a
    // saturated paint grey (paint.frag says why).
    // A material named for glass is drawn by glassMaterial whatever the model gave it, one per
    // model, as the model's own space places its headlight covers (framing.measure()): DAE and
    // FBX carry no transparency, and what a glTF carries is the exporter's, not the smoked
    // glass fitted to the Tesla app.
    // DAE and FBX carry no roughness either, so every material arrives a perfect mirror
    // (roughness 0). Any other still so gets a sheen if plain and goes matte if textured (the
    // tyres, the cabin), which a sheen turned grey.
    function finish(model, paints) {
        const materials = []
        let replaced = false
        for (let i = 0; i < model.materials.length; ++i) {
            const material = model.materials[i]
            if (!(material instanceof PrincipledMaterial)) {
                materials.push(material)
                continue
            }
            if (material.metalness > 0 && material.clearcoatAmount > 0) {
                if (!paints.has(material))
                    paints.set(material, paintMaterial.createObject(loader.item, { paintColor: material.baseColor }))
                materials.push(paints.get(material))
                replaced = true
            } else if (/glass/i.test(material.objectName)) {
                materials.push(glassMaterial.createObject(loader.item))
                replaced = true
            } else {
                if (material.roughness === 0 && material.metalness === 0)
                    material.roughness = material.baseColorMap ? 0.7 : 0.2
                if (material.objectName.startsWith("Lamp_")) {
                    const name = material.objectName
                    material.emissiveFactor = Qt.binding(() => lampLight(name))
                }
                materials.push(material)
            }
        }
        if (replaced)
            model.materials = materials
    }

    // What each kind of lamp shines, linear RGB times its strength, as the model's maker set it: the
    // import keeps the colour of those lit in the model and drops every strength.
    readonly property var lampLights: ({
        DRL: Qt.vector3d(0.775, 0.896, 1).times(3.8),
        Low: Qt.vector3d(0.88, 0.947, 1).times(6.4),
        High: Qt.vector3d(0.735, 0.874, 1).times(10),
        Tail: Qt.vector3d(1, 0.003, 0.006).times(1.08),
        Brake: Qt.vector3d(1, 0.023, 0.009).times(5.4),
        Brake_C: Qt.vector3d(1, 0.007, 0.003).times(18),
        Turn: Qt.vector3d(1, 0.099, 0.001).times(3.7)
    })

    // The light of the lamp whose material is `name`, Lamp_<kind>_<place>: FL, FR, RL or RR, and C
    // for the brake light in the middle. Unlit it is dark, its lens seen by the studio's light.
    function lampLight(name) {
        const [, kind, place] = name.split("_")
        const on = {
            DRL: drl, Low: lowBeams, High: highBeams, Tail: runningLights, Brake: braking,
            Turn: indicators.lit && (place.endsWith("L") ? turnLeft : turnRight)
        }[kind]
        return on ? lampLights[kind + "_" + place] ?? lampLights[kind] : Qt.vector3d(0, 0, 0)
    }

    // One clock for every turn signal, so the hazards flash together; lit first, as in the car.
    Timer {
        id: indicators

        property bool lit: true

        interval: Theme.carIndicatorMs
        repeat: true
        running: root.live && root.ready && (root.turnLeft || root.turnRight)
        onRunningChanged: lit = true
        onTriggered: lit = !lit
    }

    // Fitted by eye and by colour against the Tesla app's render of the same paint.
    Component {
        id: paintMaterial

        CustomMaterial {
            property color paintColor
            property real paintRoughness: 0.08
            property real coat: 0.15
            property real coatRoughness: 0.05
            property real edgeFlop: 0.6
            property real lightHeadroom: 3

            shadingMode: CustomMaterial.Shaded
            fragmentShader: "qrc:/resources/car/paint.frag"
        }
    }

    // The windows smoked dark, enough to show the cabin dimly, as in the Tesla app; the
    // headlight covers, the same glass in the model, left clear (glass.frag). The windows'
    // reflection is dimmed by windowTint, toward the glass's dark colour: at full strength the
    // overhead light paled the windscreen.
    Component {
        id: glassMaterial

        CustomMaterial {
            // The car's length in the model's own space, set once it is measured: the nose is
            // 1 along noseAxis from carCentre, and glass from lampFrom on is a headlight cover.
            property vector3d carCentre
            property vector3d noseAxis
            property real lampFrom: 0.7
            property real glassRoughness: 0.05
            property color windowColor: "#0b0e12"
            property real windowOpacity: 0.9
            property real windowReflection: 0.35
            property real windowTint: 0.5
            property color lampColor: "#353840"
            property real lampOpacity: 0.8
            property real lampReflection: 0.5
            property real lampTint: 0
            // The charger's lamp by night, a warm glow on the glass under it: where it hangs and how strong it is.
            property real lampX: root.lampX
            property real lampY: homeFrame.lamp.y
            property real lampZ: root.lampZ
            property real lampAimY: framing.size.y * framing.scale / 2
            property color lampLight: "#ffd9ab"
            property real lampGlow: root.chargerLampOn ? 2 * root.home : 0

            shadingMode: CustomMaterial.Shaded
            sourceBlend: CustomMaterial.SrcAlpha
            destinationBlend: CustomMaterial.OneMinusSrcAlpha
            sourceAlphaBlend: CustomMaterial.One
            destinationAlphaBlend: CustomMaterial.OneMinusSrcAlpha
            vertexShader: "qrc:/resources/car/glass.vert"
            fragmentShader: "qrc:/resources/car/glass.frag"
        }
    }

    // After framing the car is `carLength` model units long, centred on the origin.
    QtObject {
        id: framing

        readonly property real carLength: 4.7
        property bool measured: false
        property vector3d center
        property vector3d size: Qt.vector3d(1, 1, 1)
        readonly property real scale: carLength / Math.max(size.x, size.z, 1e-6)
        // The model's animations by name, once it is measured, and its named points: each one's
        // node and its place in the model with its lid shut and open.
        property var timelines: ({})
        property var points: ({})
        // The two sides of the car's nose, bonnet, roof, boot and tail, in the model's space: the
        // heights are the named points', the widths a car's. Empty for a model without the points.
        property var corners: []
        function findCorners() {
            if (!points.Frunk || !points.Lock || !points.Trunk)
                return []
            const bonnet = points.Frunk.shut, roof = points.Lock.shut, boot = points.Trunk.shut
            const found = []
            for (const half of [-size.x / 2, size.x / 2]) {
                for (const [across, y, z] of [[0.6, (center.y + bonnet.y) / 2, center.z + size.z / 2],
                                              [0.85, bonnet.y, bonnet.z],
                                              [0.55, roof.y, roof.z],
                                              [0.6, boot.y, boot.z],
                                              [0.75, (center.y + boot.y) / 2, center.z - size.z / 2]])
                    found.push(Qt.vector3d(center.x + half * across, y, z))
            }
            return found
        }

        // Every node of the model.
        function nodes() {
            const found = []
            const walk = node => {
                for (const child of node.children) {
                    found.push(child)
                    walk(child)
                }
            }
            if (loader.item)
                walk(loader.item)
            return found
        }
        function models() { return nodes().filter(node => node instanceof Model) }

        function measure() {
            const models = framing.models()
            // Once: measured again, a lid already on its way would count as shut.
            if (measured || models.length === 0)
                return
            let lo = Qt.vector3d(Infinity, Infinity, Infinity)
            let hi = Qt.vector3d(-Infinity, -Infinity, -Infinity)
            for (const m of models) {
                const b = m.bounds
                // Empty until the mesh has loaded, on the first frame that draws it.
                if (b.minimum.fuzzyEquals(b.maximum))
                    return
                for (let i = 0; i < 8; ++i) {
                    const corner = Qt.vector3d(i & 1 ? b.maximum.x : b.minimum.x,
                                               i & 2 ? b.maximum.y : b.minimum.y,
                                               i & 4 ? b.maximum.z : b.minimum.z)
                    const p = m.mapPositionToNode(loader, corner)
                    lo = Qt.vector3d(Math.min(lo.x, p.x), Math.min(lo.y, p.y), Math.min(lo.z, p.z))
                    hi = Qt.vector3d(Math.max(hi.x, p.x), Math.max(hi.y, p.y), Math.max(hi.z, p.z))
                }
            }
            // A merged mesh lies in the space of one of its parts, and where that is tilted its
            // bounds are a tilted box, much larger than the car: the import's own box is right.
            if (loader.item.boxMin !== undefined) {
                lo = loader.item.boxMin
                hi = loader.item.boxMax
            }
            center = lo.plus(hi).times(0.5)
            size = hi.minus(lo)
            // The glass places its headlight covers along the car, tail to nose (+Z here),
            // in each model's own space.
            for (const m of models) {
                const tail = m.mapPositionFromNode(loader, Qt.vector3d(center.x, center.y, lo.z))
                const nose = m.mapPositionFromNode(loader, Qt.vector3d(center.x, center.y, hi.z))
                const along = nose.minus(tail)
                for (let i = 0; i < m.materials.length; ++i) {
                    const material = m.materials[i]
                    if (material.noseAxis === undefined)
                        continue
                    material.carCentre = nose.plus(tail).times(0.5)
                    material.noseAxis = along.times(2 / along.dotProduct(along))
                }
            }
            const found = {}
            for (const object of loader.item.resources) {
                if (object instanceof Timeline)
                    found[object.objectName] = object
            }
            const all = framing.nodes()
            const named = {}
            for (const node of all.filter(node => node.objectName.startsWith("POI_"))) {
                const name = node.objectName.slice(4)
                const shut = loader.mapPositionFromScene(node.scenePosition)
                let open = shut
                // The model has its points on the body, where they would stay as a lid swings
                // away: one named for a lid (POI_Trunk, Trunk) is handed to it. Its animation is
                // run to its end and back, unseen, to tell where the open lid takes the point.
                const lid = all.find(other => other.objectName === name)
                const timeline = found[name + "_Open"]
                if (lid && timeline) {
                    const place = lid.mapPositionFromScene(node.scenePosition)
                    node.parent = lid
                    node.position = place
                    timeline.enabled = true
                    timeline.currentFrame = timeline.endFrame
                    open = loader.mapPositionFromScene(node.scenePosition)
                    timeline.currentFrame = timeline.startFrame
                    timeline.enabled = false
                }
                named[name] = { node, shut, open }
            }
            points = named
            corners = findCorners()
            timelines = found
            measured = true
            insides.find()
        }
    }

    // The parts nobody can see while the lids are shut (`hiddenParts`, which the import writes into Car.qml:
    // scripts/find-hidden-parts.py), left out until a lid that shows them stirs. Qt makes no draw call for a
    // material of opacity 0, and on the Pi those calls alone hold back a turn (CLAUDE.md, *What it costs the Pi*).
    PrincipledMaterial {
        id: nothing
        opacity: 0
    }
    QtObject {
        id: insides

        // Each model with such parts, its materials as they are with all of it shown, and those parts.
        property var models: []
        readonly property bool frunk: bonnet.swing > 0
        readonly property bool trunk: boot.swing > 0
        readonly property bool port: chargePort.swing > 0
        onFrunkChanged: show()
        onTrunkChanged: show()
        onPortChanged: show()

        function find() {
            const hidden = loader.item.hiddenParts ?? []
            models = framing.models().map(model => ({
                model, materials: Array.from(model.materials), parts: hidden.filter(part => part[0] === model.objectName)
            })).filter(one => one.parts.length > 0)
            show()
        }
        function show() {
            const open = { Frunk: frunk, Trunk: trunk, Port: port }
            for (const { model, materials, parts } of models) {
                const shown = materials.slice()
                for (const [, index, lids] of parts) {
                    if (!lids.some(lid => open[lid]))
                        shown[index] = nothing
                }
                model.materials = shown
            }
        }
    }

    // A door or a lid of the model, swung by its own animation, which balsam writes as a Timeline
    // named as in Blender: shut at frame 0, open at the last, eased in its keyframes, its frames
    // being milliseconds. Turned round halfway, it takes as long back as it took there. Not before
    // the car is measured, which takes its doors as shut; set at once while not live, as an
    // animation would redraw the whole window.
    component Door: QtObject {
        id: door

        required property string animation
        required property bool opened
        // How far it goes when open: a window part way down is less than 1.
        property real amount: 1
        // Whether a change is played; set at once if not.
        property bool animated: true
        readonly property Timeline timeline: framing.timelines[animation] ?? null
        // The mask's, which may come later than the car, and follows only while it shows: each step of it
        // draws Nasu's views again.
        readonly property Timeline maskTimeline: root.visitorMasked ? maskFrame.timelines[animation] ?? null : null
        property real swing: timeline && opened ? amount : 0

        Behavior on swing {
            id: swinging
            enabled: root.live && door.animated
            NumberAnimation {
                duration: Math.abs(swinging.targetValue - door.swing) * (door.timeline?.endFrame ?? 0)
            }
        }
        onSwingChanged: place()
        onMaskTimelineChanged: place()

        function place() {
            if (!timeline)
                return
            for (const moved of [timeline, maskTimeline]) {
                if (moved) {
                    moved.enabled = true
                    moved.currentFrame = swing * moved.endFrame
                }
            }
        }
    }

    // A side door also opens for Nasu, only on this screen: one the car reports open stays so, and one
    // it reports shut waits the few seconds until she is through.
    Door { id: doorFL; animation: "DriverDoor_Open"; opened: root.driverDoorOpen || root.visitorDoor === 0 }
    Door { id: doorFR; animation: "PassengerDoor_Open"; opened: root.passengerDoorOpen || root.visitorDoor === 1 }
    Door { id: doorRL; animation: "RearLeftDoor_Open"; opened: root.rearLeftDoorOpen || root.visitorDoor === 2 }
    Door { id: doorRR; animation: "RearRightDoor_Open"; opened: root.rearRightDoorOpen || root.visitorDoor === 3 }
    // So does the frunk's lid, as far as she needs it.
    Door {
        id: bonnet
        animation: "Frunk_Open"
        opened: root.frunkOpen || root.visitorLid > 0
        amount: root.frunkOpen ? 1 : root.visitorLid
        onSwingChanged: if (swing === 0) root.frunkLent = root.visitorLid > 0
    }
    Door { id: boot; animation: "Trunk_Open"; opened: root.trunkOpen }
    Door { animation: "Window_FL_Down"; opened: root.windowFL > 0; amount: root.windowFL }
    Door { animation: "Window_FR_Down"; opened: root.windowFR > 0; amount: root.windowFR }
    // The back ones also for Nasu, as the doors.
    Door {
        id: paneRL
        animation: "Window_RL_Down"
        opened: root.windowRL > 0 || root.visitorWindow === 2
        amount: Math.max(root.windowRL, root.visitorWindow === 2 ? 1 : 0)
    }
    Door {
        id: paneRR
        animation: "Window_RR_Down"
        opened: root.windowRR > 0 || root.visitorWindow === 3
        amount: Math.max(root.windowRR, root.visitorWindow === 3 ? 1 : 0)
    }
    // Open while a cable is in and until the charger's plug is back in its holder, or out of it in Nasu's paws.
    Door {
        id: chargePort
        animation: "ChargePort_Open"
        opened: root.chargePortOpen || root.cableConnected || plug.progress > 0
        animated: cable.settled
    }

    // The charger's plug, 0 in its holder and 1 in the car (its Zappi_Connect, which bends the cable
    // with it): in once the port is fully open, out before it shuts, linearly over the clip's 3 s,
    // which eases the plug itself. Away from the charger it is where it would be, at once. Where Nasu
    // comes to put it in or take it out, it waits for her, and is not the clip's until it sits.
    QtObject {
        id: plug

        readonly property real seconds: 3
        property real progress: 0
        readonly property real wanted: {
            if (root.visitorAwaited !== "")
                return root.visitorAwaited === "in" ? 1 : 0
            return root.cableConnected && (chargePort.swing >= 1 || !chargePort.timeline) ? 1 : 0
        }
        readonly property NumberAnimation moving: NumberAnimation { target: plug; property: "progress" }

        onWantedChanged: move()
        Component.onCompleted: move()

        function move() {
            moving.stop()
            // Her cable comes to rest where the clip has it then; still in its holder, the plug sets off after.
            if (root.visitorCable && !visitor.item.plugOut)
                return
            if (root.live && cable.settled && root.home > 0 && !root.visitorCable) {
                moving.to = wanted
                moving.duration = Math.abs(wanted - progress) * seconds * 1000
                moving.start()
            } else {
                progress = wanted
            }
        }
    }

    // The charger's cable while the car charges: a green pulse in the battery bar's charging green
    // runs from the zappi into the car, starting slow and speeding up (t², the user's choice in a
    // protoboard round), every carPulseIntervalMs. Stepped on a timer only while it runs, as the
    // cable glows for hours, and drawn in a view of its own (`pulseStage`): in the car's scene each
    // step drew the car again. The car's view leaves its cable open for the glow under it to show
    // through (tether.frag), so whatever hides the cable hides the glow. Only an export whose moving
    // lead has a material of its own, Zappi_Tether, with its u along the cable (tether.vert), takes
    // it; the rest keep their cable.
    readonly property bool pulsing: live && charging && home >= 1 && plug.progress >= 1 && !visitorCable
                                    && pulseLoader.glowing !== null
    CustomMaterial {
        id: tetherMaterial

        property bool fitted: false
        property color cableColor
        property real cableRoughness
        property real open: root.pulsing ? 1 : 0

        shadingMode: CustomMaterial.Shaded
        cullMode: Material.NoCulling
        fragmentShader: "qrc:/resources/car/tether.frag"
    }
    CustomMaterial {
        id: pulseMaterial

        property color pulseColor: Theme.carBatteryCharging
        property real pulseLength: 0.1
        property real head: -1

        shadingMode: CustomMaterial.Shaded
        cullMode: Material.NoCulling
        vertexShader: "qrc:/resources/car/tether.vert"
        fragmentShader: "qrc:/resources/car/pulse.frag"
    }
    // The cable of the charger loaded as `charger`, null where it cannot take the pulse.
    function tetherOf(charger) {
        const found = charger ? [charger] : []
        for (let i = 0; i < found.length; ++i) {
            const node = found[i]
            if (node instanceof Model && node.objectName === "Zappi_Tether") {
                const own = node.materials[0]
                return own instanceof PrincipledMaterial && own.objectName === "Zappi_Tether" ? node : null
            }
            for (const child of node.children)
                found.push(child)
        }
        return null
    }
    function fitTether() {
        const cable = tetherOf(chargerLoader.item)
        if (!cable)
            return
        tetherMaterial.cableColor = cable.materials[0].baseColor
        tetherMaterial.cableRoughness = cable.materials[0].roughness
        cable.materials = [tetherMaterial]
        tetherMaterial.fitted = true
    }

    // The glow alone: the charger once more, only its cable shown, as a scene of its own is what
    // keeps the car's from being redrawn, and the model's skin bends the cable only within its scene.
    Node {
        id: pulseStage

        Node {
            eulerRotation.y: root.yaw + root.frontQuarter

            Node {
                scale: Qt.vector3d(framing.scale, framing.scale, framing.scale)
                position: framing.center.times(-framing.scale)

                Loader3D {
                    id: pulseLoader

                    property Model glowing: null

                    active: root.charging && root.home > 0 && tetherMaterial.fitted
                    asynchronous: true
                    source: root.chargerSource
                    onLoaded: {
                        const lead = root.tetherOf(item)
                        const found = [item]
                        for (let i = 0; i < found.length; ++i) {
                            if (found[i] instanceof Model)
                                found[i].visible = found[i] === lead
                            for (const child of found[i].children)
                                found.push(child)
                        }
                        lead.materials = [pulseMaterial]
                        glowing = lead
                    }
                    onActiveChanged: if (!active) glowing = null
                }
            }
        }
    }
    Binding {
        target: pulseLoader.item
        when: pulseLoader.item !== null
        property: "connectionProgress"
        value: plug.progress
    }
    Timer {
        interval: Theme.carPulseIntervalMs
        repeat: true
        triggeredOnStart: true
        running: root.pulsing
        onTriggered: {
            pulse.age = 0
            pulse.running = true
        }
        onRunningChanged: {
            if (!running) {
                pulse.running = false
                pulseMaterial.head = -1
            }
        }
    }
    MotionTimer {
        id: pulse

        // Milliseconds since it set off.
        property real age

        interval: Theme.carPulseStepMs
        onStep: (ms) => {
            age += ms
            const t = age / Theme.carPulseTravelMs
            // Run on past the plug by the pulse's length, so it leaves the cable whole.
            pulseMaterial.head = t < 1 ? t * t * (1 + pulseMaterial.pulseLength) : -1
            if (t >= 1)
                running = false
        }
    }
    // The charger's light on the floor brightens as each pulse leaves it, over a tenth of a second,
    // and fades back, as the real one's beats with the charge: in the pulse's own steps, so it draws
    // no more. The bolt keeps still: it is in the car's scene, which each step would draw again.
    readonly property real chargerBeat: pulseMaterial.head < 0 ? 0
        : Math.min(1, pulseMaterial.head / 0.01) * Math.max(0, 1 - pulseMaterial.head / 0.45)

    // The first cable state heard, at the start or once the car is measured, is shown as it is: a
    // car already plugged in comes up with its port open and the plug in.
    Timer {
        id: cable

        property bool settled: false

        interval: 500
        running: root.ready && root.cableKnown && !settled
        onTriggered: settled = true
    }
    onCableKnownChanged: {
        if (!cableKnown)
            cable.settled = false
    }

    // 0 with the charger hidden, 1 with it beside the car and the camera backed off to take it in, the
    // car staying on the turntable's axis and in the middle.
    property real home: chargerShown && homeFrame.known ? 1 : 0
    Behavior on home {
        enabled: root.live && root.ready
        NumberAnimation { duration: Theme.carDriveDuration; easing.type: Easing.InOutCubic }
    }
    // How many times farther off the camera rests than it does with the car alone.
    readonly property real backedOff: (1 + floorMargin) * camera.restDistance / camera.fitted

    // The charger's box in the model's space is the one the import wrote into its QML
    // (scripts/annotate-car-model.py), since its meshes load only once shown.
    QtObject {
        id: homeFrame

        readonly property var item: chargerLoader.item
        readonly property bool known: framing.measured && item !== null && item.boxMin !== undefined
        // The lamp's place in the car's frame, and the middle of the light on the floor: 15 cm before
        // the pole's foot.
        readonly property vector3d lamp: place("Zappi_LampOrigin", Qt.vector3d(0, 0, 0))
        readonly property vector3d foot: place("Home_Zappi", Qt.vector3d(0, 0, 0.15))

        // Where a point of the charger's node `name` is in the car's frame.
        function place(name, point) {
            const found = known ? [item] : []
            for (let i = 0; i < found.length; ++i) {
                if (found[i].objectName === name)
                    return found[i].mapPositionToNode(loader, point).minus(framing.center).times(framing.scale)
                for (const child of found[i].children)
                    found.push(child)
            }
            return Qt.vector3d(0, 0, 0)
        }
        // The joints of the cable and the plug of a charger loaded as `charger`, and what takes a place in the
        // car's frame to theirs; null where it lacks them. Looked up once for each.
        property var leads: []
        function lead(charger) {
            const known = leads.find(one => one.charger === charger)
            if (known)
                return known
            const named = {}
            const found = charger ? [charger] : []
            for (let i = 0; i < found.length; ++i) {
                named[found[i].objectName] = found[i]
                for (const child of found[i].children)
                    found.push(child)
            }
            const joints = Array.from({ length: 64 }, (_, i) => named["Lead_" + String(i).padStart(2, "0")])
            if (!named.Zappi_Plug || joints.includes(undefined))
                return null
            const origin = named.Home_Zappi.mapPositionToNode(charger, Qt.vector3d(0, 0, 0))
            const unit = named.Home_Zappi.mapPositionToNode(charger, Qt.vector3d(1, 0, 0)).x - origin.x
            const from = origin.minus(framing.center).times(framing.scale)
            const own = { charger, joints, plug: named.Zappi_Plug, unit: unit * framing.scale,
                          from: [from.x, from.y - root.floorY, from.z] }
            // Only those on show: the copy that hides her is loaded anew for each errand.
            leads = leads.filter(one => one.charger === item || one.charger === chargerMask.item).concat([own])
            return own
        }
        // Where they are with the plug in its holder and in the car, for Nasu (piglet/Cable.js): in the car's
        // frame, up from the floor. The model's clip is run to its end and back for it, unseen.
        function cablePoses() {
            const own = lead(item)
            if (!own)
                return null
            const at = node => {
                const p = node.mapPositionToNode(loader, Qt.vector3d(0, 0, 0)).minus(framing.center).times(framing.scale)
                return [p.x, p.y - root.floorY, p.z]
            }
            const turn = node => {
                const q = node.rotation
                return [q.x, q.y, q.z, q.scalar]
            }
            const pose = progress => {
                item.connectionProgress = progress
                return { joints: own.joints.map(at), turns: own.joints.map(turn),
                         plug: { place: at(own.plug), turn: turn(own.plug) } }
            }
            const end = pose(1), rest = pose(0)
            item.connectionProgress = plug.progress
            return { rest, end }
        }
        // Shows the cable as Nasu has it, on the charger and on its copy that hides her.
        function showCable(cable) {
            for (const charger of [item, chargerMask.item]) {
                const own = lead(charger)
                if (!own)
                    continue
                const from = own.from, unit = own.unit
                const set = (node, place, turn) => {
                    node.position = Qt.vector3d((place[0] - from[0]) / unit, (place[1] - from[1]) / unit,
                                                (place[2] - from[2]) / unit)
                    node.rotation = Qt.quaternion(turn[3], turn[0], turn[1], turn[2])
                }
                for (let i = 0; i < own.joints.length; ++i)
                    set(own.joints[i], cable.joints[i], cable.turns[i])
                set(own.plug, cable.plug.place, cable.plug.turn)
            }
        }
        // The model's again: its clip sets every joint anew only as it moves.
        function showClip() {
            for (const charger of [item, chargerMask.item]) {
                if (charger) {
                    charger.connectionProgress = plug.progress > 0.5 ? 0.9 : 0.1
                    charger.connectionProgress = plug.progress
                }
            }
        }
    }

    // The clip leaves the cable alone while it is Nasu's (showClip() takes it back): written to in between two of her
    // steps, as when the backend comes back with the cable the other way, it had the plug out of her paws for a frame.
    Binding {
        target: chargerLoader.item
        when: chargerLoader.item !== null && !root.visitorCable
        restoreMode: Binding.RestoreNone
        property: "connectionProgress"
        value: plug.progress
    }
    Binding {
        target: chargerMask.item
        when: chargerMask.item !== null && !root.visitorCable
        restoreMode: Binding.RestoreNone
        property: "connectionProgress"
        value: plug.progress
    }
    Binding {
        target: chargerLoader.item
        when: chargerLoader.item !== null
        property: "lampOn"
        value: root.chargerLampOn
    }
    Binding {
        target: chargerLoader.item
        when: chargerLoader.item !== null
        property: "statusEmission"
        value: {
            // The colour in linear light, as an emission is given, five times over.
            const light = root.chargerLight
            return Qt.vector3d(Math.pow(light.r, 2.2), Math.pow(light.g, 2.2), Math.pow(light.b, 2.2)).times(5 * light.a)
        }
    }

    // The wheels, by the model's two other animations: Wheels_Roll is one turn of all four
    // forward, Wheels_Steer swings the front two, the inner one farther, full left at a quarter of
    // it, straight at half and full right at three quarters. Each is set to where it should be
    // rather than played, and the last place stays.
    QtObject {
        id: wheels

        // The model's: metres a turn of the wheel rolls, and the farthest it steers, degrees.
        readonly property real circumference: 2.1591447322
        readonly property real maxSteer: 20
        readonly property Timeline rolling: framing.timelines.Wheels_Roll ?? null
        readonly property Timeline steering: framing.timelines.Wheels_Steer ?? null
        // How far round they are, 0 to 1.
        property real turn: 0
        readonly property real steer: 0.5 - Math.max(-maxSteer, Math.min(maxSteer, root.steeringAngle)) / 80

        // On by `metres`, backwards negative.
        function roll(metres) {
            const turned = turn + metres / circumference
            turn = turned - Math.floor(turned)
        }
        function set(timeline, at) {
            if (!timeline)
                return
            timeline.enabled = true
            timeline.currentFrame = timeline.startFrame + at * (timeline.endFrame - timeline.startFrame)
        }
        onTurnChanged: set(rolling, turn)
        onRollingChanged: set(rolling, turn)
        onSteerChanged: set(steering, steer)
        onSteeringChanged: set(steering, steer)
    }

    // How far the road's markings have run, in metres, and the speed they run at: eased
    // toward roadSpeed over about a second, as each report steps it.
    QtObject {
        id: road

        property real travelled: 0
        property real speed: 0
    }

    // Whether the car drives on the map's roads, which then turn its wheels too (`mapRoads`).
    readonly property bool onMap: drive > 0 && mapRoads.mapped
    // The plain road does not run then, nor off screen: left at its last speed, it would spin the
    // wheels on for seconds once the car is parked.
    onRoadSpeedChanged: if (onMap || !live) road.speed = roadSpeed

    // The plain road and the wheels on it, and off any road the wheels alone: a car rolling in N.
    // Driving, the car on the plain road is seen from straight behind, where its wheels do not
    // show turning: they stand, as each turn would draw the car again.
    FrameAnimation {
        running: root.live && root.ready && (root.drive === 0 || mapRoad.shown < 1)
                 && (root.roadSpeed !== 0 || road.speed !== 0)
        onTriggered: {
            road.speed += (root.roadSpeed - road.speed) * (1 - Math.exp(-frameTime / 0.8))
            if (Math.abs(root.roadSpeed - road.speed) < 0.01)
                road.speed = root.roadSpeed
            // Whole dash periods (12 m, road.frag), so the wrap does not move them.
            road.travelled = (road.travelled + road.speed * frameTime) % 1200
            if (!root.onMap && root.drive < 1)
                wheels.roll(road.speed * frameTime)
        }
    }

    // A round, soft-edged light or shade lying on the floor, `across` metres wide. Facing up, it is
    // culled from the mirror's camera below and stays out of the reflection.
    component FloorDisc: Model {
        property real across: 1
        property color tint: "white"
        // Its fall from the middle, 0, to the edge, 1.
        property alias stops: fall.stops

        source: "#Rectangle"
        eulerRotation.x: -90
        // #Rectangle is 100 units a side.
        scale: Qt.vector3d(across / 100, across / 100, 1)
        materials: PrincipledMaterial {
            lighting: PrincipledMaterial.NoLighting
            alphaMode: PrincipledMaterial.Blend
            baseColor: tint
            baseColorMap: Texture {
                sourceItem: Shape {
                    width: 256
                    height: 256
                    ShapePath {
                        strokeWidth: -1
                        fillGradient: RadialGradient {
                            id: fall
                            centerX: 128; centerY: 128; centerRadius: 128
                            focalX: 128; focalY: 128
                        }
                        PathRectangle { width: 256; height: 256 }
                    }
                }
            }
        }
    }

    // Nasu, on the floor while the car is parked (CLAUDE.md, *Nasu on the floor*). She fades out to be put
    // elsewhere where the rear closes round her, and without the mask while a side door is open.
    readonly property bool visitorStays: parked && ready && drive === 0
    readonly property bool visitorWelcome: visitorStays && visitor.item !== null && !visitor.item.astray
                                           && !(visitor.item.aboard && visitorArrived)
                                           && (maskFrame.ready || !(driverDoorOpen || passengerDoorOpen
                                                                    || rearLeftDoorOpen || rearRightDoorOpen))
    property real visitorShown: visitorWelcome ? 1 : 0
    Behavior on visitorShown {
        enabled: root.live
        NumberAnimation { duration: 350; easing.type: Easing.InOutQuad }
    }
    // Out of sight, she is put where there is room, tried again while there is none.
    Timer {
        interval: 100
        repeat: true
        running: root.live && root.visitorStays && root.visitorShown === 0 && (visitor.item?.astray ?? false)
        onTriggered: visitor.item.reappear()
    }
    // Whether she is drawn over the car or under it: over it where she is beyond one of its sides
    // and the camera is beyond the same one, so that nothing of the car can stand before her.
    readonly property bool visitorInFront: {
        if (visitorMasked)
            return true
        const x = visitor.item?.x ?? 0, z = visitor.item?.z ?? 0
        const beyond = (she, eye, side) => she * eye > 0 && Math.abs(she) > side && Math.abs(eye) > side
        return beyond(x, eyeX, framing.size.x * framing.scale / 2)
            || beyond(z, eyeZ, framing.size.z * framing.scale / 2)
    }
    // Where the charger's lamp hangs in the scene, the car on its turntable: for the glass, which works out its glow by
    // itself (glass.frag). No light of Qt's: with one in a scene it hands every draw call a table of sixteen, value by
    // value on OpenGL ES, and turning the car by night fell from 28 pictures a second to 10 on the Pi.
    readonly property real lampX: homeFrame.lamp.x * Math.cos((yaw + frontQuarter) * Math.PI / 180)
                                  + homeFrame.lamp.z * Math.sin((yaw + frontQuarter) * Math.PI / 180)
    readonly property real lampZ: homeFrame.lamp.z * Math.cos((yaw + frontQuarter) * Math.PI / 180)
                                  - homeFrame.lamp.x * Math.sin((yaw + frontQuarter) * Math.PI / 180)
    // Where the camera stands round the parked car, in the car's own directions, up from the floor.
    readonly property real eyeAway: camera.z * Math.cos(pitch * Math.PI / 180)
    readonly property real eyeX: -eyeAway * Math.sin((yaw + frontQuarter) * Math.PI / 180)
    readonly property real eyeY: camera.z * Math.sin(pitch * Math.PI / 180) - floorY
    readonly property real eyeZ: eyeAway * Math.cos((yaw + frontQuarter) * Math.PI / 180)

    MotionTimer {
        // Milliseconds she has not taken yet: asleep she takes every other step, also when something
        // else has the shared clock run faster than she asks for.
        property real owed

        running: root.live && root.visitorShown > 0
        // 30 a second, the user's choice over the 20 of the dashboard's other stepped motion, measured on the Pi
        // (CLAUDE.md, *Nasu on the floor*); asleep 10.
        interval: visitor.item?.calm ? 100 : 33
        onStep: (ms) => {
            owed += ms
            if (visitor.item?.calm && owed < 90)
                return
            visitor.item?.advance(owed / 1000)
            owed = 0
            if (root.visitorCable)
                homeFrame.showCable(visitor.item.outing.cable)
        }
    }

    // She rides along, always in the back: in the car when it is driven, out of it once it has parked and
    // into it as someone sits down to drive, where she shows at a window until it leaves. Out as the first door
    // opens after a drive or 20 s after the car parked with every door shut (`visitorArrived`, unseen until then), by
    // the back door she was last at, which opens for her on this screen alone, or by the other if that is the one that
    // opened. Without a drive, 3 s after the driver left again or she got in, whichever is the later, or once her
    // patience is at an end. Only with the mask, as the car has to hide her in its doorway.
    property bool visitorRides: false
    property bool visitorArrived: false
    property int visitorSeat: 2
    // The first side door to open since the car parked, though the camera is still on its way back.
    property int visitorExit: -1
    // How long she waits in the car for it to leave, in ms. Of 748 drives in the car's log, 93 % set off within 90 s
    // of the driver sitting down.
    readonly property int visitorPatience: 90000
    readonly property bool visitorMayRide: maskSource.toString() !== "" && mask.status !== Loader3D.Error
    readonly property int visitorDoor: visitor.item?.door ?? -1
    readonly property real visitorLid: visitor.item?.lid ?? 0
    readonly property int visitorWindow: visitor.item?.window ?? -1
    // Whether the frunk's lid is up for her alone, until it is shut again: its control says otherwise.
    property bool frunkLent: false
    onVisitorLidChanged: {
        // Taken back before the lid has stirred, as off screen, nothing of its swing will tell.
        if (visitorLid > 0 || bonnet.swing === 0)
            frunkLent = visitorLid > 0 && !frunkOpen
    }
    onFrunkOpenChanged: if (frunkOpen) frunkLent = false
    // A cable went into the real car with the home charger beside it, or came out of it: she runs to do the
    // same with the charger's plug, which waits for her where it is (`visitorAwaited`, "in" the car or "out" of
    // it), and from her taking hold until it has come to rest its cable is hers (`visitorCable`). Only on the
    // card, and only with the mask, as the charger and the car both have to hide her there. If she is busy or in
    // the car it goes by itself, and from wherever it is if she has to let go.
    readonly property string visitorAwaited: visitor.item?.plugWaits ?? ""
    readonly property bool visitorCable: visitor.item?.cableLoose ?? false
    onVisitorCableChanged: {
        if (!visitorCable) {
            homeFrame.showClip()
            plug.move()
        }
    }
    onCableConnectedChanged: {
        if (!live || !cable.settled || home < 1 || !chargerShown || !visitorWelcome || !maskFrame.ready
                || !visitor.item.fetches() || plug.progress !== (cableConnected ? 0 : 1))
            return
        const poses = homeFrame.cablePoses()
        if (poses)
            visitor.item.fetch(poses.rest, poses.end, cableConnected)
    }
    // Whether the car may stand before part of her: in a doorway, round the charger, or with a door open or
    // on its way.
    readonly property bool visitorMasked: maskFrame.ready
                                          && (visitorDoor >= 0 || (visitor.item?.byCharger ?? false) || (visitor.item?.y ?? 0) > 0 || doorFL.swing > 0
                                              || doorFR.swing > 0 || doorRL.swing > 0 || doorRR.swing > 0)
    // Whether she is in the car with the glass and the doors by her shut. The floor mirrors next to nothing of her
    // then (21 pixels, by 11 of 255 at the most), and without that view the mask is drawn once a step, not twice.
    readonly property bool visitorBehindGlass: (visitor.item?.inside ?? false) && paneRL.swing === 0
                                               && paneRR.swing === 0 && doorRL.swing === 0 && doorRR.swing === 0
    readonly property bool visitorWaits: visitorStays && visitorRides && maskFrame.ready && visitor.item !== null

    onDriveChanged: {
        if (drive > 0 && visitorMayRide) {
            // Left behind, she has come along on the side the card shows as it rests.
            if (!visitorRides)
                visitorSeat = visitor.item?.inside ? visitor.item.outing.seat : 2
            visitorArrived = true
            visitorRides = true
        }
    }
    onParkedChanged: if (!parked) visitorExit = -1
    onVisitorMayRideChanged: {
        if (!visitorMayRide && visitorRides) {
            visitorRides = false
            visitorArrived = false
            visitor.item?.reappear()
        }
    }
    onDriverSeatedChanged: {
        if (!visitorStays || visitorRides || !maskFrame.ready || !visitor.item)
            return
        if (!driverSeated)
            visitor.item.stay()
        else if (live)
            visitor.item.board()
        else
            visitor.item.ride()
    }
    // A drive too short for her to have been unloaded leaves her where she stood.
    onVisitorStaysChanged: if (visitorStays && visitorRides && visitor.item && !visitor.item.aboard) visitor.item.ride()
    onVisitorWaitsChanged: {
        const open = [driverDoorOpen, passengerDoorOpen, rearLeftDoorOpen, rearRightDoorOpen].indexOf(true)
        // Later, as letting her out ends the wait this tells of.
        if (visitorWaits && visitorArrived && (visitorExit >= 0 || open >= 0))
            Qt.callLater(letVisitorOut, visitorExit >= 0 ? visitorExit : open)
    }
    onDriverDoorOpenChanged: if (driverDoorOpen) doorOpened(0)
    onPassengerDoorOpenChanged: if (passengerDoorOpen) doorOpened(1)
    onRearLeftDoorOpenChanged: if (rearLeftDoorOpen) doorOpened(2)
    onRearRightDoorOpenChanged: if (rearRightDoorOpen) doorOpened(3)

    function doorOpened(door: int) {
        if (parked && visitorExit < 0)
            visitorExit = door
        if (visitorArrived)
            letVisitorOut(visitorExit)
    }
    function letVisitorOut(door: int) {
        if (!visitorWaits)
            return
        visitorRides = false
        if (!live) {
            visitor.item.reappear()
            // And again once she has heard which doors stand open, unless something has come of her by then.
            Qt.callLater(() => {
                if (!live && visitor.item && !visitor.item.aboard)
                    visitor.item.reappear()
            })
        } else if (visitorArrived)
            visitor.item.alight(door < 2 ? visitorSeat : door)
        else
            visitor.item.hopOut()
        visitorArrived = false
    }
    Timer {
        interval: root.visitorArrived ? 20000 : root.driverSeated ? root.visitorPatience : 3000
        running: root.visitorWaits
        onTriggered: root.letVisitorOut(root.visitorSeat)
    }

    // Whether Nasu is there to be tapped at a place on this view, a finger's 48 px at the least: all of
    // her, or her head alone where the car covers the rest.
    function visitorAt(x: real, y: real): bool {
        const her = visitor.item
        if (!visitorWelcome || (her.bodyCovered() && her.headCovered()))
            return false
        const whole = !her.bodyCovered()
        // Of the whole of her, a little under her head.
        const up = whole ? 0.72 : 1
        const at = visitorPlace(false, width, height, her.x + up * (her.headX - her.x),
                                her.y + up * (her.headY - her.y), her.z + up * (her.headZ - her.z))
        return Math.abs(x - at.x) <= Math.max(24, 0.22 * at.perMetre)
            && Math.abs(y - at.y) <= Math.max(24, (whole ? 0.42 : 0.22) * at.perMetre)
    }
    function callVisitor() {
        visitor.item?.call()
    }

    CustomMaterial {
        id: maskMaterial
        shadingMode: CustomMaterial.Unshaded
        cullMode: Material.NoCulling
        fragmentShader: "qrc:/resources/car/mask.frag"
    }
    CustomMaterial {
        id: maskGlassMaterial

        // As dim as the seats look through the smoked windows (glass.frag), but for her pale cloth.
        property real clear: 0.42

        shadingMode: CustomMaterial.Unshaded
        cullMode: Material.NoCulling
        sourceBlend: CustomMaterial.Zero
        destinationBlend: CustomMaterial.SrcAlpha
        sourceAlphaBlend: CustomMaterial.Zero
        destinationAlphaBlend: CustomMaterial.SrcAlpha
        fragmentShader: "qrc:/resources/car/maskglass.frag"
    }

    // Her scene, apart from the car's: every view that imports a scene is redrawn whenever anything
    // in it changes, so in the car's each of her steps drew the car and its reflection again.
    Node {
        id: visitorStage

        Node {
            eulerRotation.y: root.yaw + root.frontQuarter

            Loader3D {
                id: visitor
                active: root.visitorStays || root.visitorShown > 0
                y: root.floorY
                sourceComponent: WanderingPiglet {
                    openFL: root.driverDoorOpen
                    openFR: root.passengerDoorOpen
                    openRL: root.rearLeftDoorOpen
                    openRR: root.rearRightDoorOpen
                    barred: root.frunkOpen || !maskFrame.ready || !bonnet.timeline
                    lidOpen: bonnet.swing
                    paneDown: {
                        const pane = window === 3 ? paneRR : paneRL
                        return pane.timeline ? pane.swing : 1
                    }
                    Component.onCompleted: if (root.visitorRides) ride()
                    // Not once she is unseen in there: she gets out where she was last seen.
                    onSeatChanged: if (root.visitorRides && !root.visitorArrived) root.visitorSeat = seat
                    onAboardChanged: {
                        if (!aboard)
                            return
                        if (!root.visitorRides) {
                            root.visitorArrived = false
                            root.visitorRides = true
                        }
                        // Also put in there anew, at the same seat as an item starts with.
                        if (!root.visitorArrived)
                            root.visitorSeat = outing.seat
                    }
                    eyeX: root.eyeX
                    eyeY: root.eyeY
                    eyeZ: root.eyeZ
                    eyeWide: eyeTall * root.width / Math.max(1, root.height)
                    eyeTall: Math.tan(camera.fieldOfView / 2 * Math.PI / 180)
                    freeRear: !root.chargerShown && !root.cableConnected
                              && !root.chargePortOpen && !root.trunkOpen
                    realCable: !root.chargerShown ? "" : root.cableConnected ? "in" : "out"
                }
            }

            // The car again, unseen, where the car's view has it: it writes only depth, so in her view it
            // hides of her what the car would, a door she stands behind or the sill she climbs. The car's
            // own meshes would do it in some ninety draw calls a view; this is one a part. Only while
            // something can stand before her: otherwise she goes over the car or under it, whole.
            Node {
                id: maskFrame

                property var timelines: ({})
                readonly property bool ready: mask.status === Loader3D.Ready && framing.measured

                visible: root.visitorMasked
                scale: Qt.vector3d(framing.scale, framing.scale, framing.scale)
                position: framing.center.times(-framing.scale)

                Loader3D {
                    id: mask
                    source: root.maskSource
                    onLoaded: {
                        const found = {}
                        for (const object of item.resources) {
                            if (object instanceof Timeline)
                                found[object.objectName] = object
                        }
                        // A window that is down dims nothing.
                        const down = { Door_FL_Glass: () => root.windowFL, Door_FR_Glass: () => root.windowFR,
                                       Door_RL_Glass: () => Math.floor(2 * paneRL.swing), Door_RR_Glass: () => Math.floor(2 * paneRR.swing) }
                        const walk = node => {
                            if (node instanceof Model) {
                                node.materials = [node.objectName.endsWith("_Glass") ? maskGlassMaterial : maskMaterial]
                                // Whole, or she shows past the edges of the car: a FrustumCamera draws every
                                // model at its coarsest level of detail, whatever the bias but for 0.
                                node.levelOfDetailBias = 0
                            }
                            if (down[node.objectName])
                                node.visible = Qt.binding(() => down[node.objectName]() === 0)
                            for (const child of node.children)
                                walk(child)
                        }
                        walk(item)
                        maskFrame.timelines = found
                    }
                }

                // The charger likewise while she is round it, its plug and cable where they are.
                Loader3D {
                    id: chargerMask
                    active: root.visitorAwaited !== "" || root.visitorCable || (visitor.item?.byCharger ?? false)
                    asynchronous: true
                    source: root.chargerSource
                    onLoaded: {
                        const found = [item]
                        for (let i = 0; i < found.length; ++i) {
                            if (found[i] instanceof Model) {
                                found[i].materials = [maskMaterial]
                                found[i].levelOfDetailBias = 0
                            }
                            for (const child of found[i].children)
                                found.push(child)
                        }
                    }
                }
            }
        }
    }

    // The scene both views draw: the car, its shadow and the studio it is all lit by. A node of its own that each view imports, as Qt shares one scene
    // between views; owned by one view and imported by the other, it drew in neither.
    Node {
        id: stage

        Texture {
            id: studio
            source: "qrc:/resources/car/studio.ktx"
        }

        Node {
            eulerRotation.y: root.yaw + root.frontQuarter

            // The car where it is in the camera's frame, which trails it while it drives on the
            // map's roads (core/map/roadgeometry.hh): ahead of the camera's pivot by a metre or two
            // at speed, and turned into a bend before the camera follows. Its shadow goes with it.
            Node {
                id: carPlace
                x: root.carX
                z: root.carZ
                eulerRotation.y: -root.carTurn

                Node {
                    scale: Qt.vector3d(framing.scale, framing.scale, framing.scale)
                    position: framing.center.times(-framing.scale)
                    // Hidden until measured: the first frame, which loads the mesh, would show it
                    // at the model's own size and place.
                    visible: framing.measured

                    Loader3D {
                        id: loader
                        source: root.source
                        onLoaded: {
                            framing.measured = false
                            const paints = new Map()
                            for (const m of framing.models()) {
                                root.finish(m, paints)
                                m.boundsChanged.connect(framing.measure)
                            }
                            Qt.callLater(framing.measure)
                        }
                    }

                    // The charger, beside the car in the model's space, faded in and out with
                    // `home` and drawn only while some of it shows. Its materials are its own: no
                    // finish(), which would take its clear-coated plastics for the car's paint.
                    Node {
                        visible: root.home > 0
                        opacity: root.home

                        Loader3D {
                            id: chargerLoader
                            source: root.chargerSource
                            onLoaded: root.fitTether()
                        }
                    }
                }

                // A soft shadow under the car in place of shadow mapping: a lit ground would cover
                // the card behind, and a shadow map redrawn at every turn costs the Pi more.
                FloorDisc {
                    visible: framing.measured
                    y: root.floorY + 0.005
                    scale: Qt.vector3d(framing.size.x * framing.scale * 1.25 / 100,
                                       framing.size.z * framing.scale * 1.35 / 100, 1)
                    stops: [
                        GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.75) },
                        GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, 0.55) },
                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0) }
                    ]
                }
            }
        }
    }

    // Lightning: now and then while a thunderstorm is reported, a flash and a fainter second
    // one, lighting the card behind the car from above and the car itself (the studio's
    // exposure, both views). A moment's animation; between flashes nothing moves.
    property real flash: 0

    Timer {
        interval: 6000
        repeat: true
        running: root.live && root.ready && root.weather.thunder
        onTriggered: {
            flashing.restart()
            interval = 4000 + Math.random() * 14000
        }
    }

    SequentialAnimation {
        id: flashing
        NumberAnimation { target: root; property: "flash"; to: 1; duration: 40 }
        NumberAnimation { target: root; property: "flash"; to: 0.15; duration: 110 }
        NumberAnimation { target: root; property: "flash"; to: 0.7; duration: 50 }
        NumberAnimation { target: root; property: "flash"; to: 0; duration: 600; easing.type: Easing.OutQuad }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.cardRadius
        visible: root.flash > 0
        opacity: root.flash * 0.5
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#e4eaff" }
            GradientStop { position: 0.85; color: "transparent" }
        }
    }

    // The car's camera again, for a view with a scene of its own, or mirrored below the floor.
    component Eye: Node {
        property bool mirrored: false
        readonly property alias camera: eye

        y: mirrored ? 2 * root.floorY : 0
        z: root.pivotZ
        eulerRotation.x: mirrored ? root.pitch : -root.pitch

        // `view.camera`, not the `camera` id, which here is the property above.
        PerspectiveCamera {
            id: eye
            fieldOfView: view.camera.fieldOfView
            clipNear: view.camera.clipNear
            clipFar: view.camera.clipFar
            z: view.camera.z
        }
    }

    // Where a place by the car, `high` metres over the floor, is in a picture `wide` by `tall` pixels of
    // this whole view, or of its mirrored one, from its top left, and how many pixels a metre takes there
    // and at a metre's distance.
    function visitorPlace(mirrored, wide, tall, x, high, z) {
        const turn = (yaw + frontQuarter) * Math.PI / 180
        const tilt = (mirrored ? -pitch : pitch) * Math.PI / 180
        const across = x * Math.cos(turn) + z * Math.sin(turn)
        const out = z * Math.cos(turn) - x * Math.sin(turn) - pivotZ
        const over = (mirrored ? -floorY : floorY) + high
        const up = over * Math.cos(tilt) - out * Math.sin(tilt)
        const toward = over * Math.sin(tilt) + out * Math.cos(tilt)
        const focal = tall / 2 / Math.tan(camera.fieldOfView / 2 * Math.PI / 180)
        const perMetre = focal / Math.max(0.1, camera.z - toward)
        return { x: wide / 2 + across * perMetre, y: tall / 2 - up * perMetre, perMetre, focal }
    }
    // Which part of that picture holds her: a square, in whole pixels, from its top left. Its side is
    // for her nearest to the camera anywhere on her walks, in steps, as a view given another size makes
    // its textures anew.
    function visitorPart(mirrored, wide, tall) {
        const reach = 0.5, farthest = 3.4
        const at = visitorPlace(mirrored, wide, tall, visitor.item?.x ?? 0, (visitor.item?.y ?? 0) + 0.36,
                                visitor.item?.z ?? 0)
        const side = Math.min(wide, tall, 32 * Math.ceil(2 * reach * at.focal / Math.max(0.1, camera.z - farthest) / 32))
        const within = (middle, whole) => Math.max(0, Math.min(whole - side, Math.round(middle - side / 2)))
        return { x: within(at.x, wide), y: within(at.y, tall), side }
    }

    // Nasu as the car's camera sees her, or mirrored below the floor, drawn no larger than she needs:
    // the pixels are those of a view of the whole card, whose antialiased buffers, as large as the
    // car's, would be cleared and copied at each of her steps and of the car's turn.
    component VisitorView: View3D {
        id: visitorView

        property bool mirrored: false
        // The whole view's picture, in pixels.
        property int wholeWidth
        property int wholeHeight
        readonly property var part: root.visitorPart(mirrored, wholeWidth, wholeHeight)

        width: part.side * root.width / wholeWidth
        height: part.side * root.height / wholeHeight
        explicitTextureWidth: part.side
        explicitTextureHeight: part.side
        importScene: visitorStage
        camera: partCamera

        // As `Eye`, the camera's view cut down to the part.
        Node {
            y: visitorView.mirrored ? 2 * root.floorY : 0
            z: root.pivotZ
            eulerRotation.x: visitorView.mirrored ? root.pitch : -root.pitch

            FrustumCamera {
                id: partCamera

                readonly property real halfHeight: clipNear * Math.tan(view.camera.fieldOfView / 2 * Math.PI / 180)
                readonly property real halfWidth: halfHeight * visitorView.wholeWidth / visitorView.wholeHeight

                clipNear: view.camera.clipNear
                clipFar: view.camera.clipFar
                z: view.camera.z
                // No frustumCullingEnabled for the mask's parts beside her: Qt goes by the bounds of a skin's bind
                // pose, and near the card's edge took her away with part of her still to be seen.
                left: halfWidth * (2 * visitorView.part.x / visitorView.wholeWidth - 1)
                right: halfWidth * (2 * (visitorView.part.x + visitorView.part.side) / visitorView.wholeWidth - 1)
                top: halfHeight * (1 - 2 * visitorView.part.y / visitorView.wholeHeight)
                bottom: halfHeight * (1 - 2 * (visitorView.part.y + visitorView.part.side) / visitorView.wholeHeight)
            }
        }
    }

    // The car's studio, exposure and fog, for the other views of what stands on its floor.
    component Scenery: SceneEnvironment {
        backgroundMode: SceneEnvironment.Transparent
        tonemapMode: SceneEnvironment.TonemapModeFilmic
        lightProbe: studio
        probeExposure: view.environment.probeExposure
        probeOrientation: Qt.vector3d(0, root.yaw + root.frontQuarter, 0)
        fog: view.environment.fog
    }

    // The weather round the car (WeatherEffects.qml) in two views of its own, seen by the car's
    // camera: what the car may hide under the car's views, the rest over them (side 0 and 1,
    // resources/car/weather.vert). In the car's views it would share their scene, and every view
    // that imports a scene is redrawn whenever anything in either changes: every step would draw
    // the car and its reflection again.
    component WeatherView: View3D {
        id: weatherView

        property int side

        anchors.fill: parent
        visible: framing.measured && root.weatherShown
        camera: weatherEye.camera
        environment: SceneEnvironment { backgroundMode: SceneEnvironment.Transparent }

        Eye { id: weatherEye }

        WeatherEffects {
            // The car's place and turn on the turntable, itself turned.
            readonly property real turntable: (root.yaw + root.frontQuarter) * Math.PI / 180

            side: weatherView.side
            weather: root.weather
            clock: root.weatherClock
            carTurn: turntable - root.carTurn * Math.PI / 180
            carX: root.carX * Math.cos(turntable) + root.carZ * Math.sin(turntable)
            carZ: root.carZ * Math.cos(turntable) - root.carX * Math.sin(turntable)
            floorY: root.floorY
            carBox: Qt.vector3d(framing.size.x * framing.scale / 2, framing.size.y * framing.scale * 0.8,
                                framing.size.z * framing.scale / 2)
            // Never under the parked box, which has to hold the car.
            reach: Math.max(1, root.distanceScale)
            carSpeed: root.drive > 0 ? root.roadSpeed : 0
            rain: rainFade.shown
            ripples: ripplesFade.shown
            snow: snowFade.shown
            air: airFade.shown
        }
    }

    // How much of each kind of weather is wanted, 0–1. Parked, two fifths of the streaks fill
    // the box round the car: the card looks through a few metres of rain in front of the car and
    // fifteen behind it, so in front fewer read as no rain at all. Driving, the box is reach²
    // times as large and all of them show, thinner on the ground but larger, as is the box; the
    // floor's ripples and the streaks of air are not shown, the road already moving.
    readonly property bool weatherDriving: drive > 0.5
    readonly property real rainWanted: weather.rain * (weatherDriving ? 1 : 0.4)
    readonly property real ripplesWanted: weatherDriving ? 0 : weather.rain * 0.3
    readonly property real snowWanted: weather.snow * (weatherDriving ? 1 : 0.25)
    readonly property real airWanted: weather.airStreaks && !weatherDriving ? Math.min(1, (weather.wind - 3) / 8) : 0

    // A weather value as shown, 0–1: from where it was toward `wanted`, linearly over
    // Theme.carWeatherFadeDuration on the weather's own steps (step()) while `easing`, so a fade
    // costs no frames of its own and what stops falling fades out still moving; set at once while
    // not, as an animation would redraw the whole window at every frame.
    component Fade: QtObject {
        property real wanted
        property bool easing
        property real shown
        property real from
        property real progress: 1
        readonly property bool settled: progress >= 1

        function step(fraction) {
            if (settled)
                return
            progress = Math.min(1, progress + fraction)
            shown = from + (wanted - from) * progress
        }
        function set() {
            progress = 1
            shown = wanted
        }
        onWantedChanged: {
            if (easing) {
                from = shown
                progress = 0
            } else {
                set()
            }
        }
        onEasingChanged: if (!easing) set()
        Component.onCompleted: set()
    }

    readonly property bool weatherEasing: live && ready
    Fade { id: rainFade; wanted: root.rainWanted; easing: root.weatherEasing }
    Fade { id: ripplesFade; wanted: root.ripplesWanted; easing: root.weatherEasing }
    Fade { id: snowFade; wanted: root.snowWanted; easing: root.weatherEasing }
    Fade { id: airFade; wanted: root.airWanted; easing: root.weatherEasing }
    Fade { id: wetFade; wanted: root.weather.wet; easing: root.weatherEasing }
    Fade { id: snowCoverFade; wanted: root.weather.snowCover; easing: root.weatherEasing }
    Fade { id: fogFade; wanted: root.weather.fog; easing: root.weatherEasing }
    readonly property var fades: [rainFade, ripplesFade, snowFade, airFade, wetFade, snowCoverFade, fogFade]
    readonly property bool fadesSettled: fades.every(fade => fade.settled)
    // The weather's views show while any of what falls or blows does.
    readonly property bool weatherShown: rainFade.shown > 0 || ripplesFade.shown > 0 || snowFade.shown > 0
                                         || airFade.shown > 0

    // Off screen nothing moves: a flash under way ends (the fades are set by `easing`), and Nasu is at
    // once where her way through a door leads.
    onLiveChanged: {
        if (live)
            return
        flashing.stop()
        flash = 0
        visitor.item?.settle()
    }

    // Seconds, stepped every Theme.carWeatherStepMs while the weather shows or fades and the car
    // is live, rather than run by an animation, which would redraw the whole window at every
    // vsync for as long as it rains (frontend_v2/CLAUDE.md, *Motion that keeps running*).
    // Wrapped every two hours so the shader's sines keep their precision; the jump only places
    // each particle somewhere new.
    property real weatherClock: 0

    MotionTimer {
        interval: Theme.carWeatherStepMs
        running: root.weatherEasing && (root.weatherShown || !root.fadesSettled)
        onStep: (ms) => {
            // A stall (a view switch, a slow frame) is not caught up all at once.
            const passed = Math.min(100, ms)
            root.weatherClock = (root.weatherClock + passed / 1000) % 7200
            for (const fade of root.fades)
                fade.step(passed / Theme.carWeatherFadeDuration)
        }
    }

    WeatherView { side: 0 }

    // The car's reflection in a glossy floor, as in Tesla's own view: the same scene seen by
    // a camera mirrored below the floor, which turned upside down (carreflection.frag) is the
    // reflection the real camera would see, faded out below the wheels. It shares the car's
    // meshes and materials, so it costs a second draw of the car — at half the view's size and
    // without MSAA, for the Pi: at full size with MSAA it spun at 24.5 fps there, against 30.5,
    // with the reflected wheels and sills the sharper. Like the car, it draws only while the car
    // moves. Gone once driving: a road is no mirror. Gone too while the view turns (`mirrored`), the user's
    // choice: each step of a turn draws all of the car again, and without its second picture half as much.
    //
    // The effect below shows the view's own texture, and the view itself is clipped to nothing:
    // hidden or at opacity 0 it would render nothing. Not through a layer, which takes the
    // view's picture a frame late: every change of the car then redrew the whole window twice.
    property real mirrored: turning ? 0 : 1
    Behavior on mirrored {
        enabled: root.live
        NumberAnimation { duration: 180 }
    }
    Item {
        clip: true

        View3D {
            id: mirror
            visible: root.drive < 1 && root.mirrored > 0
            width: root.width
            height: root.height
            importScene: stage
            camera: mirrorEye.camera
            explicitTextureWidth: Math.ceil(width / 2)
            explicitTextureHeight: Math.ceil(height / 2)
            environment: Scenery {}

            Eye { id: mirrorEye; mirrored: true }
        }

        // Nasu's, drawn into the same effect.
        VisitorView {
            id: visitorMirror
            mirrored: true
            wholeWidth: mirror.explicitTextureWidth
            wholeHeight: mirror.explicitTextureHeight
            visible: mirror.visible && root.visitorShown > 0 && !root.visitorBehindGlass
            environment: Scenery {}
        }

        // The glow in the charger's cable.
        View3D {
            id: pulseMirror
            visible: mirror.visible && root.pulsing
            width: root.width
            height: root.height
            importScene: pulseStage
            camera: pulseMirrorEye.camera
            explicitTextureWidth: mirror.explicitTextureWidth
            explicitTextureHeight: mirror.explicitTextureHeight
            environment: Scenery { fog: null }

            Eye { id: pulseMirrorEye; mirrored: true }
        }
    }
    ShaderEffect {
        anchors.fill: parent
        visible: mirror.visible

        property var source: mirror
        property var visitor: visitorMirror
        property real visitorShown: visitorMirror.visible ? root.visitorShown : 0
        property real visitorInFront: root.visitorInFront ? 1 : 0
        property real visitorX: visitorMirror.part.x / visitorMirror.wholeWidth
        property real visitorY: visitorMirror.part.y / visitorMirror.wholeHeight
        property real visitorWidth: visitorMirror.part.side / visitorMirror.wholeWidth
        property real visitorHeight: visitorMirror.part.side / visitorMirror.wholeHeight
        property var pulse: pulseMirror
        property real pulsing: root.pulsing ? 1 : 0
        // OpenGL's textures begin at the bottom row, the other APIs' at the top.
        property real fromBottom: GraphicsInfo.api === GraphicsInfo.OpenGL ? 1 : 0
        property real floorLine: root.screenFraction(root.floorY, root.pitch, camera.z, -root.pivotZ)
        // Wet, the floor mirrors more and farther, as wet asphalt; under snow, hardly.
        property real reach: 0.3 + 0.3 * root.wet
        property real strength: (0.55 + 0.3 * root.wet) * (1 - 0.85 * root.snowCover) * (1 - root.drive) * root.mirrored
        fragmentShader: "qrc:/resources/shaders/carreflection.frag.qsb"
    }

    // The road, in a view of its own under the car's: every step of it draws one flat model here,
    // where in the car's view it would draw the whole car again, some two hundred draw calls.
    // No MSAA, as its shaders smooth their own lines.
    View3D {
        anchors.fill: parent
        visible: framing.measured && root.drive > 0
        camera: roadEye.camera
        environment: SceneEnvironment { backgroundMode: SceneEnvironment.Transparent }

        Eye { id: roadEye }

        Node {
            eulerRotation.y: root.yaw + root.frontQuarter

            // The plain road, in the car's frame, while the map has no roads where the car is:
            // in metres, since the car is 4.7 units long. Only where its lines can show, so
            // the shader runs on few pixels that draw nothing: across them with a metre to
            // spare, and from 12.5 m behind to 35.5 m ahead, just past road.frag's fades.
            Model {
                visible: mapRoad.shown < 1
                source: "#Rectangle"
                x: roadMaterial.planeAcross
                y: root.floorY + 0.002
                z: roadMaterial.planeAhead
                eulerRotation.x: -90
                scale: Qt.vector3d(roadMaterial.planeSize.x / 100, roadMaterial.planeSize.y / 100, 1)
                materials: CustomMaterial {
                    id: roadMaterial

                    property real travelled: road.travelled
                    property real fade: root.drive * (1 - mapRoad.shown)
                    property real reachScale: root.driveZoom / root.zoom / root.fadeZoom
                    property vector2d planeSize: Qt.vector2d(9.5, 48)
                    property real planeAcross: 1.75
                    property real planeAhead: 11.5

                    shadingMode: CustomMaterial.Unshaded
                    sourceBlend: CustomMaterial.One
                    destinationBlend: CustomMaterial.OneMinusSrcAlpha
                    vertexShader: "qrc:/resources/car/road.vert"
                    fragmentShader: "qrc:/resources/car/road.frag"
                }
            }

            // The map's roads round the car, the car put on its own and the rest turned and
            // moved under it (core/map/roadgeometry.hh).
            Model {
                id: mapRoad

                // 0–1, crossing over from the plain road once the map has the car's roads.
                property real shown: mapRoads.mapped ? 1 : 0
                Behavior on shown {
                    enabled: root.live
                    NumberAnimation { duration: 600 }
                }

                visible: shown > 0
                y: root.floorY + 0.002
                geometry: RoadGeometry {
                    id: mapRoads
                    network: Roads
                    motion: root.motion
                    // Not while the card is not live: the mesh would be built and placed for
                    // no one, on a worker every 120 m of the drive.
                    active: root.live && root.ready && root.drive > 0
                    reversing: root.reversing

                    // The wheels roll as far as the car has gone. Driving, only as the car moves in
                    // the picture, in a bend or changing speed, and is drawn again anyway: along a
                    // straight it is seen from straight behind, where they do not show turning.
                    property real rolled: 0
                    function rollWheels() {
                        if (root.onMap)
                            wheels.roll(travelled - rolled)
                        rolled = travelled
                    }
                    onPoseChanged: if (root.drive < 1) rollWheels()
                    onCarPoseChanged: rollWheels()
                }
                materials: CustomMaterial {
                    property real viewX: mapRoads.viewX
                    property real viewZ: mapRoads.viewZ
                    property real viewHeading: mapRoads.viewHeading
                    property real inTunnel: mapRoads.inTunnel ? 1 : 0
                    property real fade: root.drive * mapRoad.shown
                    property real reachScale: root.driveZoom / root.zoom / root.fadeZoom

                    shadingMode: CustomMaterial.Unshaded
                    sourceBlend: CustomMaterial.One
                    destinationBlend: CustomMaterial.OneMinusSrcAlpha
                    vertexShader: "qrc:/resources/car/maproad.vert"
                    fragmentShader: "qrc:/resources/car/maproad.frag"
                }
            }
        }
    }

    // The floor round the car, in a view of its own under Nasu's and the car's: in the car's, it
    // would be drawn over her where she is behind the car, and each step of the charger's light
    // would draw the car again.
    View3D {
        anchors.fill: parent
        visible: framing.measured && root.drive < 1
        camera: floorEye.camera
        // Not `Scenery`: nothing here is lit, and the studio's turn would draw it again at every step
        // of the car's.
        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            tonemapMode: SceneEnvironment.TonemapModeFilmic
            fog: view.environment.fog
        }

        Eye { id: floorEye }

        // A faint pool of the studio's light on the floor round the car, as under Tesla's.
        // Round, so it need not turn with the car. It and the snow are drawn first, under the
        // charger's light (depthBias), as they are sorted by how far off their middles are.
        FloorDisc {
            y: root.floorY + 0.001
            across: framing.carLength * 1.9
            depthBias: 10
            opacity: 0.14 * (1 - root.drive)
            stops: [
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 1) },
                GradientStop { position: 0.45; color: Qt.rgba(1, 1, 1, 0.6) },
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
            ]
        }

        // Snow lying round the car while the station reports some: a soft white disc over the
        // pool. Gone while driving, as the pool is.
        FloorDisc {
            visible: opacity > 0
            y: root.floorY + 0.0015
            across: framing.carLength * 2.6
            depthBias: 10
            tint: "#e8edf2"
            opacity: 0.8 * root.snowCover * (1 - root.drive)
            stops: [
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 1) },
                GradientStop { position: 0.6; color: Qt.rgba(1, 1, 1, 0.85) },
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
            ]
        }

        Node {
            eulerRotation.y: root.yaw + root.frontQuarter

            // The charger's light on the floor round its pole.
            FloorDisc {
                visible: root.home > 0 && opacity > 0
                position: Qt.vector3d(homeFrame.foot.x, root.floorY + 0.003, homeFrame.foot.z)
                across: 2.6
                tint: Qt.rgba(root.chargerLight.r, root.chargerLight.g, root.chargerLight.b, 1)
                opacity: (0.73 + 0.2 * root.chargerBeat) * root.chargerLight.a * root.home
                stops: [
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 1) },
                    GradientStop { position: 0.3; color: Qt.rgba(1, 1, 1, 0.72) },
                    GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0.32) },
                    GradientStop { position: 0.8; color: Qt.rgba(1, 1, 1, 0.08) },
                    GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
                ]
            }
        }
    }

    // Nasu, over the car's view or under it (`visitorInFront`).
    VisitorView {
        wholeWidth: Math.round(root.width * Screen.devicePixelRatio)
        wholeHeight: Math.round(root.height * Screen.devicePixelRatio)
        x: part.x * root.width / wholeWidth
        y: part.y * root.height / wholeHeight
        z: root.visitorInFront ? 1 : 0
        visible: root.visitorShown > 0
        opacity: root.visitorShown
        environment: Scenery {
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.Medium
        }
    }

    // The glow in the charger's cable, seen through the car's view, which adds the cable's own light
    // and fog.
    View3D {
        anchors.fill: parent
        visible: root.pulsing
        importScene: pulseStage
        camera: pulseEye.camera
        environment: Scenery {
            fog: null
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.Medium
        }

        Eye { id: pulseEye }
    }

    View3D {
        id: view
        anchors.fill: parent
        importScene: stage
        camera: camera

        // Lit by a dark studio that its paint and glass also mirror, with a broad light overhead
        // along the car, the sun (scripts/gen-car-studio.py draws it): the tops bright, the sides
        // falling into shade, as in Tesla's own view. No lights of its own (CLAUDE.md, *What it
        // costs the Pi*): one from the front lit the car evenly and flattened that. An HDR file, not
        // ProceduralSkyTextureData, which regenerates its texture on the GUI thread at every
        // property set (220 ms on the dev box for a tinted sky).
        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.Medium
            tonemapMode: SceneEnvironment.TonemapModeFilmic
            lightProbe: studio
            probeExposure: 2.4 * (1 + 2.5 * root.flash)
            // The car's far side fades into the fog, which `haze` carries on past the car.
            fog: Fog {
                enabled: root.fog > 0
                color: root.hazeColor
                density: 0.75 * root.fog
                depthEnabled: true
                depthNear: camera.z - 2
                depthFar: camera.z + 6
            }
            // The studio turns with the car, so its lights keep their place on the body: the
            // light overhead stays along the roof from every side.
            probeOrientation: Qt.vector3d(0, root.yaw + root.frontQuarter, 0)
        }

        Node {
            z: root.pivotZ
            eulerRotation.x: -root.pitch

            PerspectiveCamera {
                id: camera
                // A long lens, as cars are photographed: the near end swells less.
                fieldOfView: 28
                // A car imported with levels of detail (scripts/import-car-model.sh) is drawn
                // in as much detail as its size on the card needs while driving, from 3.4 times
                // as far: a fortieth of its triangles zoomed out. Parked, only as little less
                // as leaves the paint whole (0.03, a quarter of the triangles gone), and while
                // the view turns, which redraws the car at every step, 0.1: half the triangles,
                // for a ripple in the doors' highlights that shows only at rest. More dents the
                // bonnet and opens holes in the glass. Both hold for the car's size at its own
                // rest distance, so they shrink as the camera backs off for the charger. The
                // reflection, faded and seen from below, takes the automatic choice (the
                // mirror camera's default bias): a seventh of the triangles, alike to the eye.
                levelOfDetailBias: Math.max(root.drive, (root.turning ? 0.1 : 0.03) / root.backedOff)
                clipNear: 0.5
                // Past the far end of the road.
                clipFar: 300
                // Far enough that the footprint's diagonal fits across at any yaw, and the
                // height plus the footprint tilted into view fits down at maxPitch. One
                // distance for every pitch: fitted to the pitch of the moment, the car
                // shrank as it was tilted toward its roof. Driving, driveZoom times that.
                z: root.distanceScale * restDistance

                readonly property real restDistance: fitted + (homeFitted - fitted) * root.home
                readonly property real fitted: {
                    const reach = Math.hypot(framing.size.x, framing.size.z) / 2 * framing.scale
                    const p = root.maxPitch * Math.PI / 180
                    const tall = (framing.size.y * framing.scale * Math.cos(p) + 2 * reach * Math.sin(p)) / 2
                    const vHalf = fieldOfView / 2 * Math.PI / 180
                    const hHalf = Math.atan(Math.tan(vHalf) * view.width / Math.max(1, view.height))
                    return Math.max(reach / Math.tan(hHalf), tall / Math.tan(vHalf)) * 1.04
                }
                // With the charger beside the car: as near as its whole box, the pole's top with it, is
                // in the card as the car rests, 8 px inside the edges. The same all round, by the user's
                // choice over backing off as each angle needs: the car keeps its size as it is turned,
                // and the pole runs off the card's side for about a fifth of the way round.
                readonly property real homeFitted: {
                    if (!homeFrame.known)
                        return fitted
                    const turn = root.frontQuarter * Math.PI / 180, tilt = root.homePitch * Math.PI / 180
                    const tall = Math.tan(fieldOfView / 2 * Math.PI / 180) * (1 - 16 / Math.max(1, view.height))
                    const wide = tall * view.width / Math.max(1, view.height)
                    const lo = homeFrame.item.boxMin, hi = homeFrame.item.boxMax
                    let far = fitted
                    for (let i = 0; i < 8; ++i) {
                        const p = Qt.vector3d(i & 1 ? hi.x : lo.x, i & 2 ? hi.y : lo.y, i & 4 ? hi.z : lo.z)
                                    .minus(framing.center).times(framing.scale)
                        // Turned as the car is, then as the camera sees it: across, up and toward it.
                        const across = p.x * Math.cos(turn) + p.z * Math.sin(turn)
                        const out = p.z * Math.cos(turn) - p.x * Math.sin(turn)
                        const up = p.y * Math.cos(tilt) - out * Math.sin(tilt)
                        const toward = p.y * Math.sin(tilt) + out * Math.cos(tilt)
                        far = Math.max(far, toward + Math.max(Math.abs(up) / tall, Math.abs(across) / wide))
                    }
                    return far
                }
            }
        }
    }

    WeatherView { side: 1; z: 1 }

    // Fog round the car: a haze over the card's edges, clear where the car stands, which the
    // car's own fog (`view`'s Fog) carries into its far side.
    Shape {
        anchors.fill: parent
        z: 1
        visible: root.fog > 0
        opacity: root.fog
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: root.width / 2; centerY: root.height * 0.55
                focalX: centerX; focalY: centerY
                centerRadius: root.width * 0.55
                GradientStop { position: 0.0; color: Qt.alpha(root.hazeColor, 0.12) }
                GradientStop { position: 0.45; color: Qt.alpha(root.hazeColor, 0.18) }
                GradientStop { position: 1.0; color: Qt.alpha(root.hazeColor, 0.6) }
            }
            PathRectangle { width: root.width; height: root.height; radius: Theme.cardRadius - 1 }
        }
    }
}
