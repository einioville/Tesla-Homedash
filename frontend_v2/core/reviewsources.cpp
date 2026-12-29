#include "reviewsources.hh"

#include "charging/chargingdata.hh"
#include "protocol.hh"
#include "serverclient.hh"
#include "tesla/tesladata_gen.hh"

#include <QDataStream>
#include <QDateTime>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStringList>
#include <QTimer>

namespace {
const QStringList kPhaseLabels{QStringLiteral("L1"), QStringLiteral("L2"), QStringLiteral("L3")};

bool isNumber(const QVariant &value) {
    return value.typeId() == QMetaType::Double || value.typeId() == QMetaType::LongLong
           || value.typeId() == QMetaType::Int;
}

bool isPosition(const QVariant &value) {
    const QVariantList pair = value.toList();
    return pair.size() == 2 && isNumber(pair.at(0)) && isNumber(pair.at(1));
}

// What a field of `valueType` takes, when `value` is something else; empty when it fits.
QString mismatch(int valueType, const QVariant &value) {
    switch (valueType) {
        case protocol::VALUE_TYPE_FLOAT:
            return isNumber(value) ? QString() : QStringLiteral("a number");
        case protocol::VALUE_TYPE_STRING:
            return value.typeId() == QMetaType::QString ? QString() : QStringLiteral("a string");
        case protocol::VALUE_TYPE_BOOL:
            return value.typeId() == QMetaType::Bool ? QString() : QStringLiteral("true or false");
        default:
            return isPosition(value) ? QString() : QStringLiteral("[latitude, longitude]");
    }
}
}  // namespace

CarSource::CarSource(ServerClient *server, QObject *parent)
    : SourceAdapter(QStringLiteral("car"), Kind::Record, /*pulled=*/false, parent), m_server(server) {
    QFile registry(QStringLiteral(":/review/tesla_properties.json"));
    if (!registry.open(QIODevice::ReadOnly)) {
        qFatal("tesla_properties.json is not among the review build's resources");
    }
    const QJsonArray properties = QJsonDocument::fromJson(registry.readAll())
                                      .object()
                                      .value(QStringLiteral("properties"))
                                      .toArray();
    for (const QJsonValue &property : properties) {
        const auto streamId = static_cast<quint16>(property[QStringLiteral("streamId")].toInt());
        m_fields.insert(property[QStringLiteral("name")].toString(),
                        {streamId, TeslaDataGen::valueTypeForStream(streamId)});
    }
}

QString CarSource::apply(const QVariant &value) {
    const QVariantMap record = value.toMap();
    // All checked before any is sent: a refused record changes nothing.
    for (auto it = record.cbegin(); it != record.cend(); ++it) {
        const auto field = m_fields.constFind(it.key());
        if (field == m_fields.cend()) {
            return QStringLiteral("no field \"%1\" in tesla_properties.json").arg(it.key());
        }
        if (const QString wanted = mismatch(field->valueType, it.value()); !wanted.isEmpty()) {
            return QStringLiteral("%1 takes %2").arg(it.key(), wanted);
        }
    }
    for (auto it = record.cbegin(); it != record.cend(); ++it) {
        send(m_fields.value(it.key()), it.value());
        m_fed.insert(it.key());
    }
    return {};
}

void CarSource::reset() {
    for (const QString &name : std::as_const(m_fed)) {
        // An empty value reads as the field's value before any packet: 0, "" or false.
        send(m_fields.value(name), {});
    }
    m_fed.clear();
}

void CarSource::send(const Field &field, const QVariant &value) {
    // Each later than the one before: CarTrack drops a fix no newer than its last.
    m_stampMs = qMax(m_stampMs + 1, QDateTime::currentMSecsSinceEpoch());

    QByteArray payload;
    QDataStream stream(&payload, QIODevice::WriteOnly);
    stream.setByteOrder(QDataStream::BigEndian);
    stream << field.streamId << static_cast<quint8>(field.valueType);
    switch (field.valueType) {
        case protocol::VALUE_TYPE_FLOAT:
            stream << value.toDouble();
            break;
        case protocol::VALUE_TYPE_STRING:
            protocol::writeString(stream, value.toString());
            break;
        case protocol::VALUE_TYPE_BOOL:
            stream << static_cast<quint8>(value.toBool() ? 1 : 0);
            break;
        default: {
            const QVariantList position = value.toList();
            stream << position.value(0).toDouble() << position.value(1).toDouble();
            break;
        }
    }
    stream << static_cast<quint64>(m_stampMs);
    emit m_server->packetReceived(protocol::MSG_STREAM, payload);
}

ChargerSource::ChargerSource(ServerClient *server, QObject *parent)
    : SourceAdapter(QStringLiteral("charger"), Kind::Record, /*pulled=*/false, parent),
      m_server(server) {}

QString ChargerSource::apply(const QVariant &value) {
    QVariantMap state = value.toMap();
    const auto take = [&state](const QString &name) {
        const QVariant field = state.take(name);
        return field.isValid() ? field : QVariant(0.0);
    };
    const QVariant status = take(QStringLiteral("status"));
    const QVariant chargePower = take(QStringLiteral("chargePowerW"));
    const QVariant gridPower = take(QStringLiteral("gridPowerW"));
    const QVariant sessionEnergy = take(QStringLiteral("sessionEnergyKwh"));
    const QVariant light = take(QStringLiteral("light"));
    const QVariant fault = take(QStringLiteral("fault"));
    if (!state.isEmpty()) {
        return QStringLiteral("no field \"%1\" (chargePowerW, fault, gridPowerW, light, sessionEnergyKwh, status)")
            .arg(state.firstKey());
    }
    if (!isNumber(status) || !isNumber(chargePower) || !isNumber(gridPower)
        || !isNumber(sessionEnergy) || !isNumber(light)
        || !isNumber(fault)) {
        return QStringLiteral("every field takes a number");
    }

    QByteArray payload;
    QDataStream stream(&payload, QIODevice::WriteOnly);
    stream.setByteOrder(QDataStream::BigEndian);
    stream << protocol::CHARGER_STATUS << static_cast<quint8>(status.toInt())
           << protocol::CHARGER_CHARGE_POWER << chargePower.toDouble()
           << protocol::CHARGER_SESSION_ENERGY << sessionEnergy.toDouble()
           << protocol::CHARGER_GRID_POWER << gridPower.toDouble()
           << protocol::CHARGER_LIGHT << static_cast<quint8>(light.toInt())
           << protocol::CHARGER_FAULT << static_cast<quint8>(fault.toInt());
    emit m_server->packetReceived(protocol::CHARGER_STREAM, payload);
    return {};
}

void ChargerSource::reset() {
    apply({});
}

GridPhasesSource::GridPhasesSource(ServerClient *server, ChargingData *charging, QObject *parent)
    : SourceAdapter(QStringLiteral("grid-phases"), Kind::Series, /*pulled=*/true, parent),
      m_server(server),
      m_startedMs(QDateTime::currentMSecsSinceEpoch()) {
    connect(charging, &ChargingData::phasesLoadingChanged, this, [this, charging]() {
        if (!charging->phasesLoading()) {
            return;
        }
        if (m_fed) {
            emit requested();
            return;
        }
        // protoboard answers only what the scenario feeds, and the graph would stay loading.
        QTimer::singleShot(0, this, [this]() {
            if (!m_fed) {
                send({});
            }
        });
    });
}

QString GridPhasesSource::apply(const QVariant &value) {
    const QVariantList channels = value.toList();
    QHash<QString, QVariantList> points;
    for (const QVariant &entry : channels) {
        const QVariantMap channel = entry.toMap();
        const QString label = channel.value(QStringLiteral("label")).toString();
        if (!kPhaseLabels.contains(label)) {
            return QStringLiteral("no phase \"%1\" (%2)").arg(label, kPhaseLabels.join(u", "));
        }
        points.insert(label, channel.value(QStringLiteral("points")).toList());
    }
    m_fed = true;
    send(points);
    return {};
}

void GridPhasesSource::reset() {
    m_fed = false;
    send({});
}

void GridPhasesSource::send(const QHash<QString, QVariantList> &points) {
    // protoboard's "now" is when the review began, the graph's right edge the time it is fed:
    // moved along by the difference, the lines reach the edge however long the review has run.
    const qint64 elapsedMs = QDateTime::currentMSecsSinceEpoch() - m_startedMs;
    for (const QString &label : kPhaseLabels) {
        const QVariantList readings = points.value(label);
        QByteArray payload;
        QDataStream stream(&payload, QIODevice::WriteOnly);
        stream.setByteOrder(QDataStream::BigEndian);
        protocol::writeString(stream, QStringLiteral("GridPower") + label);
        stream << static_cast<quint8>(readings.isEmpty() ? 0 : 1)
               << static_cast<quint32>(readings.size());
        for (const QVariant &reading : readings) {
            const QVariantList pair = reading.toList();
            stream << pair.value(0).toLongLong() + elapsedMs << pair.value(1).toDouble();
        }
        emit m_server->packetReceived(protocol::CHARGER_HISTORY, payload);
    }
}
