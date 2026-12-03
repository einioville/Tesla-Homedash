#ifndef FRONTEND_V2_WEBMERCATOR_HH
#define FRONTEND_V2_WEBMERCATOR_HH

#include <QPointF>
#include <QString>
#include <QtMath>

#include <algorithm>
#include <cmath>

/**
 * Web Mercator (EPSG:3857) and its slippy-map tiles, as the maps and the tile services use
 * them: the projection on the sphere GeoFrame.merc() uses, tile numbers at a zoom, and a tile
 * packed into one integer key.
 */
namespace webmercator {

constexpr double kEarthRadiusM = 6378137.0;
// The projection's width, 2πR: one turn of the equator.
constexpr double kWorldM = 2.0 * M_PI * kEarthRadiusM;

// Metres east and north of (0°, 0°). A projected metre is 1 / cos(latitude) ground metres.
inline QPointF merc(double latitude, double longitude) {
    return {kEarthRadiusM * qDegreesToRadians(longitude),
            kEarthRadiusM * std::log(std::tan(M_PI / 4 + qDegreesToRadians(latitude) / 2))};
}

inline double latitudeOf(double mercY) {
    return qRadiansToDegrees(2.0 * std::atan(std::exp(mercY / kEarthRadiusM)) - M_PI / 2);
}

inline int tileX(double longitude, int z) {
    const int n = 1 << z;
    return std::clamp(int(std::floor((longitude + 180.0) / 360.0 * n)), 0, n - 1);
}

inline int tileY(double latitude, int z) {
    const int n = 1 << z;
    const double rad = qDegreesToRadians(std::clamp(latitude, -85.05, 85.05));
    return std::clamp(int(std::floor((1.0 - std::asinh(std::tan(rad)) / M_PI) / 2.0 * n)), 0, n - 1);
}

// A tile's west edge as a longitude, and its north edge as a latitude.
inline double tileWest(int x, int z) {
    return x / double(1 << z) * 360.0 - 180.0;
}

inline double tileNorth(int y, int z) {
    return qRadiansToDegrees(std::atan(std::sinh(M_PI * (1.0 - 2.0 * y / double(1 << z)))));
}

// A tile's side and its north-west corner, in projected metres.
inline double tileSizeM(int z) {
    return kWorldM / double(1 << z);
}

inline QPointF tileCorner(int z, int x, int y) {
    return {x * tileSizeM(z) - kWorldM / 2, kWorldM / 2 - y * tileSizeM(z)};
}

inline quint64 tileKey(int z, int x, int y) {
    return (quint64(z) << 48) | (quint64(x) << 24) | quint64(y);
}

inline int keyZ(quint64 key) { return int(key >> 48); }
inline int keyX(quint64 key) { return int((key >> 24) & 0xFFFFFF); }
inline int keyY(quint64 key) { return int(key & 0xFFFFFF); }

inline QString tileName(quint64 key) {
    return QStringLiteral("%1-%2-%3").arg(keyZ(key)).arg(keyX(key)).arg(keyY(key));
}

}  // namespace webmercator

#endif  // FRONTEND_V2_WEBMERCATOR_HH
