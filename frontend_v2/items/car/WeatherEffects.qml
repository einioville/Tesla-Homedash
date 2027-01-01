import QtQuick
import QtQuick3D
import QtQuick3D.Helpers
import frontend_v2

// Rain, snow and the wind round the car, in the car's own frame: the nose along +Z, its right
// toward −X, in metres, the floor at `floorY`. How much of each shows is CarView's, eased from
// `weather`'s (CarWeather.qml); the wind is `weather`'s. Rain falls as streaks and ripples the wet
// floor; snow drifts down and flutters; both are carried by the wind, gusting between its mean
// and its gusts, and, driving, pass the car at its speed. A dry wind of 4 m/s or more shows as
// faint streaks of air.
//
// Each is one instanced quad whose instances `resources/car/weather.vert` places and moves from
// their index, `clock` and the wind: a step of the weather is a few uniforms, one frame and no work per
// particle for the CPU; not QtQuick3D.Particles3D, which simulates every particle on the GUI
// thread and draws a second frame after each step for its own update. Only the share shown is
// drawn (`instanceCountOverride`): light rain draws a few hundred, not the storm's 6 000. CarView
// holds the clock and two of these, one each `side` of the car (weather.vert).
Node {
    id: root

    required property CarWeather weather
    property real floorY: 0
    // The car's frame in the view's world: its turn about the vertical, radians counterclockwise from
    // above, and where it stands.
    property real carTurn: 0
    property real carX: 0
    property real carZ: 0
    // How many times farther the camera stands than parked: the weather covers what it sees
    // and stays as large on screen.
    property real reach: 1
    // m/s the car moves forward, negative reversing.
    property real carSpeed: 0
    // 0–1, how much of each shows.
    property real rain: 0
    property real ripples: 0
    property real snow: 0
    property real air: 0
    // 0 behind the car's middle, 1 in front of it (weather.vert).
    property int side: 0
    // Half the car's width, the height it stands, half its length: what falls into it is gone.
    property vector3d carBox
    // Seconds, CarView's.
    property real clock: 0

    // m/s the air moves past the car, in its frame: its mean, and what the gusts add at their
    // strongest. The wind swings between the two over tens of seconds.
    readonly property real towardRad: weather.windToward * Math.PI / 180
    readonly property vector2d toward: Qt.vector2d(-Math.sin(towardRad), Math.cos(towardRad))
    readonly property vector2d windMean: toward.times(weather.wind).minus(Qt.vector2d(0, carSpeed))
    readonly property vector2d windGust: toward.times(weather.gust - weather.wind)
    readonly property real gust: 0.5 + 0.25 * Math.sin(0.31 * clock) + 0.25 * Math.sin(0.83 * clock + 1.7)
    // Numbers, not a vector, as the turn is: they change at every step, and each layer's reading of a
    // vector would leave a listener on it until the garbage collector runs, 160 a second that every
    // step then tells (../../CLAUDE.md, *QML ↔ C++ traps*).
    readonly property real windX: windMean.x + windGust.x * gust
    readonly property real windZ: windMean.y + windGust.y * gust
    // The gust's integral up to `clock`, as weather.vert's gustIntegral().
    readonly property real gusted: 0.5 * clock - 0.25 * Math.cos(0.31 * clock) / 0.31
                                   - 0.25 * Math.cos(0.83 * clock + 1.7) / 0.83

    readonly property real fallHeight: 6

    // One kind of weather: `count` instances, of which the share `amount` are drawn.
    component Layer: Model {
        id: layer

        property int kind
        property int count
        property real amount
        property real extent: 6 * root.reach
        property real speed: 0
        property vector2d size
        property color tint

        visible: amount > 0
        source: "#Rectangle"
        // Only the count is used: weather.vert places each instance itself. A range must be
        // given all the same: without one, RandomInstancing (Qt 6.12) finds no free cell and
        // makes none. It spans the weather's box, which is what bounds the model. The override
        // draws the first of them without making or uploading the table again.
        instancing: RandomInstancing {
            instanceCount: layer.count
            instanceCountOverride: Math.ceil(layer.count * layer.amount)
            position: InstanceRange { from: Qt.vector3d(-20, -1, -20); to: Qt.vector3d(20, 5, 20) }
        }
        materials: CustomMaterial {
            shadingMode: CustomMaterial.Unshaded
            // weather.vert turns each quad to face the camera, or lays it on the floor, so either
            // face may be the one in sight.
            cullMode: Material.NoCulling
            sourceBlend: CustomMaterial.One
            destinationBlend: CustomMaterial.OneMinusSrcAlpha
            vertexShader: "qrc:/resources/car/weather.vert"
            fragmentShader: "qrc:/resources/car/weather.frag"

            property int kind: layer.kind
            property int side: root.side
            property vector3d carBox: root.carBox
            property real clock: root.clock
            // The car's frame in the view's world (weather.vert says why not MODEL_MATRIX).
            property real turnSin: Math.sin(root.carTurn)
            property real turnCos: Math.cos(root.carTurn)
            property real carX: root.carX
            property real carZ: root.carZ
            property real extent: layer.extent
            property real floorY: root.floorY
            property real fallHeight: root.fallHeight
            property real speed: layer.speed
            property vector2d windMean: root.windMean
            property vector2d windGust: root.windGust
            property real windX: root.windX
            property real windZ: root.windZ
            property real gusted: root.gusted
            property vector2d size: layer.size
            property color tint: layer.tint
        }
    }

    Layer {
        kind: 0
        count: 6000
        amount: root.rain
        speed: 8
        size: Qt.vector2d(0.012 * root.reach, 0.5 * root.reach)
        tint: Qt.rgba(0.82, 0.88, 1, 0.32)
    }

    Layer {
        kind: 3
        count: 900
        amount: root.ripples
        extent: 4.5
        size: Qt.vector2d(0.4, 0)
        tint: Qt.rgba(0.85, 0.9, 1, 0.45)
    }

    Layer {
        kind: 1
        count: 6000
        amount: root.snow
        speed: 1.1
        size: Qt.vector2d(0.035 * root.reach, 0)
        tint: Qt.rgba(1, 1, 1, 0.85)
    }

    Layer {
        kind: 2
        count: 60
        amount: root.air
        extent: 7
        size: Qt.vector2d(0.025, 2.5)
        tint: Qt.rgba(1, 1, 1, 0.18)
    }
}
