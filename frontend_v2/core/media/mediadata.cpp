#include "mediadata.hh"

#include "../logger.hh"
#include "../protocol.hh"
#include "../serverclient.hh"

#include <QColor>
#include <QDataStream>
#include <QFutureWatcher>
#include <QHash>
#include <QIODevice>
#include <QNetworkAccessManager>
#include <QNetworkDiskCache>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QStandardPaths>
#include <QTimer>
#include <QVector3D>
#include <QtConcurrent>

#include <algorithm>
#include <cmath>
#include <limits>
#include <random>
#include <utility>

namespace {
const Logger logger = Logger::get("media");

// A cover is ~25-150 kB, so this keeps several hundred.
constexpr qint64 kCoverCacheBytes = 50LL * 1024 * 1024;
// Without a byte for this long, a cover fetch gives up.
constexpr int kCoverTimeoutMs = 20 * 1000;
// Covers loaded ahead of a skip, either way. The backend sends as many of Spotify's
// queue (_NEXT_ITEMS in media_service/spotify_player.py).
constexpr int kCoversAhead = 5;
constexpr int kCoversBack = 3;
// Decoded covers kept in memory, 1-2 MB each: those, the one shown and the one wanted.
constexpr int kMemoryCovers = kCoversAhead + kCoversBack + 2;
// Played tracks remembered for skipping back, a few hundred bytes each.
constexpr int kPlayedItems = 50;
// Back, further than this into a Spotify track, starts it over.
constexpr int kSpotifyRestartAfterMs = 5000;
// Past the backend's own limits for a command to take: _SETTLE_LIMIT_S at Spotify,
// PLAY_LIMIT_S for the radio.
constexpr int kAnswerTimeoutMs = 10 * 1000;

QString coverArtIdOf(const QString &id) {
    return QStringLiteral("image://media/") + id;
}

// A payload that is one len(2B) + UTF-8 string; false (out untouched) when truncated.
bool readLenString(const QByteArray &payload, QString &out) {
    QDataStream stream(payload);
    stream.setByteOrder(QDataStream::BigEndian);
    return protocol::readString(stream, out);
}

quint32 readU32(const QByteArray &payload) {
    QDataStream stream(payload);
    stream.setByteOrder(QDataStream::BigEndian);
    quint32 value = 0;
    stream >> value;
    return value;
}
}  // namespace

MediaData::MediaData(ServerClient *server, std::shared_ptr<MediaImageCache> cache, QObject *parent)
    : QObject(parent), m_server(server), m_cache(std::move(cache)),
      m_network(new QNetworkAccessManager(this)), m_answerTimeout(new QTimer(this)) {
    auto *diskCache = new QNetworkDiskCache(m_network);
    diskCache->setCacheDirectory(QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation)
                                 + QStringLiteral("/Tesla-Homedash/covers"));
    diskCache->setMaximumCacheSize(kCoverCacheBytes);
    m_network->setCache(diskCache);

    m_answerTimeout->setSingleShot(true);
    m_answerTimeout->setInterval(kAnswerTimeoutMs);
    connect(m_answerTimeout, &QTimer::timeout, this, [this]() {
        logger.warning(QStringLiteral("The backend did not answer a media command | request=%1")
                           .arg(m_lastRequest));
        settle(true, true);
    });

    connect(server, &ServerClient::packetReceived, this, &MediaData::onPacket);
    connect(server, &ServerClient::connectedChanged, this, [this]() {
        if (!m_server->connected()) {
            // Its answers are lost with the connection.
            settle(true, true);
            return;
        }
        // The backend forgets a watcher with its connection.
        if (spectrumWatched()) {
            sendSpectrumWatch();
        }
    });
}

void MediaData::onPacket(quint8 type, const QByteArray &payload) {
    switch (type) {
        case protocol::MEDIA_STREAM_IMAGE_URL: {
            QString value;
            if (readLenString(payload, value)) {
                m_reported.cover = QUrl(value);
                followReported(true);
            }
            break;
        }
        case protocol::MEDIA_STREAM_NAME: {
            QString value;
            if (readLenString(payload, value)) {
                if (value != m_reported.title) {
                    // Its own comes after, if it has one.
                    m_reported.cover.clear();
                }
                m_reported.title = value;
                // A station is nothing but its name.
                followReported(m_mediaType == protocol::MEDIA_TYPE_RADIO);
            }
            break;
        }
        case protocol::MEDIA_STREAM_ARTISTS: {
            QString value;
            if (readLenString(payload, value)) {
                m_reported.artists = value;
                followReported(false);
            }
            break;
        }
        case protocol::MEDIA_STREAM_PROGRESS:
            if (payload.size() >= 4) {
                m_reportedProgressMs = static_cast<int>(readU32(payload));
                followReported(true);
                if (m_pendingSkip == 0) {
                    setProgressMs(m_reportedProgressMs);
                }
            }
            break;
        case protocol::MEDIA_STREAM_DURATION:
            if (payload.size() >= 4) {
                m_reported.durationMs = static_cast<int>(readU32(payload));
                followReported(false);
            }
            break;
        case protocol::MEDIA_COMMAND_DONE:
            // In a burst only the latest one's: the state it leads to is still to come
            // when an earlier one is answered.
            if (payload.size() >= 4) {
                const quint32 request = readU32(payload);
                settle(request == m_pendingSkip, request == m_pendingPlaying);
            }
            break;
        case protocol::MEDIA_IS_PLAYING:
            if (!payload.isEmpty()) {
                m_reportedPlaying = static_cast<quint8>(payload.at(0)) == 1;
                if (m_pendingPlaying == 0) {
                    setIsPlaying(m_reportedPlaying);
                }
            }
            break;
        case protocol::MEDIA_STREAM_TYPE:
            if (!payload.isEmpty()) {
                setMediaType(static_cast<quint8>(payload.at(0)));
            }
            break;
        case protocol::MEDIA_NEXT: {
            QDataStream stream(payload);
            stream.setByteOrder(QDataStream::BigEndian);
            quint8 count = 0;
            stream >> count;
            QList<MediaItem> items;
            for (int i = 0; i < count; i++) {
                MediaItem item;
                QString cover;
                quint32 durationMs = 0;
                if (protocol::readString(stream, item.title) && protocol::readString(stream, item.artists)
                        && protocol::readString(stream, cover)) {
                    stream >> durationMs;
                }
                if (stream.status() != QDataStream::Ok || item.isNull()) {
                    logger.warning(QStringLiteral("MEDIA_NEXT cut short | bytes=%1 items=%2 of %3")
                                       .arg(payload.size()).arg(i).arg(count));
                    break;
                }
                item.cover = QUrl(cover);
                item.durationMs = static_cast<int>(durationMs);
                items.append(item);
            }
            setUpcoming(items);
            break;
        }
        case protocol::MEDIA_SPECTRUM: {
            const int count = payload.isEmpty() ? 0 : static_cast<quint8>(payload.at(0));
            if (!spectrumWatched() || payload.size() < 1 + count) {
                break;
            }
            QList<qreal> levels;
            levels.reserve(count);
            for (int i = 1; i <= count; i++) {
                levels.append(static_cast<quint8>(payload.at(i)) / 255.0);
            }
            setSpectrum(levels);
            break;
        }
        default:
            break;  // not ours — other datahandlers consume their own types
    }
}

// Shows the item the backend reports, unless a skip is pending. `whole` says all of it but
// its cover has come, so the items either side can move with it: a name, its artists and
// its duration come before the cover and the progress. `direction` is moveTo()'s.
void MediaData::followReported(bool whole, int direction) {
    if (m_pendingSkip != 0) {
        return;
    }
    const int moved = whole ? moveTo(m_reported, direction) : 0;
    if (moved != 0) {
        setCoverDirection(moved);
    }
    setTitle(m_reported.title);
    setArtists(m_reported.artists);
    setDurationMs(m_reported.durationMs);
    if (whole && m_placed.cover != m_item.cover) {
        wantCover(m_placed.cover);
    }
    if (moved != 0) {
        emit nextChanged();
        loadNeighbourCovers();
    }
}

// Makes `item` the current one and moves the items either side along with it. Returns the
// way it went, 1 or -1, or 0 when it was the current one already. An item not among them
// leaves nothing known that way, and counts as having gone `direction`.
int MediaData::moveTo(const MediaItem &item, int direction) {
    if (item.isNull()) {
        return 0;
    }
    if (item.isSameAs(m_placed)) {
        if (item.cover.isValid()) {
            m_placed = item;
        }
        return 0;
    }
    const MediaItem from = std::exchange(m_placed, item);
    const auto take = [this](const MediaItem &listed) {
        if (!m_placed.cover.isValid()) {
            m_placed.cover = listed.cover;
        }
    };
    const auto indexIn = [&item](const QList<MediaItem> &items) {
        const auto it = std::find_if(items.cbegin(), items.cend(), [&item](const MediaItem &other) {
            return other.isSameAs(item);
        });
        return it == items.cend() ? -1 : static_cast<int>(it - items.cbegin());
    };
    const int ahead = indexIn(m_upcoming);

    if (m_mediaType == protocol::MEDIA_TYPE_RADIO) {
        if (ahead < 0) {
            m_upcoming.clear();
            return direction;
        }
        take(m_upcoming.at(ahead));
        const bool nearerAhead = ahead * 2 < m_upcoming.size();
        QList<MediaItem> ring = m_upcoming.mid(ahead + 1);
        if (!from.isNull()) {
            ring.append(from);
        }
        ring.append(m_upcoming.first(ahead));
        m_upcoming = ring;
        return nearerAhead ? 1 : -1;
    }

    // Both ways when two tracks alternate, so the way asked for is looked at first.
    const int behind = indexIn(m_played);
    if (behind >= 0 && (direction < 0 || ahead < 0)) {
        take(m_played.at(behind));
        QList<MediaItem> after = m_played.mid(behind + 1);
        after.append(from);
        m_upcoming = after + m_upcoming;
        m_played.resize(behind);
        return -1;
    }
    if (ahead < 0 && direction < 0) {
        if (!from.isNull()) {
            m_upcoming.prepend(from);
        }
        m_played.clear();
        return -1;
    }
    if (ahead < 0 && !m_upcoming.isEmpty()) {
        // Not what was to come: a jump, to another playlist say, with its own past.
        m_upcoming.clear();
        m_played.clear();
        return 1;
    }
    if (!from.isNull()) {
        m_played.append(from);
    }
    if (ahead >= 0) {
        take(m_upcoming.at(ahead));
        m_played.append(m_upcoming.first(ahead));
        m_upcoming.remove(0, ahead + 1);
    }
    if (m_played.size() > kPlayedItems) {
        m_played.remove(0, m_played.size() - kPlayedItems);
    }
    return 1;
}

// The item a skip that way brings, null when it is not known.
MediaItem MediaData::neighbour(int direction) const {
    if (direction > 0) {
        return m_upcoming.value(0);
    }
    const QList<MediaItem> &before =
        m_mediaType == protocol::MEDIA_TYPE_RADIO ? m_upcoming : m_played;
    return before.value(before.size() - 1);
}

void MediaData::setUpcoming(QList<MediaItem> items) {
    if (m_pendingSkip != 0) {
        // Read before the skip or after it, there is no telling which.
        m_asksNextAfterSkip = true;
        return;
    }
    const auto current = std::find_if(items.cbegin(), items.cend(), [this](const MediaItem &item) {
        return item.isSameAs(m_placed);
    });
    if (m_mediaType == protocol::MEDIA_TYPE_RADIO) {
        // Every station, from the one after the backend's: turned to start after ours.
        if (current != items.cend()) {
            const auto at = current - items.cbegin();
            items = items.mid(at + 1) + items.first(at);
        }
    } else if (current != items.cend() && current == items.cbegin()) {
        // The queue lags a track change: its first is the one that has started.
        items.removeFirst();
    }
    // Still nothing: MediaCover asks again whenever this empties.
    if (items.isEmpty() && m_upcoming.isEmpty()) {
        return;
    }
    m_upcoming = items;
    emit nextChanged();
    loadNeighbourCovers();
}

// Makes a cover the current item's: shown at once when it is in memory, else when loaded.
// Without one the picture shown stays.
void MediaData::wantCover(const QUrl &url) {
    m_item.cover = url;
    if (m_covers.contains(url)) {
        showCover(url);
    } else {
        loadCover(url);
    }
}

// Fetches and decodes a cover into memory, and shows it if it is wanted by then.
// A load is never cancelled: one the backend has moved past is a neighbour now.
void MediaData::loadCover(const QUrl &url) {
    if (!url.isValid() || m_covers.contains(url) || m_coverLoads.contains(url)) {
        return;
    }
    m_coverLoads.insert(url);

    QNetworkRequest request(url);
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("Tesla-Homedash/1.0"));
    request.setTransferTimeout(kCoverTimeoutMs);
    // A cover URL names one picture for good (Spotify's are content hashes), so a
    // cached copy is served without asking the server again.
    request.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::PreferCache);
    QNetworkReply *reply = m_network->get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply, url]() {
        reply->deleteLater();
        // The picture shown stays, as it would for a cover the backend could not name.
        if (reply->error() != QNetworkReply::NoError) {
            dropCover(url);
            logger.warning(QStringLiteral("Cover art fetch failed | url=%1 error=%2")
                               .arg(url.toString(), reply->errorString()));
            return;
        }
        auto *watcher = new QFutureWatcher<DecodedCover>(this);
        connect(watcher, &QFutureWatcher<DecodedCover>::finished, this, [this, watcher, url]() {
            watcher->deleteLater();
            const DecodedCover result = watcher->result();
            if (result.image.isNull()) {
                dropCover(url);
                logger.warning(QStringLiteral("Cover art decode produced a null image | url=%1")
                                   .arg(url.toString()));
                return;
            }
            m_coverLoads.remove(url);
            keepCover(url, result);
            if (url == m_item.cover) {
                showCover(url);
            }
        });
        // Decode to QImage (thread-safe) off the GUI thread — never a QPixmap on a
        // worker (QPixmap is GUI-thread-only). The same worker pass also runs the
        // k-means dominant-colour extraction so the card gradient never blocks the
        // GUI thread. The provider serves the QImage; the colours drive the gradients.
        watcher->setFuture(QtConcurrent::run([bytes = reply->readAll()]() {
            DecodedCover out;
            out.id = QString::number(qHash(bytes));
            out.image.loadFromData(bytes);
            computeCoverColors(out);
            return out;
        }));
    });
}

// Ends a load that brought no picture.
void MediaData::dropCover(const QUrl &url) {
    m_coverLoads.remove(url);
    if (url == m_item.cover) {
        setCoverWaits(false);
    }
}

void MediaData::keepCover(const QUrl &url, const DecodedCover &cover) {
    m_cache->put(cover.id, cover.image);
    m_covers.insert(url, {cover.id, cover.color, cover.palette});
    m_coverUse.removeOne(url);
    m_coverUse.append(url);

    // The least recently used goes first, never one that is shown, wanted or next to it.
    const QList<QUrl> kept = neighbourCovers() << m_coverUrl << m_item.cover;
    for (int i = 0; m_covers.size() > kMemoryCovers && i < m_coverUse.size();) {
        const QUrl old = m_coverUse.at(i);
        if (kept.contains(old)) {
            i++;
            continue;
        }
        m_coverUse.removeAt(i);
        const QString id = m_covers.take(old).id;
        // Two URLs can share one picture.
        const bool shared = std::any_of(m_covers.cbegin(), m_covers.cend(),
                                        [&id](const MemoryCover &other) { return other.id == id; });
        if (!shared) {
            m_cache->remove(id);
        }
    }
}

void MediaData::showCover(const QUrl &url) {
    const MemoryCover cover = m_covers.value(url);
    m_coverUse.removeOne(url);
    m_coverUse.append(url);
    m_coverUrl = url;
    const bool waited = std::exchange(m_coverWaits, false);
    const QString id = coverArtIdOf(cover.id);
    // Two URLs can serve the picture already shown.
    if (id != m_coverArtId) {
        m_coverArtId = id;
        emit coverArtIdChanged();
        setDominantColor(cover.color);
        setPalette(cover.palette);
    }
    if (waited) {
        emit coverWaitsChanged();
    }
}

// The covers of the items a few skips either way bring, nearest first.
QList<QUrl> MediaData::neighbourCovers() const {
    const QList<MediaItem> &before =
        m_mediaType == protocol::MEDIA_TYPE_RADIO ? m_upcoming : m_played;
    QList<QUrl> covers;
    for (int i = 0; i < std::min<int>(kCoversAhead, m_upcoming.size()); i++) {
        covers.append(m_upcoming.at(i).cover);
    }
    for (int i = 1; i <= std::min<int>(kCoversBack, before.size()); i++) {
        covers.append(before.at(before.size() - i).cover);
    }
    return covers;
}

void MediaData::loadNeighbourCovers() {
    const QList<QUrl> covers = neighbourCovers();
    for (const QUrl &url : covers) {
        loadCover(url);
    }
}

void MediaData::setCoverDirection(int value) {
    if (m_coverDirection == value) {
        return;
    }
    m_coverDirection = value;
    emit coverDirectionChanged();
}

void MediaData::setCoverWaits(bool value) {
    if (m_coverWaits == value) {
        return;
    }
    m_coverWaits = value;
    emit coverWaitsChanged();
}

void MediaData::setTitle(const QString &value) {
    if (m_item.title == value) {
        return;
    }
    m_item.title = value;
    emit titleChanged();
}

void MediaData::setArtists(const QString &value) {
    if (m_item.artists == value) {
        return;
    }
    m_item.artists = value;
    emit artistsChanged();
}

// Announced even when the value repeats: the seek bar runs on its own clock in between,
// and has to come back to it.
void MediaData::setProgressMs(int value) {
    m_progressMs = value;
    emit progressMsChanged();
}

void MediaData::setDurationMs(int value) {
    if (m_item.durationMs == value) {
        return;
    }
    m_item.durationMs = value;
    emit durationMsChanged();
}

void MediaData::setIsPlaying(bool value) {
    if (m_isPlaying == value) {
        return;
    }
    m_isPlaying = value;
    emit isPlayingChanged();
}

void MediaData::setMediaType(int value) {
    if (m_mediaType == value) {
        return;
    }
    m_mediaType = value;
    // The other player's neighbours, and commands it will not answer for any more.
    m_pendingSkip = 0;
    m_lostSkips = 0;
    m_pendingPlaying = 0;
    m_asksNextAfterSkip = false;
    m_answerTimeout->stop();
    m_placed = {};
    m_upcoming.clear();
    m_played.clear();
    emit mediaTypeChanged();
    emit nextChanged();
    setCoverWaits(false);

    // Radio only sends name/image/play-state, so clear the Spotify-only fields
    // on a switch to radio — otherwise stale track metadata bleeds across.
    if (value == protocol::MEDIA_TYPE_RADIO) {
        m_reported.artists.clear();
        m_reported.durationMs = 0;
        m_reportedProgressMs = 0;
        setProgressMs(0);
    }
    followReported(false);
    setIsPlaying(m_reportedPlaying);
}

// Sends a command the backend answers with its number, which this returns.
quint32 MediaData::sendCommand(quint8 type, const QByteArray &argument) {
    QByteArray payload;
    QDataStream stream(&payload, QIODevice::WriteOnly);
    stream.setByteOrder(QDataStream::BigEndian);
    stream << ++m_lastRequest;
    m_server->sendPacket(protocol::frame(type, payload + argument));
    m_answerTimeout->start();
    return m_lastRequest;
}

// Ends the wait for the latest skip, the latest pause or play, or both, where there is one.
void MediaData::settle(bool skip, bool playing) {
    if (playing && m_pendingPlaying != 0) {
        m_pendingPlaying = 0;
        setIsPlaying(m_reportedPlaying);
    }
    if (skip && m_pendingSkip != 0) {
        settleSkip();
    }
    if (m_pendingSkip == 0 && m_pendingPlaying == 0) {
        m_answerTimeout->stop();
    }
}

void MediaData::skipForward() {
    skip(protocol::MEDIA_SKIP, 1);
}

void MediaData::skipBackward() {
    if (m_mediaType == protocol::MEDIA_TYPE_SPOTIFY && m_progressMs > kSpotifyRestartAfterMs) {
        setProgress(0);
        return;
    }
    skip(protocol::MEDIA_SKIP_BACKWARD, -1);
}

// Asks for a skip and shows what it should bring at once. From here to settleSkip() the
// backend's reports are only noted: they tell of the tracks on the way.
void MediaData::skip(quint8 type, int direction) {
    if (!m_server->connected()) {
        return;
    }
    // Once a pending skip has gone to an item not known, neither is the one after it.
    const MediaItem next = m_lostSkips > 0 ? MediaItem() : neighbour(direction);
    m_lostSkips += next.isNull() ? 1 : 0;
    m_pendingSkip = sendCommand(type);

    logger.info(QStringLiteral("Skip %1 command issued | request=%2 expected=%3")
                    .arg(direction > 0 ? QStringLiteral("forward") : QStringLiteral("backward"))
                    .arg(m_pendingSkip)
                    .arg(next.isNull() ? QStringLiteral("unknown") : next.title));
    setCoverDirection(direction);
    if (next.isNull()) {
        setProgressMs(0);
        setCoverWaits(true);
        return;
    }
    moveTo(next, direction);
    setTitle(next.title);
    setArtists(next.artists);
    setDurationMs(next.durationMs);
    setProgressMs(0);
    wantCover(next.cover);
    if (m_coverUrl != next.cover) {
        setCoverWaits(true);
    }
    emit nextChanged();
    loadNeighbourCovers();
}

// The skip is over: shows what the backend has reported by then, which is nothing new
// when the guess was right, and the item from before the skip when it failed.
void MediaData::settleSkip() {
    m_pendingSkip = 0;
    if (m_lostSkips > 1) {
        // Items not known were skipped past, so what was known lies next to them, not
        // to the one this has come to.
        m_placed = {};
        m_upcoming.clear();
        m_played.clear();
    }
    m_lostSkips = 0;
    followReported(true, m_coverDirection);
    setProgressMs(m_reportedProgressMs);
    if (!m_coverLoads.contains(m_item.cover)) {
        setCoverWaits(false);
    }
    if (std::exchange(m_asksNextAfterSkip, false) && m_server->connected()) {
        requestNext();
    }
}

// Asks for the state wanted rather than a switch, so that the backend need not agree on
// the one it is in: Spotify's lags, and a second tap can come before the first has taken.
void MediaData::pausePlay() {
    if (!m_server->connected()) {
        return;
    }
    setIsPlaying(!m_isPlaying);
    m_pendingPlaying = sendCommand(protocol::MEDIA_PAUSE_PLAY, QByteArray(1, m_isPlaying ? 1 : 0));
    logger.info(QStringLiteral("%1 command issued | request=%2")
                    .arg(m_isPlaying ? QStringLiteral("Play") : QStringLiteral("Pause"))
                    .arg(m_pendingPlaying));
}

void MediaData::setProgress(int ms) {
    QByteArray payload;
    QDataStream stream(&payload, QIODevice::WriteOnly);
    stream.setByteOrder(QDataStream::BigEndian);
    stream << static_cast<quint32>(ms);
    m_server->sendPacket(protocol::frame(protocol::MEDIA_SET_PROGRESS, payload));
    logger.info(QStringLiteral("Seek command issued | position=%1ms").arg(ms));
    setProgressMs(ms);
}

void MediaData::requestNext() {
    if (m_pendingSkip != 0) {
        m_asksNextAfterSkip = true;
        return;
    }
    m_server->sendPacket(protocol::frame(protocol::MEDIA_GET_NEXT));
    logger.debug(QStringLiteral("Next track requested"));
}

void MediaData::setDominantColor(const QColor &value) {
    if (m_dominantColor == value) {
        return;
    }
    m_dominantColor = value;
    emit dominantColorChanged();
}

void MediaData::setPalette(const QVariantList &value) {
    if (m_palette == value) {
        return;
    }
    m_palette = value;
    emit paletteChanged();
}

void MediaData::setSpectrum(const QList<qreal> &value) {
    m_spectrum = value;
    emit spectrumChanged();
}

void MediaData::retainSpectrum() {
    if (++m_spectrumWatchers > 1) {
        return;
    }
    if (m_server->connected()) {
        sendSpectrumWatch();
    }
}

void MediaData::releaseSpectrum() {
    if (m_spectrumWatchers == 0) {
        logger.warning(QStringLiteral("releaseSpectrum() without a matching retainSpectrum()"));
        return;
    }
    if (--m_spectrumWatchers > 0) {
        return;
    }
    if (m_server->connected()) {
        sendSpectrumWatch();
    }
    setSpectrum({});
}

void MediaData::sendSpectrumWatch() {
    m_server->sendPacket(protocol::frame(protocol::MEDIA_SPECTRUM_WATCH,
                                         QByteArray(1, spectrumWatched() ? 1 : 0)));
}

void MediaData::computeCoverColors(DecodedCover &cover) {
    // k-means on the album art with a hue/value gate that biases against
    // yellow and brown. Ported verbatim from the Widgets MediaPlayerCard
    // (RNG seed 69420, gating, scoring) — these inputs define the dashboard's
    // visual identity and must not change; the palette is drawn from the same
    // clusters after the dominant colour is chosen. Runs on a worker thread.
    const QImage image = cover.image.convertToFormat(QImage::Format_RGB888);

    const int img_width = image.width();
    const int img_height = image.height();
    int k = 5;
    QVector<QVector3D> samples;

    auto scan = [&](bool vibrant_only) {
        samples.clear();
        for (int y = 0; y < img_height; y++) {
            const uchar *line = image.constScanLine(y);
            for (int x = 0; x < img_width; x++) {
                const float r = line[x * 3];
                const float g = line[x * 3 + 1];
                const float b = line[x * 3 + 2];

                if (vibrant_only) {
                    const float max_c = std::max({r, g, b});
                    const float min_c = std::min({r, g, b});
                    const float v = max_c / 255.0f;
                    const float s = (max_c > 0) ? (max_c - min_c) / max_c : 0.0f;
                    if (s < 0.35f || v < 0.25f || v > 0.95f) continue;
                }

                samples.emplace_back(r, g, b);
            }
        }
    };

    scan(true);
    if (samples.size() < k) {
        scan(false);
    }

    // Degenerate art (e.g. a 0-pixel decode) leaves no samples. Bail out with
    // the default gradient blue rather than building a distribution over an
    // empty range (size()-1 underflows → out-of-bounds indexing / UB).
    if (samples.isEmpty()) {
        cover.color = QColor(0x1E, 0x3A, 0x8A);
        return;
    }

    QVector<QVector3D> centers;
    centers.reserve(k);

    std::mt19937 random_engine{69420};
    std::uniform_int_distribution<> distribution(0, samples.size() - 1);

    centers.push_back(samples[distribution(random_engine)]);
    for (int i = 1; i < k; i++) {
        QVector<float> distances(samples.size());
        float total = 0.0f;
        for (int j = 0; j < samples.size(); j++) {
            float min_dist = std::numeric_limits<float>::max();
            for (const QVector3D &c : centers) {
                float d = (samples[j] - c).lengthSquared();
                if (d < min_dist) min_dist = d;
            }
            distances[j] = min_dist;
            total += min_dist;
        }
        std::uniform_real_distribution<float> real_dist(0.0f, total);
        float threshold = real_dist(random_engine);
        float cumulative = 0.0f;
        int chosen = samples.size() - 1;
        for (int j = 0; j < samples.size(); j++) {
            cumulative += distances[j];
            if (cumulative >= threshold) { chosen = j; break; }
        }
        centers.push_back(samples[chosen]);
    }

    QVector<int> counts(k, 0);

    for (int i = 0; i < 10; i++) {
        QVector<QVector3D> new_centers(k, QVector3D(0, 0, 0));
        std::fill(counts.begin(), counts.end(), 0);

        for (const QVector3D &pixel : samples) {
            float best_distance = std::numeric_limits<float>::max();
            int best_index = 0;

            for (int ci = 0; ci < k; ci++) {
                float distance = (pixel - centers[ci]).lengthSquared();
                if (distance < best_distance) {
                    best_distance = distance;
                    best_index = ci;
                }
            }

            new_centers[best_index] += pixel;
            counts[best_index]++;
        }

        for (int ci = 0; ci < k; ci++) {
            if (counts[ci] > 0) {
                new_centers[ci] /= counts[ci];
            } else {
                new_centers[ci] = samples[distribution(random_engine)];
            }
        }

        centers = new_centers;
    }

    struct ClusterInfo {
        int count;
        QVector3D center;
    };

    QVector<ClusterInfo> info;
    info.reserve(k);

    for (int ci = 0; ci < k; ci++) {
        info.push_back({counts[ci], centers[ci]});
    }

    std::sort(info.begin(), info.end(), [](const ClusterInfo &a, const ClusterInfo &b) {
        return a.count > b.count;
    });

    auto color_of = [](const ClusterInfo &c) {
        return QColor(
            std::clamp<int>(c.center.x(), 0, 255),
            std::clamp<int>(c.center.y(), 0, 255),
            std::clamp<int>(c.center.z(), 0, 255)
        );
    };
    auto shunned = [](const QColor &color) {
        const int hue = color.hsvHue();
        if (hue == -1)
            return false;
        return (hue >= 45 && hue <= 65)                               // yellow (light or bright)
            || (hue >= 10 && hue <= 40 && color.valueF() < 0.60f);    // brown
    };

    int best_index = 0;
    float best_score = -1.0f;

    for (int i = 0; i < info.size(); i++) {
        const QColor color = color_of(info[i]);
        float score = color.hsvSaturationF() * color.valueF();
        if (shunned(color))
            score *= 0.2f;
        if (score > best_score) {
            best_score = score;
            best_index = i;
        }
    }

    cover.color = color_of(info[best_index]);

    // The rest of the palette, largest share first. Each colour takes a part of the
    // backdrop, so a speck in the art (under min_share of the samples) does not get
    // one; nor does a grey, a near-black, or a yellow or brown, which darken to mud.
    // k-means splits a large flat area into near-twins (JPEG noise), so a cluster
    // within min_distance (RGB, 0-255) of a colour already taken is the same colour.
    constexpr float min_share = 0.1f;
    constexpr float min_distance = 60.0f;
    constexpr int palette_size = 3;
    QVector<QVector3D> taken{info[best_index].center};
    cover.palette = {cover.color};
    for (int i = 0; i < info.size() && cover.palette.size() < palette_size; i++) {
        const QColor color = color_of(info[i]);
        const bool twin = std::any_of(taken.cbegin(), taken.cend(), [&](const QVector3D &t) {
            return (t - info[i].center).length() < min_distance;
        });
        if (twin || info[i].count < min_share * samples.size()
                || color.hsvSaturationF() < 0.2f || color.valueF() < 0.15f || shunned(color))
            continue;
        taken.append(info[i].center);
        cover.palette.append(color);
    }
}
