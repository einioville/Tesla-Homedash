#include "roadmesh.hh"

#include "vectortile.hh"

#include <QMap>
#include <QPainterPath>
#include <QPainterPathStroker>
#include <QtMath>

#include <algorithm>
#include <cmath>
#include <limits>

namespace roadmesh {
namespace {

// Half-widths, metres: 14 cm road edges and 12 cm lane lines, a little over a real line's
// 10–15 cm so they hold at the card's scale.
constexpr float kEdgeHalf = 0.07f;
constexpr float kLaneHalf = 0.06f;
// A ribbon reaches this far past its line: room for the one-pixel soft edge maproad.frag draws.
constexpr float kFringe = 0.15f;
constexpr float kDashed = 1.0f;
constexpr float kInTunnel = 2.0f;
// The snap grid's cell, metres.
constexpr double kCell = 25.0;
// A lane line stops this far short of a crossing road's edge, as markings stop at a junction.
constexpr double kJunctionClearance = 1.0;
// Lane lines are sampled this often, metres, to find where they cross another road.
constexpr double kLaneStep = 2.0;
// A road crossing a lane line at less than this is the same road or one running beside it.
constexpr double kMinCrossingDeg = 25.0;
// A car this far off a road's centreline, past its half-width, is not on it.
constexpr double kSnapReach = 12.0;
// A car pointing further than this off a road's way is not driving along it.
constexpr double kSnapMaxDeg = 60.0;
// The cost of a degree off the road's way, in metres off its centreline, and the bonus for
// staying on the road the car was on.
constexpr double kSnapMetresPerDeg = 0.15;
constexpr double kSnapStayBonus = 4.0;
// Some road within this many cells means the mesh covers where the car is.
constexpr int kMappedCells = 4;
// Points of two roads closer than this are one node: a junction, or two pieces of one road (an
// OSM way split, a tile's edge). Tiles quantise a point to about 0.3 m.
constexpr double kNodeReach = 0.75;
// A road's corner curves through a point per kCurveStepDeg of its turn, smooth at the card's
// scale; more points only made the edges' merge slower.
constexpr double kCurveStepDeg = 5.0;
// A corner at a junction is rounded only this far off the shared point, so the roads that end
// there still meet the curve.
constexpr double kJunctionDeviation = 0.3;
// RoadFollower takes a road as meeting another within this.
constexpr double kLinkReach = 1.0;
// The corners of the roads' outline — a junction's kerbs — are rounded this far along each side.
constexpr double kKerbReach = 3.0;

struct Vertex {
    float x, y, z;
    float across, along;
    float half, flags;
};
static_assert(sizeof(Vertex) == kVertexFloats * sizeof(float));

quint64 cellKey(int cx, int cy) {
    return (quint64(quint32(cx)) << 32) | quint32(cy);
}

int cellOf(double metres) {
    return int(std::floor(metres / kCell));
}

double length(QPointF p) {
    return std::hypot(p.x(), p.y());
}

QPointF unit(QPointF p) {
    const double l = length(p);
    return l > 1e-9 ? p / l : QPointF();
}

double dot(QPointF a, QPointF b) {
    return a.x() * b.x() + a.y() * b.y();
}

// Degrees from `from` to `to`, in (-180, 180].
double turn(double from, double to) {
    return std::remainder(to - from, 360.0);
}

// Degrees clockwise from north of a direction east, north.
double bearing(QPointF d) {
    return qRadiansToDegrees(std::atan2(d.x(), d.y()));
}

int levelOf(const Road &road) {
    return (road.flags & Tunnel) ? std::numeric_limits<int>::min() : road.layer;
}

// The furthest a corner's curve reaches along each of its lines, metres: OSM draws a bend as
// points a few metres to tens of metres apart, and a street corner as one point.
double cornerReach(const Road &road) {
    if (road.flags & Ramp)
        return 30.0;
    switch (road.kind) {
    case Motorway:
    case Trunk: return 60.0;
    case Primary: return 40.0;
    case Secondary: return 30.0;
    case Tertiary: return 25.0;
    case Minor: return 12.0;
    case Service: return 8.0;
    case Track: return 15.0;
    }
    return 12.0;
}

// The corner at `at`, from the line out of `from` into the line toward `to`, rounded into a
// quadratic Bézier tangent to both, with `at` its control point. It reaches at most `reach` and
// half the line along each, so the next corner's curve starts where this one ends, and its
// middle lies at most `deviation` from `at`. `split` asks for an even number of pieces, so that
// middle is one of its points: two roads meeting end to end each take half. A straight corner is
// `at` alone.
QPolygonF roundCorner(QPointF from, QPointF at, QPointF to, double reach, double deviation, bool split = false) {
    const double lengthIn = length(at - from);
    const double lengthOut = length(to - at);
    if (lengthIn < 1e-6 || lengthOut < 1e-6)
        return {at};
    const QPointF in = (at - from) / lengthIn;
    const QPointF out = (to - at) / lengthOut;
    const double turnDeg = qRadiansToDegrees(std::acos(std::clamp(dot(in, out), -1.0, 1.0)));
    // A hairpin of one point is left as drawn: its curve would fold back over itself.
    if (turnDeg < 1.0 || turnDeg > 150.0)
        return {at};
    double reachIn = std::min(reach, lengthIn / 2);
    double reachOut = std::min(reach, lengthOut / 2);
    const double middleOff = 0.25 * length(out * reachOut - in * reachIn);
    if (middleOff > deviation) {
        reachIn *= deviation / middleOff;
        reachOut *= deviation / middleOff;
    }
    const QPointF p0 = at - in * reachIn;
    const QPointF p2 = at + out * reachOut;
    int pieces = std::clamp(int(std::ceil(turnDeg / kCurveStepDeg)), 1, 24);
    if (split)
        pieces += pieces % 2;
    QPolygonF curve;
    curve.reserve(pieces + 1);
    for (int k = 0; k <= pieces; ++k) {
        const double s = double(k) / pieces;
        curve.append(p0 * ((1 - s) * (1 - s)) + at * (2 * s * (1 - s)) + p2 * (s * s));
    }
    return curve;
}

void appendPoints(QPolygonF &line, const QPolygonF &points) {
    for (const QPointF &p : points) {
        if (line.isEmpty() || length(p - line.last()) > 1e-6)
            line.append(p);
    }
}

// Every road's corners rounded (roundCorner): within a road with the reach of its class; where
// two roads meet end to end and nothing else meets them, across the join, with each taking half
// of the one curve; at a junction only kJunctionDeviation off the shared point. A road's ends
// elsewhere stay where they are. In and out in ground metres.
QList<QPolygonF> roundedRoads(const QList<Road> &roads) {
    struct Ref {
        int road;
        int point;
    };
    const auto key = [](QPointF p) { return cellKey(int(std::floor(p.x())), int(std::floor(p.y()))); };
    QHash<quint64, QList<Ref>> grid;
    for (int i = 0; i < roads.size(); ++i) {
        for (int j = 0; j < roads[i].points.size(); ++j)
            grid[key(roads[i].points[j])].append({i, j});
    }
    const auto lastOf = [&](int road) { return int(roads[road].points.size()) - 1; };
    // The points of other roads at road i's point j, and of its own other end (a ring).
    const auto others = [&](int i, int j) {
        QList<Ref> found;
        const QPointF at = roads[i].points[j];
        const int cx = int(std::floor(at.x()));
        const int cy = int(std::floor(at.y()));
        for (int x = cx - 1; x <= cx + 1; ++x) {
            for (int y = cy - 1; y <= cy + 1; ++y) {
                for (const Ref &r : grid.value(cellKey(x, y))) {
                    if (r.road == i && std::abs(r.point - j) <= 1)
                        continue;
                    if (length(roads[r.road].points[r.point] - at) <= kNodeReach)
                        found.append(r);
                }
            }
        }
        return found;
    };
    // The road joined end to end at road i's end j, or {-1, -1}.
    const auto partnerOf = [&](int i, int j) -> Ref {
        const QList<Ref> at = others(i, j);
        if (at.size() != 1 || lastOf(at[0].road) < 1)
            return {-1, -1};
        const Ref p = at[0];
        if (p.point != 0 && p.point != lastOf(p.road))
            return {-1, -1};
        const QList<Ref> back = others(p.road, p.point);
        if (back.size() != 1 || back[0].road != i || back[0].point != j)
            return {-1, -1};
        return p;
    };
    // The point beside an end, along its road.
    const auto inward = [&](Ref end) {
        return roads[end.road].points[end.point == 0 ? 1 : end.point - 1];
    };
    // Road i's half of the curve across its join at end j: from its own side to the middle,
    // turned to run in the road's order. Worked out the same way from both ends, so the two
    // halves meet exactly.
    const auto joinHalf = [&](int i, int j, Ref partner) {
        Ref a{i, j};
        Ref b = partner;
        const bool swapped = std::pair(b.road, b.point) < std::pair(a.road, a.point);
        if (swapped)
            std::swap(a, b);
        const double reach = std::min(cornerReach(roads[a.road]), cornerReach(roads[b.road]));
        QPolygonF curve = roundCorner(inward(a), roads[a.road].points[a.point], inward(b), reach,
                                      std::numeric_limits<double>::infinity(), true);
        if (swapped)
            std::reverse(curve.begin(), curve.end());
        // Now from road i's side to the partner's.
        QPolygonF half = curve.mid(0, curve.size() / 2 + 1);
        if (j == 0)
            std::reverse(half.begin(), half.end());
        return half;
    };

    QList<QPolygonF> out;
    out.reserve(roads.size());
    for (int i = 0; i < roads.size(); ++i) {
        const QPolygonF &points = roads[i].points;
        const int last = lastOf(i);
        QPolygonF line;
        if (last < 1) {
            out.append(points);
            continue;
        }
        const Ref startPartner = partnerOf(i, 0);
        if (startPartner.road >= 0)
            appendPoints(line, joinHalf(i, 0, startPartner));
        else
            line.append(points[0]);
        const double reach = cornerReach(roads[i]);
        for (int j = 1; j < last; ++j) {
            const double deviation = others(i, j).isEmpty() ? std::numeric_limits<double>::infinity()
                                                            : kJunctionDeviation;
            appendPoints(line, roundCorner(points[j - 1], points[j], points[j + 1], reach, deviation));
        }
        const Ref endPartner = partnerOf(i, last);
        if (endPartner.road >= 0)
            appendPoints(line, joinHalf(i, last, endPartner));
        else
            appendPoints(line, {points[last]});
        out.append(line);
    }
    return out;
}

// A ribbon of triangles along `line` (ground metres east, north), `half` the line's half-width.
void addRibbon(QList<Vertex> &vertices, QList<quint32> &indices, QPolygonF line, bool closed,
               float half, float flags, double along) {
    if (closed && line.size() > 2 && line.first() == line.last())
        line.removeLast();
    const qsizetype n = line.size();
    if (n < 2)
        return;
    const float reach = half + kFringe;
    const quint32 base = quint32(vertices.size());
    for (qsizetype i = 0; i < n; ++i) {
        const QPointF prev = i > 0 ? line[i - 1] : (closed ? line[n - 1] : line[i]);
        const QPointF next = i + 1 < n ? line[i + 1] : (closed ? line[0] : line[i]);
        QPointF in = unit(line[i] - prev);
        QPointF out = unit(next - line[i]);
        if (in.isNull())
            in = out;
        if (out.isNull())
            out = in;
        const QPointF inNormal(-in.y(), in.x());
        const QPointF outNormal(-out.y(), out.x());
        QPointF miter = unit(inNormal + outNormal);
        if (miter.isNull())
            miter = outNormal;
        // A sharp corner's mitre is held to twice the ribbon's width rather than spiking.
        const double stretch = 1.0 / std::max(0.5, dot(miter, outNormal));
        if (i > 0)
            along += length(line[i] - line[i - 1]);
        const QPointF left = line[i] + miter * (reach * stretch);
        const QPointF right = line[i] - miter * (reach * stretch);
        vertices.append({float(-left.x()), 0.0f, float(left.y()), reach, float(along), half, flags});
        vertices.append({float(-right.x()), 0.0f, float(right.y()), -reach, float(along), half, flags});
    }
    // Each triangle faces up (+y), the side the camera sees: x is west, which mirrors the
    // winding a ribbon would have east and north.
    const auto facingUp = [&](quint32 a, quint32 b, quint32 c) {
        const Vertex &p = vertices[a];
        const Vertex &q = vertices[b];
        const Vertex &r = vertices[c];
        return (q.z - p.z) * (r.x - p.x) - (q.x - p.x) * (r.z - p.z) > 0;
    };
    const qsizetype quads = closed ? n : n - 1;
    for (qsizetype i = 0; i < quads; ++i) {
        const quint32 a = base + quint32(2 * i);
        const quint32 b = base + quint32(2 * ((i + 1) % n));
        for (const auto &[p, q, r] : {std::tuple{a, a + 1, b}, std::tuple{b, a + 1, b + 1}}) {
            if (facingUp(p, q, r))
                indices << p << q << r;
            else
                indices << p << r << q;
        }
    }
}

// `line` moved `offset` metres to its left, each vertex along its corner's mitre.
QPolygonF offsetLine(const QPolygonF &line, double offset) {
    QPolygonF out;
    out.reserve(line.size());
    for (qsizetype i = 0; i < line.size(); ++i) {
        const QPointF in = unit(line[i] - line[std::max<qsizetype>(i - 1, 0)]);
        const QPointF outDir = unit(line[std::min(i + 1, line.size() - 1)] - line[i]);
        const QPointF dir = unit((in.isNull() ? outDir : in) + (outDir.isNull() ? in : outDir));
        const QPointF normal(-dir.y(), dir.x());
        out.append(line[i] + normal * offset);
    }
    return out;
}

// Whether `at` on a lane line of road `self`, running `dir`, lies in another road that crosses
// it: a junction, where the line stops.
bool inCrossingRoad(const Mesh &mesh, QPointF at, QPointF dir, int self, int level) {
    const double minSin = std::sin(qDegreesToRadians(kMinCrossingDeg));
    const int cx = cellOf(at.x());
    const int cy = cellOf(at.y());
    for (int x = cx - 1; x <= cx + 1; ++x) {
        for (int y = cy - 1; y <= cy + 1; ++y) {
            const auto it = mesh.cells.constFind(cellKey(x, y));
            if (it == mesh.cells.constEnd())
                continue;
            for (const int index : *it) {
                const Mesh::Segment &s = mesh.segments[index];
                const Road &road = mesh.roads[s.road];
                if (s.road == self || levelOf(road) != level)
                    continue;
                const QPointF d = s.b - s.a;
                const double l2 = dot(d, d);
                if (l2 < 1e-9)
                    continue;
                const QPointF sd = d / std::sqrt(l2);
                if (std::abs(dir.x() * sd.y() - dir.y() * sd.x()) < minSin)
                    continue;
                const double t = std::clamp(dot(at - s.a, d) / l2, 0.0, 1.0);
                if (length(at - (s.a + d * t)) < profile(road).width / 2 + kJunctionClearance)
                    return true;
            }
        }
    }
    return false;
}

}  // namespace

bool fromFeature(const vectortile::Feature &feature, Road *road) {
    if (feature.type != vectortile::Feature::Line)
        return false;
    static const QHash<QString, Class> kinds{
        {QStringLiteral("motorway"), Motorway}, {QStringLiteral("trunk"), Trunk},
        {QStringLiteral("primary"), Primary},   {QStringLiteral("secondary"), Secondary},
        {QStringLiteral("tertiary"), Tertiary}, {QStringLiteral("minor"), Minor},
        {QStringLiteral("service"), Service},   {QStringLiteral("track"), Track},
    };
    const auto kind = kinds.constFind(feature.tags.value(QStringLiteral("class")).toString());
    if (kind == kinds.constEnd())
        return false;
    const QString service = feature.tags.value(QStringLiteral("service")).toString();
    if (*kind == Service && (service == QLatin1String("parking_aisle") || service == QLatin1String("drive_through")))
        return false;

    road->kind = *kind;
    road->oneway = qint8(std::clamp(feature.tags.value(QStringLiteral("oneway")).toInt(), -1, 1));
    road->flags = 0;
    if (feature.tags.value(QStringLiteral("surface")).toString() == QLatin1String("unpaved"))
        road->flags |= Unpaved;
    const QString brunnel = feature.tags.value(QStringLiteral("brunnel")).toString();
    if (brunnel == QLatin1String("bridge"))
        road->flags |= Bridge;
    else if (brunnel == QLatin1String("tunnel"))
        road->flags |= Tunnel;
    if (feature.tags.value(QStringLiteral("ramp")).toInt() == 1)
        road->flags |= Ramp;
    const QVariant layer = feature.tags.value(QStringLiteral("layer"));
    road->layer = qint8(layer.isValid() ? std::clamp(layer.toInt(), -5, 5)
                                        : (road->flags & Bridge) ? 1 : (road->flags & Tunnel) ? -1 : 0);
    return true;
}

QList<QPolygonF> clip(const QPolygonF &line, const QRectF &box) {
    QList<QPolygonF> pieces;
    QPolygonF current;
    for (qsizetype i = 0; i + 1 < line.size(); ++i) {
        const QPointF p0 = line[i];
        const QPointF p1 = line[i + 1];
        const QPointF d = p1 - p0;
        double t0 = 0.0;
        double t1 = 1.0;
        // Liang–Barsky: each edge of the box narrows the part of the segment inside it.
        const auto edge = [&](double p, double q) {
            if (p == 0.0)
                return q >= 0.0;
            const double r = q / p;
            if (p < 0.0) {
                if (r > t1)
                    return false;
                t0 = std::max(t0, r);
            } else {
                if (r < t0)
                    return false;
                t1 = std::min(t1, r);
            }
            return true;
        };
        const bool inside = edge(-d.x(), p0.x() - box.left()) && edge(d.x(), box.right() - p0.x())
                            && edge(-d.y(), p0.y() - box.top()) && edge(d.y(), box.bottom() - p0.y());
        if (!inside) {
            if (current.size() >= 2)
                pieces.append(current);
            current.clear();
            continue;
        }
        const QPointF a = t0 > 0.0 ? p0 + d * t0 : p0;
        const QPointF b = t1 < 1.0 ? p0 + d * t1 : p1;
        if (current.isEmpty() || current.last() != a) {
            if (current.size() >= 2)
                pieces.append(current);
            current = QPolygonF{a};
        }
        current.append(b);
        if (t1 < 1.0) {
            pieces.append(current);
            current.clear();
        }
    }
    if (current.size() >= 2)
        pieces.append(current);
    return pieces;
}

Profile profile(const Road &road) {
    const bool oneway = road.oneway != 0;
    Profile p{3.0, 1, false};
    if (road.flags & Ramp) {
        p = {4.0, 1, false};
    } else {
        switch (road.kind) {
        case Motorway: p = oneway ? Profile{7.0, 2, true} : Profile{14.0, 4, true}; break;
        case Trunk:
        case Primary: p = oneway ? Profile{7.0, 2, true} : Profile{7.5, 2, true}; break;
        case Secondary: p = oneway ? Profile{4.0, 1, false} : Profile{6.5, 2, true}; break;
        case Tertiary: p = oneway ? Profile{4.0, 1, false} : Profile{6.0, 2, true}; break;
        case Minor: p = oneway ? Profile{3.5, 1, false} : Profile{5.5, 2, false}; break;
        case Service: p = {3.5, 1, false}; break;
        case Track: p = {3.0, 1, false}; break;
        }
    }
    if (road.flags & Unpaved)
        p.marked = false;
    return p;
}

double laneOffset(const Road &road) {
    const Profile p = profile(road);
    return p.lanes > 1 ? p.width / 2 - p.width / p.lanes / 2 : 0.0;
}

Mesh build(const QList<Road> &input, QPointF origin, double groundScale, double radius) {
    Mesh mesh;
    mesh.origin = origin;
    mesh.groundScale = groundScale;
    const QRectF area(-radius, -radius, 2 * radius, 2 * radius);
    QList<Road> local = input;
    for (Road &road : local) {
        for (QPointF &p : road.points)
            p = (p - origin) * groundScale;
    }
    const QList<QPolygonF> rounded = roundedRoads(local);
    for (int i = 0; i < local.size(); ++i) {
        for (QPolygonF &piece : clip(rounded[i], area)) {
            Road part = local[i];
            part.points = std::move(piece);
            mesh.roads.append(std::move(part));
        }
    }

    QHash<quint64, QList<Mesh::Link>> pointGrid;
    mesh.along.reserve(mesh.roads.size());
    for (int i = 0; i < mesh.roads.size(); ++i) {
        const QPolygonF &points = mesh.roads[i].points;
        QList<double> along{0.0};
        for (qsizetype j = 0; j + 1 < points.size(); ++j) {
            const int index = int(mesh.segments.size());
            mesh.segments.append({points[j], points[j + 1], i, int(j)});
            along.append(along.last() + length(points[j + 1] - points[j]));
            const QRectF box = QRectF(points[j], points[j + 1]).normalized();
            for (int x = cellOf(box.left()); x <= cellOf(box.right()); ++x) {
                for (int y = cellOf(box.top()); y <= cellOf(box.bottom()); ++y)
                    mesh.cells[cellKey(x, y)].append(index);
            }
        }
        mesh.along.append(along);
        for (int j = 0; j < points.size(); ++j)
            pointGrid[cellKey(int(std::floor(points[j].x())), int(std::floor(points[j].y())))].append({i, j});
    }
    for (int i = 0; i < mesh.roads.size(); ++i) {
        const QPolygonF &points = mesh.roads[i].points;
        for (int j = 0; j < points.size(); ++j) {
            const int cx = int(std::floor(points[j].x()));
            const int cy = int(std::floor(points[j].y()));
            QList<Mesh::Link> met;
            for (int x = cx - 1; x <= cx + 1; ++x) {
                for (int y = cy - 1; y <= cy + 1; ++y) {
                    for (const Mesh::Link &l : pointGrid.value(cellKey(x, y))) {
                        if (l.road == i && std::abs(l.point - j) <= 1)
                            continue;
                        if (length(mesh.roads[l.road].points[l.point] - points[j]) <= kLinkReach)
                            met.append(l);
                    }
                }
            }
            if (!met.isEmpty())
                mesh.links.insert(linkKey(i, j), met);
        }
    }

    QList<Vertex> vertices;
    QList<quint32> indices;

    // The edges: every road at a level stroked to its width and the strokes merged, whose
    // outline runs along the roads' sides and round their junctions.
    QMap<int, QPainterPath> levels;
    for (const Road &road : std::as_const(mesh.roads)) {
        QPainterPath line(road.points.first());
        for (qsizetype k = 1; k < road.points.size(); ++k)
            line.lineTo(road.points[k]);
        QPainterPathStroker stroker;
        stroker.setWidth(profile(road).width);
        stroker.setCapStyle(Qt::RoundCap);
        // The line is rounded already, so a mitre is exact at its few-degree corners; a round
        // join added an arc at every point, and the merge below took ten times as long.
        stroker.setJoinStyle(Qt::MiterJoin);
        QPainterPath &level = levels[levelOf(road)];
        level.setFillRule(Qt::WindingFill);
        level.addPath(stroker.createStroke(line));
    }
    for (auto it = levels.cbegin(); it != levels.cend(); ++it) {
        const float flags = it.key() == std::numeric_limits<int>::min() ? kInTunnel : 0.0f;
        for (QPolygonF outline : it.value().simplified().toSubpathPolygons()) {
            if (outline.size() > 2 && outline.first() == outline.last())
                outline.removeLast();
            QPolygonF kerbed;
            for (qsizetype i = 0; i < outline.size(); ++i) {
                appendPoints(kerbed, roundCorner(outline[(i + outline.size() - 1) % outline.size()], outline[i],
                                                 outline[(i + 1) % outline.size()], kKerbReach,
                                                 std::numeric_limits<double>::infinity()));
            }
            addRibbon(vertices, indices, kerbed, true, kEdgeHalf, flags, 0.0);
        }
    }

    // The lane lines, stopped where another road crosses.
    for (int i = 0; i < mesh.roads.size(); ++i) {
        const Road &road = mesh.roads[i];
        const Profile p = profile(road);
        if (!p.marked || p.lanes < 2)
            continue;
        const int level = levelOf(road);
        const float flags = kDashed + ((road.flags & Tunnel) ? kInTunnel : 0.0f);
        for (int lane = 1; lane < p.lanes; ++lane) {
            const QPolygonF line = offsetLine(road.points, -p.width / 2 + lane * p.width / p.lanes);
            QPolygonF piece;
            double pieceStart = 0.0;
            double along = 0.0;
            const auto flush = [&]() {
                if (piece.size() >= 2)
                    addRibbon(vertices, indices, piece, false, kLaneHalf, flags, pieceStart);
                piece.clear();
            };
            for (qsizetype k = 0; k + 1 < line.size(); ++k) {
                const QPointF d = line[k + 1] - line[k];
                const double l = length(d);
                if (l < 1e-6)
                    continue;
                const QPointF dir = d / l;
                const int steps = std::max(1, int(std::ceil(l / kLaneStep)));
                for (int s = (k == 0 ? 0 : 1); s <= steps; ++s) {
                    const QPointF at = line[k] + d * (double(s) / steps);
                    const double atAlong = along + l * s / steps;
                    if (inCrossingRoad(mesh, at, dir, i, level)) {
                        flush();
                        continue;
                    }
                    if (piece.isEmpty())
                        pieceStart = atAlong;
                    piece.append(at);
                }
                along += l;
            }
            flush();
        }
    }

    mesh.vertices = QByteArray(reinterpret_cast<const char *>(vertices.constData()),
                               vertices.size() * qsizetype(sizeof(Vertex)));
    mesh.indices = QByteArray(reinterpret_cast<const char *>(indices.constData()),
                              indices.size() * qsizetype(sizeof(quint32)));
    if (!vertices.isEmpty()) {
        QVector3D lo(vertices[0].x, 0, vertices[0].z);
        QVector3D hi = lo;
        for (const Vertex &v : std::as_const(vertices)) {
            lo = QVector3D(std::min(lo.x(), v.x), 0, std::min(lo.z(), v.z));
            hi = QVector3D(std::max(hi.x(), v.x), 0, std::max(hi.z(), v.z));
        }
        mesh.boundsMin = lo;
        mesh.boundsMax = hi;
    }
    return mesh;
}

Snap snap(const Mesh &mesh, QPointF at, double heading, int preferRoad) {
    Snap out;
    out.at = at;
    out.heading = heading;
    const int cx = cellOf(at.x());
    const int cy = cellOf(at.y());
    for (int x = cx - kMappedCells; x <= cx + kMappedCells && !out.mapped; ++x) {
        for (int y = cy - kMappedCells; y <= cy + kMappedCells; ++y) {
            if (mesh.cells.contains(cellKey(x, y))) {
                out.mapped = true;
                break;
            }
        }
    }
    if (!out.mapped)
        return out;

    double best = std::numeric_limits<double>::infinity();
    for (int x = cx - 1; x <= cx + 1; ++x) {
        for (int y = cy - 1; y <= cy + 1; ++y) {
            const auto it = mesh.cells.constFind(cellKey(x, y));
            if (it == mesh.cells.constEnd())
                continue;
            for (const int index : *it) {
                const Mesh::Segment &s = mesh.segments[index];
                const Road &road = mesh.roads[s.road];
                const QPointF d = s.b - s.a;
                const double l2 = dot(d, d);
                if (l2 < 1e-6)
                    continue;
                const double t = std::clamp(dot(at - s.a, d) / l2, 0.0, 1.0);
                const QPointF onLine = s.a + d * t;
                const double off = length(at - onLine);
                const Profile p = profile(road);
                if (off > p.width / 2 + kSnapReach)
                    continue;
                double way = bearing(d);
                if (road.oneway < 0 || (road.oneway == 0 && std::abs(turn(heading, way)) > 90))
                    way += 180;
                const double offCourse = std::abs(turn(heading, way));
                if (offCourse > kSnapMaxDeg)
                    continue;
                const double cost = off + offCourse * kSnapMetresPerDeg
                                    - (s.road == preferRoad ? kSnapStayBonus : 0.0);
                if (cost >= best)
                    continue;
                best = cost;
                // The rightmost lane's middle, right being east of a road running north.
                const double rad = qDegreesToRadians(way);
                out.onRoad = true;
                out.at = onLine + QPointF(std::cos(rad), -std::sin(rad)) * laneOffset(road);
                out.heading = std::fmod(way + 360.0, 360.0);
                out.road = s.road;
                out.segment = s.point;
                out.fraction = t;
                out.forward = std::abs(turn(way, bearing(d))) < 90;
                out.tunnel = road.flags & Tunnel;
            }
        }
    }
    return out;
}

}  // namespace roadmesh
