import QtQuick
import frontend_v2
import "../app/Format.js" as Format

// The Kooste view: a month of driving and charging (`Recap`), the distance and the energy a
// day on the left, the month's figures on the right. The arrows change the month.
Rectangle {
    id: view

    property bool isCurrent: false

    readonly property var month: Recap.data
    readonly property bool metered: Format.has(month.chargerKwh)

    // The day a click picked, and the one a sliding finger peeks at; 0 for none.
    property int pickedDay: 0
    property int peekedDay: 0
    readonly property int day: peekedDay > 0 ? peekedDay : pickedDay

    readonly property real room: width - 2 * Theme.gridMargin - 10
    readonly property real sideWidth: room * 0.4
    // Where the cards' right column begins.
    readonly property real half: sideWidth / 2 + 8

    function dayName(d) {
        const date = new Date(month.year, month.month - 1, d)
        return Qt.locale("fi_FI").standaloneDayName(date.getDay(), Locale.ShortFormat) + " " + d + "." + month.month + "."
    }

    // From when the charger's figures are, for a month it was not there for from the start.
    readonly property string meteredRemark: {
        if (!month.meteredSince)
            return ""
        const [y, m, d] = month.meteredSince.split("-").map(Number)
        const months = (month.year - y) * 12 + month.month - m
        if (months < 0)
            return qsTr("Laturin tiedot alkavat %1").arg(d + "." + m + "." + y)
        return months === 0 && d > 1 ? qsTr("Laturin tiedot %1 alkaen").arg(d + "." + m + ".") : ""
    }

    // Built in the background after startup: asked for then, the month is there when the view opens.
    Component.onCompleted: Recap.refresh()
    onIsCurrentChanged: {
        if (isCurrent) {
            Recap.refresh()
        } else {
            pickedDay = 0
            peekedDay = 0
        }
    }
    Connections {
        target: Recap

        function onMonthChanged() {
            view.pickedDay = 0
        }
    }

    gradient: Gradient {
        GradientStop { position: 0; color: Theme.recapBackgroundTop }
        GradientStop { position: 1; color: Theme.recapBackgroundBottom }
    }

    MonthStrip {
        id: strip
        x: graphs.x + graphs.width + 10
        y: Theme.gridMargin
        width: view.sideWidth
        height: 72
    }

    // Dimmed while the figures are still another month's than the title says.
    Item {
        id: content
        anchors.fill: parent
        opacity: Recap.ready ? 1 : Theme.recapLoadingOpacity
        Behavior on opacity { NumberAnimation { duration: Theme.recapBarDuration } }

        Item {
            id: graphs
            x: Theme.gridMargin
            y: Theme.gridMargin
            width: view.room * 0.6
            height: view.height - 2 * y

            component Graph: DayGraph {
                width: graphs.width
                height: (graphs.height - 10) / 2
                days: view.month.days || 30
                day: view.day
                onPeeked: (day) => view.peekedDay = day
                onClicked: (day) => view.pickedDay = view.pickedDay === day ? 0 : day
            }

            Graph {
                title: qsTr("AJETTU PÄIVÄSSÄ (KM)")
                values: view.month.km || []
                barColor: Theme.recapDriving
                reading: view.day > 0 ? view.dayName(view.day) + "   " + Format.grouped(values[view.day - 1], "km") : ""
                emptyText: qsTr("Ei ajoja")
            }
            Graph {
                y: height + 10
                title: qsTr("LADATTU PÄIVÄSSÄ (KWH)")
                values: view.month.battery || []
                extra: view.month.loss || []
                barColor: Theme.recapBattery
                extraColor: Theme.recapLoss
                remark: view.meteredRemark
                reading: {
                    if (view.day === 0)
                        return ""
                    const charger = view.month.charger[view.day - 1]
                    return view.dayName(view.day)
                        + (charger > 0 ? "   " + qsTr("laturista %1").arg(charger.toFixed(1)) : "")
                        + "   " + qsTr("akkuun %1").arg(Format.num(values[view.day - 1], "kWh", 1))
                }
                legend: [{ name: qsTr("Akkuun"), color: Theme.recapBattery }]
                    .concat(view.metered ? [{ name: qsTr("Häviö"), color: Theme.recapLoss }] : [])
                emptyText: view.month.upto < view.month.days ? qsTr("Ei latauksia vielä") : qsTr("Ei latauksia")
            }
        }

        Item {
            x: strip.x
            y: strip.y + strip.height + 10
            width: view.sideWidth
            height: view.height - y - Theme.gridMargin

            Card {
                id: driving
                width: parent.width
                height: 174
                title: qsTr("AJO")

                RecapValue {
                    id: driven
                    x: 16
                    y: 46
                    size: 66
                    caption: qsTr("AJETTU")
                    value: Format.grouped(view.month.drivenKm)
                    unit: "km"
                }
                // Its caption on the line of the distance's.
                RecapValue {
                    x: view.half
                    y: driven.y + driven.height - height
                    caption: qsTr("KULUTUS")
                    value: Format.grouped(view.month.whPerKm)
                    unit: "Wh/km"
                }
            }

            Card {
                id: charging
                y: driving.height + 10
                width: parent.width
                height: 344
                title: qsTr("LATAUS")

                RecapValue {
                    x: 16
                    y: 38
                    size: 52
                    caption: qsTr("LATAUSKULUT")
                    value: Format.num(view.month.costEur, "", 2)
                    unit: "€"
                }
                RecapValue {
                    x: 16
                    y: 156
                    caption: qsTr("LATURISTA")
                    value: Format.grouped(view.month.chargerKwh)
                    unit: "kWh"
                }
                RecapValue {
                    x: view.half
                    y: 156
                    caption: qsTr("AKKUUN")
                    value: Format.grouped(view.month.batteryKwh)
                    unit: "kWh"
                }
                RecapValue {
                    x: 16
                    y: 250
                    caption: qsTr("HÄVIÖT")
                    value: Format.grouped(view.month.lossKwh)
                    unit: "kWh"
                    more: Format.has(view.month.lossPercent) ? Format.num(view.month.lossPercent, "%", 1) : ""
                }
                RecapValue {
                    x: view.half
                    y: 250
                    caption: qsTr("HINTA / 100 KM")
                    value: Format.num(view.month.eurPer100Km, "", 2)
                    unit: "€"
                }
            }

            EnergySplit {
                y: charging.y + charging.height + 10
                width: parent.width
                height: parent.height - y
                shares: view.month.shares || null
            }
        }
    }
}
