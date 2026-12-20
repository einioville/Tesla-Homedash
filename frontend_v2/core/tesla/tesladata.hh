#ifndef FRONTEND_V2_TESLADATA_HH
#define FRONTEND_V2_TESLADATA_HH

#include "cartrack.hh"
#include "tesladata_gen.hh"

class ServerClient;

/**
 * TeslaData — the single Tesla telemetry datahandler, exposed to QML as the
 * `Tesla` singleton. Subscribes to the ServerClient packet stream, decodes
 * MSG_STREAM telemetry into the generated typed properties (TeslaDataGen), and
 * sends the HVAC, lock and lid commands back.
 *
 * Parsing runs on the GUI thread — the bound properties are not thread-safe.
 * Packets with an unknown stream id, a mismatched value type or a truncated
 * string are dropped (a single mis-applied packet would corrupt a bound
 * property).
 */
class TeslaData : public TeslaDataGen {
    Q_OBJECT
    // When the car stopped being online (epoch ms, the backend's state event); 0 while it is
    // online or has not said. A repeated offline event leaves it where it is.
    Q_PROPERTY(qint64 asleepSince READ asleepSince NOTIFY asleepSinceChanged)
    // Degrees clockwise from north the car faces where it last reported to be, worked out from its
    // path (CarTrack): gpsHeading itself comes only now and then.
    Q_PROPERTY(double heading READ heading NOTIFY headingChanged)

public:
    explicit TeslaData(ServerClient *server, QObject *parent = nullptr);

    // HVAC controls (frontend -> backend). plus/minus adjust a pre-conditioning
    // setpoint the backend only pushes to the car on the next climate toggle.
    Q_INVOKABLE void switchClimate();
    Q_INVOKABLE void plusTemp();
    Q_INVOKABLE void minusTemp();

    // Locks (on) or unlocks "lock", opens (on) or closes "frunk", "trunk" or "chargePort" on
    // the car. What it changes shows once the car's telemetry says so; carCommandFailed says
    // when that will not come.
    Q_INVOKABLE void commandCar(const QString &part, bool on);

    // The Q_PROPERTY name of a registry id: the first character lower-cased
    // (ACChargingPower -> aCChargingPower), as generate_tesladata.py's qml_name.
    static QString qmlName(const QString &registryName) {
        return registryName.left(1).toLower() + registryName.mid(1);
    }

    qint64 asleepSince() const { return m_asleepSince; }
    double heading() const { return m_heading; }
    // Where the maps draw the car, fed from the location, heading and speed (CarMotion).
    CarTrack *track() { return &m_track; }

signals:
    // The car turned this display's command for `part` down or did not answer, or it was not
    // sent for want of a backend.
    void carCommandFailed(const QString &part);
    void asleepSinceChanged();
    void headingChanged();

private slots:
    void onPacket(quint8 type, const QByteArray &payload);

private:
    void trackSleep();

    ServerClient *m_server;
    // The timestamp of the packet being applied, for the NOTIFY handlers it sets off.
    qint64 m_packetTime = 0;
    qint64 m_asleepSince = 0;
    double m_heading = 0.0;
    CarTrack m_track;
};

#endif  // FRONTEND_V2_TESLADATA_HH
