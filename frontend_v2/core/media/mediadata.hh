#ifndef FRONTEND_V2_MEDIADATA_HH
#define FRONTEND_V2_MEDIADATA_HH

#include <QByteArray>
#include <QColor>
#include <QImage>
#include <QHash>
#include <QList>
#include <QObject>
#include <QSet>
#include <QString>
#include <QUrl>
#include <QVariantList>
#include <memory>

#include "mediaimagecache.hh"

class QNetworkAccessManager;
class QTimer;
class ServerClient;

// A track or a station; one without a title is none.
struct MediaItem {
    QString title;
    // Empty for a station.
    QString artists;
    // Empty when it has none, or it is not known.
    QUrl cover;
    int durationMs = 0;

    bool isNull() const { return title.isEmpty(); }
    bool isSameAs(const MediaItem &other) const {
        return title == other.title && artists == other.artists;
    }
};

// Result of the off-thread cover-art decode: the image, its content-hash id and
// its k-means colours, computed together in one worker pass.
struct DecodedCover {
    QString id;
    QImage image;
    QColor color;
    QVariantList palette;
};

/**
 * MediaData — the single media datahandler, exposed to QML as the `Media`
 * singleton. Assembles a coherent "now playing" object from the independent
 * media packets (title, artists, progress, duration, play-state, media-type)
 * and bridges cover art to QML through a MediaImageProvider.
 *
 * Cover art arrives as a URL (MEDIA_STREAM_IMAGE_URL) and is fetched here, through
 * a disk cache, and decoded off the GUI thread. A few decoded covers stay in
 * memory, among them those of the items either side of the current one.
 *
 * A skip, a pause and a play show at once: a skip moves along the items known to lie
 * either side. What the backend reports counts again from its MEDIA_COMMAND_DONE on
 * (core/CLAUDE.md).
 */
class MediaData : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString title READ title NOTIFY titleChanged)
    Q_PROPERTY(QString artists READ artists NOTIFY artistsChanged)
    Q_PROPERTY(int progressMs READ progressMs NOTIFY progressMsChanged)
    Q_PROPERTY(int durationMs READ durationMs NOTIFY durationMsChanged)
    Q_PROPERTY(bool isPlaying READ isPlaying NOTIFY isPlayingChanged)
    // 0 = none, 1 = radio, 2 = spotify (protocol MEDIA_TYPE_* values).
    Q_PROPERTY(int mediaType READ mediaType NOTIFY mediaTypeChanged)
    // image://media/<hash> for the current art, or "" before the first image.
    Q_PROPERTY(QString coverArtId READ coverArtId NOTIFY coverArtIdChanged)
    // Which way the latest change of track or station went, for the cover's slide: 1
    // to a next one, -1 to a previous one. Set before the change's other signals.
    Q_PROPERTY(int coverDirection READ coverDirection NOTIFY coverDirectionChanged)
    // A skip's cover is not here yet, because it is not known or still loading. Off
    // before coverArtIdChanged when it comes, and when it turns out none will.
    Q_PROPERTY(bool coverWaits READ coverWaits NOTIFY coverWaitsChanged)
    // Dominant colour of the current cover art (k-means), drives the card
    // gradient. A deep Tesla blue until the first art is decoded.
    Q_PROPERTY(QColor dominantColor READ dominantColor NOTIFY dominantColorChanged)
    // The cover's main colours for the backdrop (MediaBackdrop): dominantColor, then
    // up to two more that each cover a fair share of the art. Empty until the
    // first art is decoded.
    Q_PROPERTY(QVariantList palette READ palette NOTIFY paletteChanged)
    // What plays after the current item, from the backend's last answer to
    // requestNext() and the changes since; empty while nothing is known to be next.
    // The cover is a URL the Media view's card loads itself.
    Q_PROPERTY(QString nextTitle READ nextTitle NOTIFY nextChanged)
    Q_PROPERTY(QString nextArtists READ nextArtists NOTIFY nextChanged)
    Q_PROPERTY(QString nextImageUrl READ nextImageUrl NOTIFY nextChanged)

public:
    MediaData(ServerClient *server, std::shared_ptr<MediaImageCache> cache,
              QObject *parent = nullptr);

    QString title() const { return m_item.title; }
    QString artists() const { return m_item.artists; }
    int progressMs() const { return m_progressMs; }
    int durationMs() const { return m_item.durationMs; }
    bool isPlaying() const { return m_isPlaying; }
    int mediaType() const { return m_mediaType; }
    QString coverArtId() const { return m_coverArtId; }
    int coverDirection() const { return m_coverDirection; }
    bool coverWaits() const { return m_coverWaits; }
    QColor dominantColor() const { return m_dominantColor; }
    QVariantList palette() const { return m_palette; }
    QString nextTitle() const { return m_upcoming.value(0).title; }
    QString nextArtists() const { return m_upcoming.value(0).artists; }
    QString nextImageUrl() const { return m_upcoming.value(0).cover.toString(); }
    // The spectrum of what is playing: band levels 0-1, low to high frequency, new
    // about 30 times a second (spectrumChanged) while it is watched and something
    // plays, a flat frame when it stops. The backend records only while some display
    // watches. Read by SpectrumLevels, MediaSpectrum's C++ half.
    QList<qreal> spectrum() const { return m_spectrum; }
    bool spectrumWatched() const { return m_spectrumWatchers > 0; }

    // Counted like SystemHistory's retain(): the Media view and the equalizer
    // each draw one, and a view coming live overlaps one going.
    void retainSpectrum();
    void releaseSpectrum();

    // Transport controls (frontend -> backend).
    Q_INVOKABLE void skipForward();
    // More than 5 s into a Spotify track this starts the track over instead.
    Q_INVOKABLE void skipBackward();
    Q_INVOKABLE void pausePlay();
    Q_INVOKABLE void setProgress(int ms);
    // Asks the backend what plays next; the answer lands in the next* properties, and
    // its covers are loaded ahead. Each ask reads Spotify's queue, so a caller asks
    // once a track, when it needs it. During a skip the ask waits for its end.
    Q_INVOKABLE void requestNext();

signals:
    void titleChanged();
    void artistsChanged();
    void progressMsChanged();
    void durationMsChanged();
    void isPlayingChanged();
    void mediaTypeChanged();
    void coverArtIdChanged();
    void coverDirectionChanged();
    void coverWaitsChanged();
    void dominantColorChanged();
    void paletteChanged();
    void nextChanged();
    void spectrumChanged();

private slots:
    void onPacket(quint8 type, const QByteArray &payload);

private:
    // A decoded cover kept in memory; its picture is in MediaImageCache under `id`.
    struct MemoryCover {
        QString id;
        QColor color;
        QVariantList palette;
    };

    quint32 sendCommand(quint8 type, const QByteArray &argument = {});
    void settle(bool skip, bool playing);
    void skip(quint8 type, int direction);
    void settleSkip();
    void followReported(bool whole, int direction = 1);
    int moveTo(const MediaItem &item, int direction);
    MediaItem neighbour(int direction) const;
    void setUpcoming(QList<MediaItem> items);

    void wantCover(const QUrl &url);
    void loadCover(const QUrl &url);
    void keepCover(const QUrl &url, const DecodedCover &cover);
    void showCover(const QUrl &url);
    void dropCover(const QUrl &url);
    QList<QUrl> neighbourCovers() const;
    void loadNeighbourCovers();
    void setCoverDirection(int value);
    void setCoverWaits(bool value);
    void setTitle(const QString &value);
    void setArtists(const QString &value);
    void setProgressMs(int value);
    void setDurationMs(int value);
    void setIsPlaying(bool value);
    void setMediaType(int value);
    void setDominantColor(const QColor &value);
    void setPalette(const QVariantList &value);
    void setSpectrum(const QList<qreal> &value);
    void sendSpectrumWatch();

    // k-means colour extraction from cover.image into cover.color and
    // cover.palette, run on the cover-art decode worker.
    static void computeCoverColors(DecodedCover &cover);

    ServerClient *m_server;
    std::shared_ptr<MediaImageCache> m_cache;

    QNetworkAccessManager *m_network;
    QTimer *m_answerTimeout;
    // The URL whose picture is shown; m_item.cover is shown as soon as it is loaded.
    QUrl m_coverUrl;
    QHash<QUrl, MemoryCover> m_covers;
    // m_covers' URLs, least recently shown or loaded first.
    QList<QUrl> m_coverUse;
    // Being fetched or decoded.
    QSet<QUrl> m_coverLoads;

    // What is shown, and what the backend last reported: the same but while a skip
    // is pending, when the shown one is this display's own guess.
    MediaItem m_item;
    int m_progressMs = 0;
    MediaItem m_reported;
    int m_reportedProgressMs = 0;

    // The items either side of m_placed, the current item once it is fully known.
    // Upcoming, nearest first: the head of Spotify's queue, or the radio's other
    // stations all the way round, so the last one is the previous station. Played,
    // Spotify's only, latest last.
    MediaItem m_placed;
    QList<MediaItem> m_upcoming;
    QList<MediaItem> m_played;

    // The numbers of the latest skip and the latest pause or play while the backend has
    // yet to answer them, else 0.
    quint32 m_pendingSkip = 0;
    quint32 m_pendingPlaying = 0;
    quint32 m_lastRequest = 0;
    // Pending skips from the first one on that went to an item not known.
    int m_lostSkips = 0;
    // requestNext() came, or an answer to it was dropped, during a skip.
    bool m_asksNextAfterSkip = false;

    // As with the item, shown and last reported.
    bool m_isPlaying = false;
    bool m_reportedPlaying = false;
    int m_mediaType = 0;
    QString m_coverArtId;
    int m_coverDirection = 1;
    bool m_coverWaits = false;
    QColor m_dominantColor = QColor(0x1E, 0x3A, 0x8A);
    QVariantList m_palette;
    QList<qreal> m_spectrum;
    int m_spectrumWatchers = 0;
};

#endif  // FRONTEND_V2_MEDIADATA_HH
