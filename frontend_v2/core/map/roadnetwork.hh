#ifndef FRONTEND_V2_ROADNETWORK_HH
#define FRONTEND_V2_ROADNETWORK_HH

#include "roadmesh.hh"

#include <QHash>
#include <QList>
#include <QObject>
#include <QRectF>
#include <QSet>
#include <QString>
#include <QTimer>

class QNetworkAccessManager;
class QNetworkReply;

/**
 * RoadNetwork — the roads round the car (QML `Roads`), for the dashboard's 3D car to drive on
 * (`../../items/car/CLAUDE.md`, *Driving*): OpenStreetMap's road lines from OpenFreeMap's vector
 * tiles (the OpenMapTiles schema; free, keyless, unmetered, credited in the README).
 *
 * Tiles are zoom 14, about 1.2 km a side in Finland, the three by three round the car's tile, so
 * the car is always at least a tile from the edge of what is loaded. Each tile is fetched once:
 * its roads — about a tenth of the download — are kept in memory and on disk
 * (`<GenericCacheLocation>/Tesla-Homedash/roads/<z>-<x>-<y>.bin`, an empty tile too) and fetched
 * again only when half a year old, so roads driven every day cost no request after the first
 * drive. A tile no one has wanted for ten minutes leaves memory.
 *
 * Not Overpass, which the place names use: its two public servers took 13–31 s over a road tile
 * when they answered at all, where OpenFreeMap's CDN answers in 50 ms — and a car on a road the
 * cache does not hold needs the tile before it gets there. The tile URL carries the data's weekly
 * version, so it comes from the TileJSON index first, again once a tile is refused as gone.
 *
 * Fetched by the display, not the backend: like the maps' imagery, what is wanted follows what
 * this display shows (root CLAUDE.md §5.4).
 */
class RoadNetwork : public QObject {
    Q_OBJECT

public:
    explicit RoadNetwork(QObject *parent = nullptr);

    // Changes when a tile arrives.
    int revision() const { return m_revision; }

    // Loads the tiles round (latitude, longitude) from disk, and fetches those it does not have.
    void want(double latitude, double longitude);
    // The roads of the loaded tiles within `radius` projected metres of `merc`.
    QList<roadmesh::Road> near(QPointF merc, double radius) const;

signals:
    void revisionChanged();

private:
    struct Tile {
        qint64 fetchedMs = 0;
        qint64 wantedMs = 0;
        QList<roadmesh::Road> roads;
        QList<QRectF> bounds;
    };

    QString cachePath(quint64 tileKey) const;
    // From memory, else from disk; nullptr when neither has it.
    Tile *loaded(quint64 tileKey);
    void fetchIndex();
    void pump();
    void onTile(QNetworkReply *reply, quint64 tileKey);
    // A tile's roads, decoded on a worker; `ok` false when the tile could not be read.
    void onDecoded(quint64 tileKey, bool ok, double extent, const QList<roadmesh::Road> &roads, qint64 fetchedMs);
    // Fetches the tile again later, or asks the index again when its version is gone.
    void failed(quint64 tileKey, int status, const QString &error);
    void retryLater();
    void forgetUnwanted();
    // The tile's roads in projected metres from its roads in tile units.
    Tile tileFrom(quint64 tileKey, double extent, const QList<roadmesh::Road> &tileUnits, qint64 fetchedMs) const;

    QNetworkAccessManager *m_network;
    QString m_cacheDir;
    // The tile URL with {z}, {x} and {y}; empty until the index answers.
    QString m_template;
    qint64 m_templateMs = 0;
    bool m_indexBusy = false;
    QHash<quint64, Tile> m_tiles;
    QSet<quint64> m_notOnDisk;
    QList<quint64> m_queue;
    QSet<quint64> m_inFlight;
    quint64 m_centre = 0;
    int m_backoffMs = 0;
    QTimer m_retry;
    int m_revision = 0;
};

#endif  // FRONTEND_V2_ROADNETWORK_HH
