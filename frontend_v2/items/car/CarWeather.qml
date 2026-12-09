import QtQuick
import QtPositioning
import frontend_v2
import "../weather/WeatherUtil.js" as WeatherUtil

// The weather round the car, for its card: FMI's at the place the Weather view describes (the
// home, else the weather place; `Weather.view.meta`), and none at all while the car is more
// than `nearKm` from there, since it is that place's weather and not the car's. Read from the
// document's `now` block, observed where a station says and the forecast's current hour
// otherwise (backend/src/weather_service/CLAUDE.md).
QtObject {
    id: root

    property real nearKm: 5

    readonly property var now: Weather.view.now || null

    readonly property bool near: {
        const meta = Weather.view.meta
        const car = Tesla.location
        if (!now || !meta || meta.lat === undefined || !car || car.latitude === undefined)
            return false
        return QtPositioning.coordinate(car.latitude, car.longitude)
                   .distanceTo(QtPositioning.coordinate(meta.lat, meta.lon)) <= nearKm * 1000
    }

    // WMO 4680 present weather, as the station reports it; null without one.
    readonly property var wawa: near && now.wawa !== null && now.wawa !== undefined ? Math.round(now.wawa) : null

    // mm of water an hour: the station's 10-minute rate, else the last hour's total, else the
    // forecast's. A present-weather code that says something falls (40–89) while the gauge
    // reads nothing counts as light.
    readonly property real rate: {
        if (!near)
            return 0
        let r = now.precipRate
        if (r === null || r === undefined)
            r = now.precip1h
        if (r === null || r === undefined) {
            const hours = Weather.view.hourly
            r = hours && hours.length ? hours[0].precip : 0
        }
        return wawa !== null && wawa >= 40 && wawa < 90 ? Math.max(r, 0.2) : r
    }
    readonly property bool falling: rate >= 0.1
    readonly property string form: near && now.precipForm ? now.precipForm : "rain"

    // How hard it rains and snows, 0–1, on a log scale: rain 0.1 mm/h is 0.15, 1 mm/h 0.45,
    // 10 mm/h 0.75; snow, whose 1 mm of water is a heavy 1 cm an hour, 0.1 mm/h 0.25 and
    // 1 mm/h 0.6. Sleet is both, each at 0.6.
    readonly property real rain: !falling || form === "snow" ? 0
                                 : (form === "sleet" ? 0.6 : 1) * clamp(0.45 + 0.3 * Math.log10(rate), 0.15, 1)
    readonly property real snow: !falling || form === "rain" ? 0
                                 : (form === "sleet" ? 0.6 : 1) * clamp(0.6 + 0.35 * Math.log10(rate), 0.2, 1)

    // m/s, the 10-minute mean and its gusts.
    readonly property real wind: near && now.wind ? now.wind : 0
    readonly property real gust: near && now.gust ? Math.max(wind, now.gust) : wind
    // Degrees clockwise from the car's nose that the wind blows toward: FMI gives where it
    // comes from, against north, and the car's heading is against north too.
    readonly property real windToward: near && now.windDir !== null && now.windDir !== undefined
                                       ? now.windDir + 180 - Tesla.gpsHeading : 0

    // A dry wind of 4 m/s or more, shown as streaks of air.
    readonly property bool airStreaks: wind >= 4 && rain === 0 && snow === 0

    // A thunderstorm at the station (WMO 4680 90–99), or one in the forecast's symbol.
    readonly property bool thunder: near && ((wawa !== null && wawa >= 90)
                                             || WeatherUtil.skyKind(now.symbol || 0) === "thunder")

    // 0–1: fog at the station (30–35) is 1, mist (10) half; without a station, the symbol's fog.
    readonly property real fog: {
        if (!near)
            return 0
        if (wawa !== null)
            return wawa >= 30 && wawa <= 35 ? 1 : (wawa === 10 ? 0.5 : 0)
        return WeatherUtil.skyKind(now.symbol || 0) === "fog" ? 1 : 0
    }

    // 0–1: wet while rain or sleet falls, damp for the hour after, above freezing.
    readonly property real wet: rain > 0 ? 1 : (near && now.precip1h > 0 && now.temp > 0 ? 0.6 : 0)

    // 0–1, the snow lying round the station: a thin cover shows at 0.45, 14 cm and more at 1.
    readonly property real snowCover: near && now.snowDepth > 0 ? Math.min(1, 0.45 + now.snowDepth / 25) : 0

    function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)) }
}
