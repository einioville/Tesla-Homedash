#include "roadnetwork.hh"

#include "../logger.hh"
#include "vectortile.hh"
#include "webmercator.hh"

#include <QDataStream>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>

#include <algorithm>
#include <cmath>

using namespace webmercator;
using roadmesh::Road;

namespace {
const Logger logger = Logger::get("map");

const char *const kIndexUrl = "https://tiles.openfreemap.org/planet";
const QByteArray kLayer = QByteArrayLiteral("transportation");
// OpenMapTiles' most detailed zoom, the only one holding every road.
constexpr int kZoom = 14;
constexpr int kConcurrent = 2;
constexpr int kTimeoutMs = 30 * 1000;
constexpr qint64 kRefreshMs = 180LL * 24 * 60 * 60 * 1000;
constexpr qint64 kForgetMs = 10 * 60 * 1000;
// A tile URL refused this soon after the index gave it is a failure, not a stale version.
constexpr qint64 kFreshIndexMs = 60 * 1000;
constexpr int kMinBackoffMs = 30 * 1000;
constexpr int kMaxBackoffMs = 10 * 60 * 1000;
// 'RDS' and the cache file's version.
constexpr quint32 kMagic = 0x52445301;

QNetworkRequest request(const QString &url) {
    QNetworkRequest r{QUrl(url)};
    r.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("Tesla-Homedash/1.0"));
    r.setTransferTimeout(kTimeoutMs);
    return r;
}

bool overlaps(const QRectF &a, const QRectF &b) {
    // Not QRectF::intersects, which counts a road running due north (no width) as empty.
    return a.left() <= b.right() && a.right() >= b.left() && a.top() <= b.bottom() && a.bottom() >= b.top();
}
}  // namespace

RoadNetwork::RoadNetwork(QObject *parent) : QObject(parent), m_network(new QNetworkAccessManager(this)) {
    m_cacheDir = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation)
                 + QStringLiteral("/Tesla-Homedash/roads");
    QDir().mkpath(m_cacheDir);
    m_retry.setSingleShot(true);
    connect(&m_retry, &QTimer::timeout, this, &RoadNetwork::pump);
}

QString RoadNetwork::cachePath(quint64 tileKey) const {
    return m_cacheDir + QLatin1Char('/') + tileName(tileKey) + QStringLiteral(".bin");
}

RoadNetwork::Tile RoadNetwork::tileFrom(quint64 tileKey, double extent, const QList<Road> &tileUnits,
                                        qint64 fetchedMs) const {
    Tile tile;
    tile.fetchedMs = fetchedMs;
    tile.wantedMs = QDateTime::currentMSecsSinceEpoch();
    const QPointF corner = tileCorner(keyZ(tileKey), keyX(tileKey), keyY(tileKey));
    const double unit = tileSizeM(keyZ(tileKey)) / extent;
    tile.roads.reserve(tileUnits.size());
    tile.bounds.reserve(tileUnits.size());
    for (Road road : tileUnits) {
        for (QPointF &p : road.points)
            p = QPointF(corner.x() + p.x() * unit, corner.y() - p.y() * unit);
        tile.bounds.append(road.points.boundingRect());
        tile.roads.append(std::move(road));
    }
    return tile;
}

RoadNetwork::Tile *RoadNetwork::loaded(quint64 tileKey) {
    const auto it = m_tiles.find(tileKey);
    if (it != m_tiles.end())
        return &it.value();
    if (m_notOnDisk.contains(tileKey))
        return nullptr;

    QFile file(cachePath(tileKey));
    if (!file.open(QIODevice::ReadOnly)) {
        m_notOnDisk.insert(tileKey);
        return nullptr;
    }
    QDataStream in(&file);
    in.setVersion(QDataStream::Qt_6_0);
    in.setFloatingPointPrecision(QDataStream::SinglePrecision);
    quint32 magic = 0;
    qint64 fetchedMs = 0;
    double extent = 0;
    qint32 count = 0;
    in >> magic >> fetchedMs >> extent >> count;
    QList<Road> roads;
    if (magic == kMagic && in.status() == QDataStream::Ok && count >= 0 && extent > 0) {
        roads.reserve(count);
        for (qint32 i = 0; i < count && in.status() == QDataStream::Ok; ++i) {
            Road road;
            in >> road.kind >> road.oneway >> road.flags >> road.layer >> road.points;
            roads.append(std::move(road));
        }
    }
    if (magic != kMagic || in.status() != QDataStream::Ok || extent <= 0) {
        logger.warning(QStringLiteral("Unreadable road cache %1").arg(file.fileName()));
        m_notOnDisk.insert(tileKey);
        return nullptr;
    }
    return &m_tiles.insert(tileKey, tileFrom(tileKey, extent, roads, fetchedMs)).value();
}

void RoadNetwork::want(double latitude, double longitude) {
    const int cx = tileX(longitude, kZoom);
    const int cy = tileY(latitude, kZoom);
    const quint64 centre = tileKey(kZoom, cx, cy);
    if (centre == m_centre)
        return;
    m_centre = centre;

    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    QList<quint64> missing;
    QList<quint64> stale;
    // The car's own tile first, then the ring round it.
    for (int ring = 0; ring <= 1; ++ring) {
        for (int dx = -ring; dx <= ring; ++dx) {
            for (int dy = -ring; dy <= ring; ++dy) {
                if (std::max(std::abs(dx), std::abs(dy)) != ring)
                    continue;
                const quint64 k = tileKey(kZoom, cx + dx, cy + dy);
                Tile *tile = loaded(k);
                if (!tile) {
                    missing.append(k);
                    continue;
                }
                tile->wantedMs = now;
                if (now - tile->fetchedMs > kRefreshMs)
                    stale.append(k);
            }
        }
    }
    // Only what is round the car now: a tile wanted on the way here and still not fetched is
    // behind it.
    m_queue = missing + stale;
    forgetUnwanted();
    pump();
}

QList<Road> RoadNetwork::near(QPointF merc, double radius) const {
    QList<Road> out;
    const QRectF box(merc.x() - radius, merc.y() - radius, 2 * radius, 2 * radius);
    const double size = tileSizeM(kZoom);
    const int x0 = int(std::floor((box.left() + kWorldM / 2) / size));
    const int x1 = int(std::floor((box.right() + kWorldM / 2) / size));
    // Tile rows count south; projected metres count north.
    const int y0 = int(std::floor((kWorldM / 2 - box.bottom()) / size));
    const int y1 = int(std::floor((kWorldM / 2 - box.top()) / size));
    for (int x = x0; x <= x1; ++x) {
        for (int y = y0; y <= y1; ++y) {
            const auto it = m_tiles.constFind(tileKey(kZoom, x, y));
            if (it == m_tiles.constEnd())
                continue;
            for (qsizetype i = 0; i < it->roads.size(); ++i) {
                if (overlaps(it->bounds[i], box))
                    out.append(it->roads[i]);
            }
        }
    }
    return out;
}

void RoadNetwork::fetchIndex() {
    if (m_indexBusy)
        return;
    m_indexBusy = true;
    QNetworkReply *reply = m_network->get(request(QString::fromLatin1(kIndexUrl)));
    connect(reply, &QNetworkReply::finished, this, [this, reply]() {
        reply->deleteLater();
        m_indexBusy = false;
        const QJsonArray tiles = QJsonDocument::fromJson(reply->readAll()).object()
                                     .value(QStringLiteral("tiles")).toArray();
        const QString url = tiles.isEmpty() ? QString() : tiles.first().toString();
        if (reply->error() != QNetworkReply::NoError || !url.contains(QStringLiteral("{z}"))) {
            logger.warning(QStringLiteral("Road tile index unavailable (%1)").arg(reply->errorString()));
            retryLater();
            return;
        }
        m_template = url;
        m_templateMs = QDateTime::currentMSecsSinceEpoch();
        logger.info(QStringLiteral("Road tiles from %1").arg(url));
        pump();
    });
}

void RoadNetwork::pump() {
    if (m_retry.isActive())
        return;
    if (m_template.isEmpty()) {
        if (!m_queue.isEmpty())
            fetchIndex();
        return;
    }
    while (m_inFlight.size() < kConcurrent && !m_queue.isEmpty()) {
        const quint64 k = m_queue.takeFirst();
        if (m_inFlight.contains(k))
            continue;
        QString url = m_template;
        url.replace(QStringLiteral("{z}"), QString::number(keyZ(k)))
            .replace(QStringLiteral("{x}"), QString::number(keyX(k)))
            .replace(QStringLiteral("{y}"), QString::number(keyY(k)));
        QNetworkReply *reply = m_network->get(request(url));
        m_inFlight.insert(k);
        connect(reply, &QNetworkReply::finished, this, [this, reply, k]() { onTile(reply, k); });
    }
}

void RoadNetwork::onTile(QNetworkReply *reply, quint64 tileKey) {
    reply->deleteLater();
    m_inFlight.remove(tileKey);
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();

    if (reply->error() == QNetworkReply::NoError && (status == 200 || status == 204)) {
        bool ok = true;
        // 204: a tile with nothing in it, open sea.
        const vectortile::Layer layer = status == 204 ? vectortile::Layer{}
                                                      : vectortile::readLayer(reply->readAll(), kLayer, &ok);
        if (ok) {
            const QRectF inside(0, 0, layer.extent, layer.extent);
            QList<Road> roads;
            for (const vectortile::Feature &feature : layer.features) {
                Road road;
                if (!roadmesh::fromFeature(feature, &road))
                    continue;
                // Cut to the tile itself: its neighbour holds the rest, and a line in both
                // would be drawn twice.
                for (const QPolygonF &part : feature.parts) {
                    for (QPolygonF &piece : roadmesh::clip(part, inside)) {
                        Road r = road;
                        r.points = std::move(piece);
                        roads.append(std::move(r));
                    }
                }
            }
            const qint64 now = QDateTime::currentMSecsSinceEpoch();
            QSaveFile file(cachePath(tileKey));
            if (file.open(QIODevice::WriteOnly)) {
                QDataStream out(&file);
                out.setVersion(QDataStream::Qt_6_0);
                out.setFloatingPointPrecision(QDataStream::SinglePrecision);
                out << kMagic << now << layer.extent << qint32(roads.size());
                for (const Road &road : std::as_const(roads))
                    out << road.kind << road.oneway << road.flags << road.layer << road.points;
                if (!file.commit())
                    logger.warning(QStringLiteral("Could not write %1").arg(file.fileName()));
            }
            m_tiles.insert(tileKey, tileFrom(tileKey, layer.extent, roads, now));
            m_notOnDisk.remove(tileKey);
            m_backoffMs = 0;
            logger.info(QStringLiteral("Roads fetched | tile=%1 roads=%2").arg(tileName(tileKey)).arg(roads.size()));
            ++m_revision;
            emit revisionChanged();
            pump();
            return;
        }
        logger.warning(QStringLiteral("Unreadable road tile %1").arg(tileName(tileKey)));
    }

    m_queue.prepend(tileKey);
    // The data's version in the URL is retired weekly: a tile gone means asking the index again.
    if ((status == 404 || status == 410)
        && QDateTime::currentMSecsSinceEpoch() - m_templateMs > kFreshIndexMs) {
        logger.info(QStringLiteral("Road tile %1 gone (HTTP %2) — asking the index again")
                        .arg(tileName(tileKey), QString::number(status)));
        m_template.clear();
        fetchIndex();
        return;
    }
    logger.warning(QStringLiteral("Roads for tile %1 failed (HTTP %2: %3)")
                       .arg(tileName(tileKey), QString::number(status), reply->errorString()));
    retryLater();
}

void RoadNetwork::retryLater() {
    m_backoffMs = m_backoffMs == 0 ? kMinBackoffMs : std::min(m_backoffMs * 2, kMaxBackoffMs);
    logger.info(QStringLiteral("Road tiles: next try in %1 s").arg(m_backoffMs / 1000));
    m_retry.start(m_backoffMs);
}

void RoadNetwork::forgetUnwanted() {
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    m_tiles.removeIf([now](const auto &it) { return now - it.value().wantedMs > kForgetMs; });
}
