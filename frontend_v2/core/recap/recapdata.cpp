#include "recapdata.hh"

#include "../logger.hh"
#include "../protocol.hh"
#include "../serverclient.hh"

#include <QDataStream>
#include <QJsonArray>
#include <QJsonObject>

namespace {
const Logger logger = Logger::get("recap");
}

RecapData::RecapData(ServerClient *server, QObject *parent) : QObject(parent), m_server(server) {
    connect(server, &ServerClient::packetReceived, this, &RecapData::onPacket);
    connect(server, &ServerClient::connectedChanged, this, [this]() {
        if (m_server->connected() && m_waiting) {
            request();
        }
    });
}

void RecapData::refresh() {
    setState(m_ready, false);
    request();
}

void RecapData::step(int months) {
    const int index = m_shown.year * 12 + m_shown.month - 1 + months;
    const Month wanted{index / 12, index % 12 + 1};
    if (m_shown.year == 0 || wanted < m_first || wanted > m_current) {
        return;
    }
    m_shown = wanted;
    emit monthChanged();
    setState(false, false);
    request();
}

void RecapData::request() {
    m_waiting = true;
    m_asked = m_shown == m_current ? Month{} : m_shown;
    QByteArray body;
    QDataStream stream(&body, QIODevice::WriteOnly);
    stream.setByteOrder(QDataStream::BigEndian);
    stream << static_cast<quint16>(m_asked.year) << static_cast<quint8>(m_asked.month);
    m_server->sendPacket(protocol::frame(protocol::RECAP_GET_MONTH, body));
    logger.info(QStringLiteral("Month requested | year=%1 month=%2").arg(m_asked.year).arg(m_asked.month));
}

void RecapData::onPacket(quint8 type, const QByteArray &payload) {
    if (type != protocol::RECAP_MONTH) {
        return;
    }
    const auto reply = protocol::readJsonReply(payload);
    if (!reply) {
        logger.warning(QStringLiteral("Malformed RECAP_MONTH"));
        return;
    }
    const auto monthOf = [&body = reply->body](const QString &key) {
        const QJsonArray pair = body.value(key).toArray();
        return Month{pair.at(0).toInt(), pair.at(1).toInt()};
    };
    // Of a month the finger has gone past.
    if (monthOf(QStringLiteral("asked")) != m_asked) {
        return;
    }
    m_waiting = false;
    if (reply->status != protocol::CONFIG_STATUS_OK) {
        logger.warning(QStringLiteral("Backend could not work the month out"));
        setState(m_ready, true);
        return;
    }
    m_first = monthOf(QStringLiteral("first"));
    m_current = monthOf(QStringLiteral("current"));
    m_shown = {reply->body.value(QStringLiteral("year")).toInt(),
               reply->body.value(QStringLiteral("month")).toInt()};
    emit monthChanged();
    m_data = reply->body.toVariantMap();
    emit dataChanged();
    setState(true, false);
    logger.debug(QStringLiteral("Month applied | year=%1 month=%2").arg(m_shown.year).arg(m_shown.month));
}

void RecapData::setState(bool ready, bool failed) {
    if (ready == m_ready && failed == m_failed) {
        return;
    }
    m_ready = ready;
    m_failed = failed;
    emit stateChanged();
}
