#include "tesladata.hh"

#include "../logger.hh"
#include "../protocol.hh"
#include "../serverclient.hh"

#include <QDataStream>
#include <QHash>
#include <QIODevice>
#include <QVariantMap>

namespace {
const Logger logger = Logger::get("tesla");

const QHash<QString, quint8> kCarParts{{QStringLiteral("lock"), protocol::CAR_LOCK},
                                       {QStringLiteral("frunk"), protocol::CAR_FRUNK},
                                       {QStringLiteral("trunk"), protocol::CAR_TRUNK},
                                       {QStringLiteral("chargePort"), protocol::CAR_CHARGE_PORT}};
}

TeslaData::TeslaData(ServerClient *server, QObject *parent)
    : TeslaDataGen(parent), m_server(server) {
    connect(server, &ServerClient::packetReceived, this, &TeslaData::onPacket);
    connect(this, &TeslaDataGen::vehicleOnlineChanged, this, &TeslaData::trackSleep);
    connect(this, &TeslaDataGen::locationChanged, this, [this]() {
        const QVariantMap fix = location();
        m_track.addFix(fix.value(QStringLiteral("latitude")).toDouble(),
                       fix.value(QStringLiteral("longitude")).toDouble(), m_packetTime,
                       m_track.now());
    });
    connect(this, &TeslaDataGen::gpsHeadingChanged, this,
            [this]() { m_track.addHeading(gpsHeading(), m_packetTime); });
    connect(this, &TeslaDataGen::vehicleSpeedChanged, this,
            [this]() { m_track.setSpeed(vehicleSpeed(), m_packetTime, m_track.now()); });
    connect(this, &TeslaDataGen::gearChanged, this,
            [this]() { m_track.setReversing(gear() == QLatin1String("ShiftStateR")); });
    connect(&m_track, &CarTrack::changed, this, [this]() {
        if (m_track.newestHeading() != m_heading) {
            m_heading = m_track.newestHeading();
            emit headingChanged();
        }
    });
}

void TeslaData::trackSleep() {
    const qint64 since = vehicleOnline() ? 0 : (m_asleepSince ? m_asleepSince : m_packetTime);
    if (since != m_asleepSince) {
        m_asleepSince = since;
        emit asleepSinceChanged();
    }
}

void TeslaData::switchClimate() {
    m_server->sendPacket(protocol::frame(protocol::TESLA_SWITCH_CLIMATE_STATE));
    logger.info(QStringLiteral("Climate switch command issued"));
}

void TeslaData::plusTemp() {
    m_server->sendPacket(protocol::frame(protocol::TESLA_PLUS_TARGET_TEMP));
    logger.info(QStringLiteral("Target temperature +1 command issued"));
}

void TeslaData::minusTemp() {
    m_server->sendPacket(protocol::frame(protocol::TESLA_MINUS_TARGET_TEMP));
    logger.info(QStringLiteral("Target temperature -1 command issued"));
}

void TeslaData::commandCar(const QString &part, bool on) {
    const quint8 code = kCarParts.value(part);
    if (code == 0) {
        logger.warning(QStringLiteral("No car command for part %1").arg(part));
        return;
    }
    if (!m_server->connected()) {
        logger.warning(QStringLiteral("Car command for %1 not sent: no backend").arg(part));
        emit carCommandFailed(part);
        return;
    }
    const char body[] = {static_cast<char>(code), static_cast<char>(on ? 1 : 0)};
    m_server->sendPacket(
        protocol::frame(protocol::TESLA_CAR_COMMAND, QByteArray(body, sizeof(body))));
    logger.info(QStringLiteral("Car command issued: %1 on=%2").arg(part).arg(on));
}

void TeslaData::onPacket(quint8 type, const QByteArray &payload) {
    if (type == protocol::TESLA_CAR_COMMAND_DONE) {
        if (payload.size() == 2 && payload.at(1) == 0) {
            emit carCommandFailed(kCarParts.key(static_cast<quint8>(payload.at(0))));
        }
        return;
    }
    if (type != protocol::MSG_STREAM) {
        return;  // not ours — other datahandlers consume their own types
    }

    QDataStream stream(payload);
    stream.setByteOrder(QDataStream::BigEndian);
    QIODevice *device = stream.device();

    quint16 streamId;
    stream >> streamId;
    quint8 valueType;
    stream >> valueType;

    const int expected = TeslaDataGen::valueTypeForStream(streamId);
    if (expected < 0) {
        logger.warning(QStringLiteral("No route for stream id %1").arg(streamId));
        return;
    }
    if (expected != valueType) {
        logger.warning(QStringLiteral("value_type mismatch for stream %1 expected %2 got %3")
                           .arg(streamId)
                           .arg(expected)
                           .arg(valueType));
        return;
    }

    switch (valueType) {
        case protocol::VALUE_TYPE_FLOAT: {
            double value;
            stream >> value;
            quint64 timestamp;
            stream >> timestamp;
            m_packetTime = static_cast<qint64>(timestamp);
            applyValue(streamId, value);
            break;
        }
        case protocol::VALUE_TYPE_STRING: {
            quint16 length;
            stream >> length;
            // Bounds-check the length prefix against the bytes actually present
            // so a malformed frame can't read past the buffer.
            if (device && device->bytesAvailable() < length) {
                logger.warning(QStringLiteral("Truncated string payload for stream %1").arg(streamId));
                return;
            }
            QByteArray raw(length, Qt::Uninitialized);
            stream.readRawData(raw.data(), length);
            quint64 timestamp;
            stream >> timestamp;
            m_packetTime = static_cast<qint64>(timestamp);
            applyValue(streamId, QString::fromUtf8(raw));
            break;
        }
        case protocol::VALUE_TYPE_BOOL: {
            quint8 raw;
            stream >> raw;
            quint64 timestamp;
            stream >> timestamp;
            m_packetTime = static_cast<qint64>(timestamp);
            applyValue(streamId, raw == 1);
            break;
        }
        case protocol::VALUE_TYPE_DICT: {
            double latitude;
            stream >> latitude;
            double longitude;
            stream >> longitude;
            quint64 timestamp;
            stream >> timestamp;
            m_packetTime = static_cast<qint64>(timestamp);
            QVariantMap location;
            location.insert(QStringLiteral("latitude"), latitude);
            location.insert(QStringLiteral("longitude"), longitude);
            applyValue(streamId, location);
            break;
        }
        default:
            break;
    }
}
