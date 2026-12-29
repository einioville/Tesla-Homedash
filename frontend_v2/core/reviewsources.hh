#ifndef FRONTEND_V2_REVIEWSOURCES_HH
#define FRONTEND_V2_REVIEWSOURCES_HH

#include <sourceadapter.hh>

#include <QHash>
#include <QSet>
#include <QString>
#include <QVariant>

class ChargingData;
class ServerClient;

/**
 * The data sources a prototype review feeds (tools/protoboard): a scenario's `sources` in
 * round.json names one and gives it plain values. Each hands them on as the packets the
 * backend would send, through ServerClient::packetReceived, so the singletons take them in as
 * they take live data. Only in a FRONTEND_V2_PROTOBOARD build.
 */

/**
 * `car`: a record of telemetry fields into the `Tesla` singleton, named and typed as in
 * tesla_properties.json, with Location as [latitude, longitude].
 */
class CarSource : public protoboard::SourceAdapter {
    Q_OBJECT

public:
    explicit CarSource(ServerClient *server, QObject *parent = nullptr);

    QString apply(const QVariant &value) override;
    // Only the fields fed since the last reset. The stream cannot take a position back, so
    // Location goes to 0° N, 0° E instead of to none.
    void reset() override;

private:
    struct Field {
        quint16 streamId = 0;
        int valueType = 0;
    };

    void send(const Field &field, const QVariant &value);

    ServerClient *m_server;
    QHash<QString, Field> m_fields;
    QSet<QString> m_fed;
    qint64 m_stampMs = 0;
};

/**
 * `charger`: a record of the charger's live state into `Charging`, by its properties' names:
 * gridPowerW, chargePowerW, sessionEnergyKwh, status, light (CHARGER_STATUS_* and
 * CHARGER_LIGHT_* numbers) and fault (the zappi's own number). A field left out is 0.
 */
class ChargerSource : public protoboard::SourceAdapter {
    Q_OBJECT

public:
    explicit ChargerSource(ServerClient *server, QObject *parent = nullptr);

    QString apply(const QVariant &value) override;
    void reset() override;

private:
    ServerClient *m_server;
};

/**
 * `grid-phases`: the grid's power per phase over the past hour in watts, into
 * `Charging.phaseSeries`; a channel per phase, labelled L1, L2 or L3. The phase graph asks for
 * it as it is shown, and one no scenario feeds is answered as a backend with no history would.
 */
class GridPhasesSource : public protoboard::SourceAdapter {
    Q_OBJECT

public:
    GridPhasesSource(ServerClient *server, ChargingData *charging, QObject *parent = nullptr);

    QString apply(const QVariant &value) override;
    void reset() override;

private:
    // A reply for every phase; one `points` leaves out gets an empty one.
    void send(const QHash<QString, QVariantList> &points);

    ServerClient *m_server;
    qint64 m_startedMs;
    bool m_fed = false;
};

#endif  // FRONTEND_V2_REVIEWSOURCES_HH
