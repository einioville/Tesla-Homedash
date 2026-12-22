#ifndef FRONTEND_V2_ROADMESH_HH
#define FRONTEND_V2_ROADMESH_HH

#include <QByteArray>
#include <QHash>
#include <QList>
#include <QPointF>
#include <QPolygonF>
#include <QRectF>
#include <QVector3D>

namespace vectortile {
struct Feature;
}

/**
 * roadmesh — the roads round the car as the dashboard's 3D car drives on them
 * (`../../items/car/CLAUDE.md`, *Driving*): OpenMapTiles' road lines, the mesh of road edges and
 * lane markings drawn under the car, and where on those roads the car is.
 *
 * Plain C++ with no Qt Quick, so a worker thread builds the mesh and a bench can time it.
 */
namespace roadmesh {

enum Class : quint8 { Motorway, Trunk, Primary, Secondary, Tertiary, Minor, Service, Track };

enum Flag : quint8 { Unpaved = 1, Bridge = 2, Tunnel = 4, Ramp = 8 };

struct Road {
    quint8 kind = Minor;
    // 1 one way along the points, -1 against them, 0 both ways.
    qint8 oneway = 0;
    quint8 flags = 0;
    // OSM's layer: bridges above 0, tunnels below.
    qint8 layer = 0;
    // Projected metres (webmercator::merc).
    QPolygonF points;
};

// The road a transportation-layer feature is, or false for anything a car does not drive on
// (paths, rail, ferries, parking aisles, roads under construction).
bool fromFeature(const vectortile::Feature &feature, Road *road);

// `line` cut to `box`: the pieces of it inside.
QList<QPolygonF> clip(const QPolygonF &line, const QRectF &box);

// What a road is drawn as and driven on, from its class: OpenMapTiles carries no lane counts.
struct Profile {
    double width;   // the carriageway, metres
    int lanes;
    bool marked;    // lane lines between its lanes
};
Profile profile(const Road &road);

// The mesh: road edges — the outline of the roads that open into each other taken together, so a
// junction is an opening in the edge lines, as in Tesla's view — and dashed lane lines, as ribbons of
// triangles. The roads' corners are rounded first (build()), so a bend is a curve, not the angles
// of OSM's points. A vertex is 7 floats: the position (x, 0, z), UV0 (metres across the line from its
// middle, metres along it) and UV1 (the line's half-width, flags: 1 dashed, 2 in a tunnel).
// x is metres west and z metres north of `origin`, so a turn about y by the car's heading puts
// the car's frame on it (maproad.vert).
struct Mesh {
    QPointF origin;          // projected metres
    double groundScale = 1;  // ground metres per projected metre there: cos(latitude)
    QByteArray vertices;
    QByteArray indices;      // quint32
    QVector3D boundsMin;
    QVector3D boundsMax;

    // For snap() and RoadFollower: the roads' centrelines in ground metres east and north of
    // `origin`, filed by grid cell; metres along each road at each of its points; and where
    // another road meets one of its points, keyed by linkKey(road, point) — a junction, or the
    // next piece of the same road.
    struct Segment {
        QPointF a;
        QPointF b;
        int road;
        // Its first point's index in the road.
        int point;
    };
    struct Link {
        int road;
        int point;
    };
    QList<Road> roads;
    QList<Segment> segments;
    QHash<quint64, QList<int>> cells;
    QList<QList<double>> along;
    QHash<quint64, QList<Link>> links;
};

inline quint64 linkKey(int road, int point) {
    return (quint64(quint32(road)) << 32) | quint32(point);
}

constexpr int kVertexFloats = 7;

// Builds the mesh of `roads` within `radius` ground metres of `origin`.
Mesh build(const QList<Road> &roads, QPointF origin, double groundScale, double radius);

// Where the car is: on the road nearest that runs its way, in its rightmost lane and facing
// along it, or not on a road. `at` and the answer's `at` are ground metres east and north of
// the mesh's origin; headings are degrees clockwise from north. `preferRoad` is the road it
// was on, kept through a junction or beside a parallel road unless another fits clearly
// better.
struct Snap {
    bool onRoad = false;
    // Some road lies within 100 m: the mesh shows where the car is.
    bool mapped = false;
    QPointF at;
    double heading = 0;
    int road = -1;
    // Where on the road's centreline: the segment from its point `segment`, `fraction` of the
    // way to the next; `forward` when the car runs in the order of the road's points.
    int segment = -1;
    double fraction = 0;
    bool forward = true;
    bool tunnel = false;
};

// The middle of the rightmost lane, metres right of a road's centreline.
double laneOffset(const Road &road);
Snap snap(const Mesh &mesh, QPointF at, double heading, int preferRoad);

}  // namespace roadmesh

#endif  // FRONTEND_V2_ROADMESH_HH
