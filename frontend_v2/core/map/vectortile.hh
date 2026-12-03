#ifndef FRONTEND_V2_VECTORTILE_HH
#define FRONTEND_V2_VECTORTILE_HH

#include <QByteArray>
#include <QHash>
#include <QList>
#include <QPolygonF>
#include <QString>
#include <QVariant>

/**
 * vectortile — reads one layer of a Mapbox Vector Tile (MVT 2.1, protobuf-encoded): its features'
 * tags and their geometry in tile units (0–extent, y down; a feature may reach a little past the
 * tile, into the buffer round it). Lines come out as one polyline per part and polygons as one
 * closed ring per ring; points are skipped. Hand-written, since a road layer needs nothing more
 * and Qt Protobuf would be a module and a code generator for it.
 */
namespace vectortile {

struct Feature {
    enum Type { Unknown = 0, Point = 1, Line = 2, Polygon = 3 };
    Type type = Unknown;
    QHash<QString, QVariant> tags;
    QList<QPolygonF> parts;
};

struct Layer {
    double extent = 4096;
    QList<Feature> features;
};

// The layer called `name`: empty when the tile has none. `ok` is false when the tile cannot be
// read at all.
Layer readLayer(const QByteArray &tile, const QByteArray &name, bool *ok);

}  // namespace vectortile

#endif  // FRONTEND_V2_VECTORTILE_HH
