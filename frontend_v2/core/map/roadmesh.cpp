#include "roadmesh.hh"

#include "vectortile.hh"

#include <QtMath>

#include <algorithm>
#include <cmath>
#include <limits>
#include <utility>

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
// A road's corner curves through a point per kCurveStepDeg of its turn, smooth at the card's scale.
constexpr double kCurveStepDeg = 5.0;
// A corner at a junction is rounded only this far off the shared point, so the roads that end
// there still meet the curve.
constexpr double kJunctionDeviation = 0.3;
// RoadFollower takes a road as meeting another within this.
constexpr double kLinkReach = 1.0;
// A point this near a road's end, along it, is that end: a rounded corner's points lie closer
// together than kLinkReach, so several of them meet the same node.
constexpr double kEndReach = 1.5;
// The corners of the roads' edges — a junction's kerbs — are rounded this far along each side.
constexpr double kKerbReach = 3.0;
// The widest carriageway's half-width (profile()).
constexpr double kMaxHalfWidth = 7.0;
// An edge line is hidden this far inside another carriageway and deeper: two pieces of one road,
// whose edges run on in line, hide nothing of each other.
constexpr double kCoverSlack = 0.02;
// Two roads at different levels that meet end on — a bridge and the road up to it — open into
// each other this far round where they meet, and cross anywhere else.
constexpr double kSeamReach = 30.0;
// Edge lines whose ends come this near each other are one line, half the narrowest road's width;
// a piece of a road end's curve shorter than this is left out.
constexpr double kJoinReach = 1.5;
// A line no longer than this, joined to nothing, is left out: a sliver two cuts left.
constexpr double kShortestLine = 0.25;
// A point nearer than this to where two edge lines were joined is left out.
constexpr double kJoinStep = 0.05;
// The way a line runs at its end is taken over this much of it.
constexpr double kWayReach = 0.3;
// A road's end curves through a point per kCapStepDeg.
constexpr double kCapStepDeg = 10.0;
// A road whose way out is this much against another's, cos 30°, runs on into it.
constexpr double kRunsOn = 0.87;
// A road's end that changes width — narrowing into the road it runs on into, or widened to the
// one it forks from — does so over this much of it, metres, its edges stepped every
// kTaperStep for what they cover.
constexpr double kTaper = 10.0;
constexpr double kTaperStep = 1.0;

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
QList<QPolygonF> roundedRoads(QList<Road> roads) {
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

    // The two ends of a join are made one point, halfway between them. Each tile quantises its
    // own piece, so they differ by centimetres: enough for the next corner's curve to double
    // back, which throws a long edge line into its own carriageway and so loses it.
    QList<std::pair<Ref, Ref>> partners;
    partners.reserve(roads.size());
    for (int i = 0; i < roads.size(); ++i) {
        const bool line = lastOf(i) >= 1;
        partners.append({line ? partnerOf(i, 0) : Ref{-1, -1}, line ? partnerOf(i, lastOf(i)) : Ref{-1, -1}});
    }
    for (int i = 0; i < roads.size(); ++i) {
        for (const auto &[j, p] : {std::pair(0, partners[i].first), std::pair(lastOf(i), partners[i].second)}) {
            // Once a join: from the end that comes first.
            if (p.road < 0 || std::pair(p.road, p.point) < std::pair(i, j))
                continue;
            const QPointF middle = (roads[i].points[j] + roads[p.road].points[p.point]) / 2;
            roads[i].points[j] = middle;
            roads[p.road].points[p.point] = middle;
        }
    }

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
        const Ref startPartner = partners[i].first;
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
        const Ref endPartner = partners[i].second;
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
    // Each point's pair of vertices, left then right, where the ribbon comes in and where it goes on.
    QList<std::pair<quint32, quint32>> pairs;
    pairs.reserve(n);
    const auto addPair = [&](QPointF at, QPointF across) {
        const QPointF left = at + across;
        const QPointF right = at - across;
        vertices.append({float(-left.x()), 0.0f, float(left.y()), reach, float(along), half, flags});
        vertices.append({float(-right.x()), 0.0f, float(right.y()), -reach, float(along), half, flags});
        return quint32(vertices.size()) - 2;
    };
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
        if (i > 0)
            along += length(line[i] - line[i - 1]);
        // Turning back on itself, as at the nose between two roads that part: the ribbon ends
        // square and starts again. A mitre there lies along the line and would draw it to nothing.
        if (dot(in, out) < -0.2) {
            const quint32 arriving = addPair(line[i], inNormal * reach);
            pairs.append({arriving, addPair(line[i], outNormal * reach)});
            continue;
        }
        const QPointF miter = unit(inNormal + outNormal);
        const quint32 pair = addPair(line[i], miter * (reach / dot(miter, outNormal)));
        pairs.append({pair, pair});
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
        const quint32 a = pairs[i].second;
        const quint32 b = pairs[(i + 1) % n].first;
        for (const auto &[p, q, r] : {std::tuple{a, a + 1, b}, std::tuple{b, a + 1, b + 1}}) {
            if (facingUp(p, q, r))
                indices << p << q << r;
            else
                indices << p << r << q;
        }
    }
}

// `line` moved left by `offsets`, metres at each of its points: along the corner's mitre, or
// round the corner where it turns more than 120°. A mitre short of its full length there tilts
// both sides' lines into the carriageway, where they are cut away whole.
QPolygonF offsetLine(const QPolygonF &line, const QList<double> &offsets) {
    QPolygonF out;
    out.reserve(line.size());
    for (qsizetype i = 0; i < line.size(); ++i) {
        const QPointF in = unit(line[i] - line[std::max<qsizetype>(i - 1, 0)]);
        const QPointF outDir = unit(line[std::min(i + 1, line.size() - 1)] - line[i]);
        if (!in.isNull() && !outDir.isNull() && dot(in, outDir) < -0.5) {
            const QPointF normal(-in.y(), in.x());
            const double turned = std::atan2(in.x() * outDir.y() - in.y() * outDir.x(), dot(in, outDir));
            const int pieces = int(std::ceil(std::abs(qRadiansToDegrees(turned)) / kCapStepDeg));
            for (int k = 0; k <= pieces; ++k) {
                const double a = turned * k / pieces;
                const QPointF side(normal.x() * std::cos(a) - normal.y() * std::sin(a),
                                   normal.x() * std::sin(a) + normal.y() * std::cos(a));
                out.append(line[i] + side * offsets[i]);
            }
            continue;
        }
        const QPointF dir = unit((in.isNull() ? outDir : in) + (outDir.isNull() ? in : outDir));
        const QPointF normal(-dir.y(), dir.x());
        const double stretch = 1.0 / std::max(0.5, dot(dir, outDir.isNull() ? in : outDir));
        out.append(line[i] + normal * (offsets[i] * stretch));
    }
    return out;
}

// Calls `visit(index)` for each segment of the mesh within `reach` of the line from `a` to `b`,
// some of them twice.
template <typename Visit>
void nearSegments(const Mesh &mesh, QPointF a, QPointF b, double reach, Visit visit) {
    // A long line in pieces a cell long: a slanting one's box is mostly nowhere near it.
    const int pieces = std::max(1, int(std::ceil(length(b - a) / kCell)));
    for (int k = 0; k < pieces; ++k) {
        const QRectF box = QRectF(a + (b - a) * (double(k) / pieces), a + (b - a) * (double(k + 1) / pieces))
                               .normalized().adjusted(-reach, -reach, reach, reach);
        for (int x = cellOf(box.left()); x <= cellOf(box.right()); ++x) {
            for (int y = cellOf(box.top()); y <= cellOf(box.bottom()); ++y) {
                const auto it = mesh.cells.constFind(cellKey(x, y));
                if (it == mesh.cells.constEnd())
                    continue;
                for (const int index : *it)
                    visit(index);
            }
        }
    }
}

// Whether point `point` of a road is one of its ends (kEndReach): -1 its first, 1 its last, 0 neither.
int endAt(const Mesh &mesh, int road, int point) {
    const QList<double> &along = mesh.along[road];
    const double at = along[point];
    const double left = along.last() - at;
    if (std::min(at, left) > kEndReach)
        return 0;
    return at <= left ? -1 : 1;
}

// Which roads open into each other: those at one level wherever they touch, and two at different
// levels round where one ends on the other (kSeamReach).
class Meeting {
public:
    explicit Meeting(const Mesh &mesh) : m_mesh(mesh) {
        for (auto it = mesh.links.cbegin(); it != mesh.links.cend(); ++it) {
            const int road = int(it.key() >> 32);
            for (const Mesh::Link &link : it.value()) {
                if (levelOf(mesh.roads[road]) != levelOf(mesh.roads[link.road]))
                    m_seams[linkKey(road, link.road)].append(mesh.roads[link.road].points[link.point]);
            }
        }
    }

    bool at(int road, int other, QPointF where) const {
        if (levelOf(m_mesh.roads[road]) == levelOf(m_mesh.roads[other]))
            return true;
        const auto seams = m_seams.constFind(linkKey(road, other));
        return seams != m_seams.constEnd()
               && std::any_of(seams->cbegin(), seams->cend(),
                              [&](QPointF seam) { return length(where - seam) <= kSeamReach; });
    }

private:
    const Mesh &m_mesh;
    // Where a road meets one at another level, keyed by linkKey(road, other road).
    QHash<quint64, QList<QPointF>> m_seams;
};

// Whether `at` on a lane line of road `self`, running `dir`, lies in another road that crosses
// it: a junction, where the line stops.
bool inCrossingRoad(const Mesh &mesh, const Meeting &meeting, QPointF at, QPointF dir, int self) {
    static const double minSin = std::sin(qDegreesToRadians(kMinCrossingDeg));
    bool found = false;
    nearSegments(mesh, at, at, kMaxHalfWidth + kJunctionClearance, [&](int index) {
        const Mesh::Segment &s = mesh.segments[index];
        if (found || s.road == self)
            return;
        const QPointF d = s.b - s.a;
        const double l2 = dot(d, d);
        if (l2 < 1e-9)
            return;
        const double t = std::clamp(dot(at - s.a, d) / l2, 0.0, 1.0);
        found = length(at - (s.a + d * t)) < profile(mesh.roads[s.road]).width / 2 + kJunctionClearance
                && std::abs(dir.x() * d.y() - dir.y() * d.x()) >= minSin * std::sqrt(l2)
                && meeting.at(self, s.road, at);
    });
    return found;
}

// The roads' edge lines: the outline of the carriageways taken together, so a junction is an
// opening in it. Each road's two sides, and the curve round an end that nothing carries on, are
// cut where they run inside a road they open into (Meeting), and what is left is joined up where
// its ends meet, at the corners. Where a road runs on into one of another width it has no round
// end, which would stand out as a knob: a plain join narrows the wider road to the narrower,
// and at a fork the narrower branches start at the wider road's width (kTaper), so that road
// does not pinch before it parts. Cut line by line rather than merged as filled shapes: over real
// roads QPainterPath::simplified lost whole sides of them and left stray half circles, and took ten
// times as long.
class EdgeLines {
public:
    struct Line {
        QPolygonF points;
        bool closed;
        bool tunnel;
    };

    EdgeLines(const Mesh &mesh, const Meeting &meeting, double radius)
        : m_mesh(mesh), m_meeting(meeting), m_radius(radius), m_seen(mesh.segments.size(), 0) {}

    QList<Line> trace() {
        const int roads = int(m_mesh.roads.size());
        m_ends.reserve(roads);
        for (int i = 0; i < roads; ++i)
            m_ends.append({endOf(i, true), endOf(i, false)});
        m_tapers.reserve(roads);
        for (int i = 0; i < roads; ++i)
            m_tapers.append(taperLength(i));
        // Again, now that it is known where roads change width: an end on a road covers no
        // farther than that one is wide there.
        for (int i = 0; i < roads; ++i)
            m_ends[i] = {endOf(i, true), endOf(i, false)};
        for (int i = 0; i < roads; ++i) {
            QList<double> halves;
            const QPolygonF line = shape(i, &halves);
            QList<double> opposite = halves;
            for (double &offset : opposite)
                offset = -offset;
            cut(i, offsetLine(line, halves), 0.0);
            cut(i, offsetLine(line, opposite), 0.0);
            for (const bool first : {true, false}) {
                if ((first ? m_ends[i].first : m_ends[i].second).curve)
                    cut(i, capOf(i, first), kJoinReach);
            }
        }
        return joined();
    }

    // A road's centreline, with points added along an end that changes width, and its half-width at
    // each point. Valid once trace() has run.
    QPolygonF shape(int road, QList<double> *halves) const {
        const QPolygonF &points = m_mesh.roads[road].points;
        const QList<double> &along = m_mesh.along[road];
        const double total = along.last();
        const double taper = m_tapers[road];
        QPolygonF line{points.first()};
        halves->append(halfAt(road, 0.0));
        for (qsizetype i = 0; i + 1 < points.size(); ++i) {
            for (double at = along[i]; at < along[i + 1];) {
                double next = along[i + 1];
                if (at < taper)
                    next = std::min({next, taper, at + kTaperStep});
                else if (at >= total - taper)
                    next = std::min(next, at + kTaperStep);
                else
                    next = std::min(next, total - taper);
                // Not a point a hair short of the road's own: it would have no way to mitre.
                at = along[i + 1] - next < 1e-6 ? along[i + 1] : next;
                line.append(at < along[i + 1]
                                ? points[i] + (points[i + 1] - points[i]) * ((at - along[i]) / (along[i + 1] - along[i]))
                                : points[i + 1]);
                halves->append(halfAt(road, at));
            }
        }
        return line;
    }

private:
    struct End {
        // Its carriageway reaches this far round its last point.
        double reach;
        // The curve round it is drawn, where nothing covers it.
        bool curve;
        // The half-width its edges have come to there: not the road's where it changes width.
        double half;
    };
    struct Piece {
        QPolygonF points;
        bool tunnel;
    };

    // The way out of a road over its end.
    QPointF wayOut(int road, bool first) const {
        const QPolygonF &p = m_mesh.roads[road].points;
        return first ? unit(p[0] - p[1]) : unit(p.last() - p[p.size() - 2]);
    }

    double halfOf(int road) const { return profile(m_mesh.roads[road]).width / 2; }

    // The length of each of a road's ends that changes width: shared when both do and it is
    // short.
    double taperLength(int road) const {
        const auto &[first, last] = m_ends[road];
        const double half = halfOf(road);
        const bool atFirst = first.half != half;
        const bool atLast = last.half != half;
        if (!atFirst && !atLast)
            return 0.0;
        const double total = m_mesh.along[road].last();
        return std::min(kTaper, atFirst && atLast ? total / 2 : total);
    }

    // The road's half-width `along` metres from its first point.
    double halfAt(int road, double along) const {
        const double half = halfOf(road);
        const double taper = m_tapers[road];
        const double left = m_mesh.along[road].last() - along;
        double out = half;
        if (along < taper)
            out += (m_ends[road].first.half - half) * (1 - along / taper);
        if (left < taper)
            out += (m_ends[road].second.half - half) * (1 - left / taper);
        return out;
    }

    // How far round a road's point `along` it covers: its half-width there, less by a changing
    // end so as not to reach past that end's slanting edge.
    double jointReach(int road, double along) const {
        const double taper = m_tapers[road];
        if (taper <= 0)
            return halfOf(road);
        const double there = halfAt(road, along);
        const double half = halfOf(road);
        const double total = m_mesh.along[road].last();
        double out = there;
        for (const auto &[end, from] : {std::pair(m_ends[road].first, along), std::pair(m_ends[road].second, total - along)}) {
            const double slope = (half - end.half) / taper;
            if (slope > 0)
                out = std::min(out, (end.half + slope * from) / std::hypot(1.0, slope));
            else if (slope < 0 && from < taper)
                out = std::min(out, there / std::hypot(1.0, slope));
        }
        return out;
    }

    // Where `at` lies beside a road's centreline, for one that comes within kLinkReach of it:
    // how far off it, and how many metres along it.
    std::pair<double, double> beside(QPointF at, int road) const {
        std::pair<double, double> out{kLinkReach, 0.0};
        nearSegments(m_mesh, at, at, kLinkReach, [&](int index) {
            const Mesh::Segment &s = m_mesh.segments[index];
            if (s.road != road)
                return;
            const QPointF d = s.b - s.a;
            const double t = std::clamp(dot(at - s.a, d) / std::max(1e-9, dot(d, d)), 0.0, 1.0);
            const double off = length(at - (s.a + d * t));
            if (off < out.first)
                out = {off, m_mesh.along[road][s.point] + t * length(d)};
        });
        return out;
    }

    // Whether road `through` leads on from `at`, a point `along` it, the way `way`.
    bool leadsOn(int through, double along, QPointF at, QPointF way) const {
        const QPolygonF &points = m_mesh.roads[through].points;
        const QList<double> &metres = m_mesh.along[through];
        for (const double target : {along - 2 * kEndReach, along + 2 * kEndReach}) {
            const double to = std::clamp(target, 0.0, metres.last());
            qsizetype i = 0;
            while (i + 2 < points.size() && metres[i + 1] < to)
                ++i;
            const double span = metres[i + 1] - metres[i];
            const QPointF there = points[i] + (points[i + 1] - points[i]) * (span > 0 ? (to - metres[i]) / span : 0.0);
            if (dot(way, unit(there - at)) > kRunsOn)
                return true;
        }
        return false;
    }

    End endOf(int road, bool first) const {
        const Road &self = m_mesh.roads[road];
        const int point = first ? 0 : int(self.points.size()) - 1;
        const QPointF at = self.points[point];
        const double half = halfOf(road);
        // Cut off by the mesh's own edge.
        if (std::max(std::abs(at.x()), std::abs(at.y())) > m_radius - 1e-6)
            return {0.0, false, half};
        // On a road that runs on past it: no farther than to that one's far side, however wide it
        // is. The end may lie up to kLinkReach off that one's centreline.
        const auto onto = [&](int through) {
            const auto [off, along] = beside(at, through);
            const double there = m_ends.size() == m_mesh.roads.size() ? halfAt(through, along) : halfOf(through);
            return End{std::clamp(there - off, 0.0, half), false, half};
        };
        const auto runsOn = [&](const std::pair<int, bool> &other) {
            return dot(wayOut(road, first), wayOut(other.first, other.second)) < -kRunsOn;
        };
        QList<std::pair<int, bool>> others;
        for (const Mesh::Link &link : m_mesh.links.value(linkKey(road, point))) {
            const int end = endAt(m_mesh, link.road, link.point);
            if (end == 0) {
                End on = onto(link.road);
                // A road not split where this one ends, yet leading on from it: narrowed to.
                if (halfOf(link.road) < half - 0.05
                    && leadsOn(link.road, m_mesh.along[link.road][link.point], at, wayOut(road, first)))
                    on.half = halfOf(link.road);
                return on;
            }
            const std::pair<int, bool> other{link.road, end < 0};
            if (other != std::pair(road, first) && !others.contains(other))
                others.append(other);
        }
        if (others.isEmpty()) {
            // On another road's middle with no point of it there: the tiles leave out one that lies
            // on a straight.
            int through = -1;
            nearSegments(m_mesh, at, at, kLinkReach, [&](int index) {
                const Mesh::Segment &s = m_mesh.segments[index];
                if (through >= 0 || s.road == road || !m_meeting.at(road, s.road, at))
                    return;
                const QPointF d = s.b - s.a;
                const double t = std::clamp(dot(at - s.a, d) / std::max(1e-9, dot(d, d)), 0.0, 1.0);
                if (length(at - (s.a + d * t)) <= kLinkReach)
                    through = s.road;
            });
            return through >= 0 ? onto(through) : End{half, true, half};
        }
        // Two pieces of one road, their join rounded into one curve (roundedRoads): within 20° of
        // straight on there is nothing to curve round.
        if (others.size() == 1) {
            const auto [other, otherFirst] = others.first();
            if (std::abs(halfOf(other) - half) < 0.05)
                return {half, dot(wayOut(road, first), wayOut(other, otherFirst)) > -0.94, half};
            if (!runsOn(others.first()))
                return {half, true, half};
            // Into a narrower one: narrowed to it. A wider one comes to this one's width itself.
            const double to = std::min(half, halfOf(other));
            return {to, false, to};
        }
        // Two others that run on into each other, within 30°, are as one road past this end.
        for (int a = 0; a < others.size(); ++a) {
            for (int b = a + 1; b < others.size(); ++b) {
                if (dot(wayOut(others[a].first, others[a].second), wayOut(others[b].first, others[b].second)) < -kRunsOn) {
                    const End one = onto(others[a].first);
                    const End two = onto(others[b].first);
                    End end = one.reach < two.reach ? one : two;
                    // A branch leaving that road starts at its width.
                    for (const auto &other : {others[a], others[b]}) {
                        if (runsOn(other) && halfOf(other.first) > half + 0.05)
                            end.half = halfOf(other.first);
                    }
                    return end;
                }
            }
        }
        // A fork: no end to curve round where one runs on, and a branch starts at the width of
        // the road it leaves.
        bool ahead = false;
        double wide = half;
        for (const auto &other : std::as_const(others)) {
            if (runsOn(other)) {
                ahead = true;
                if (halfOf(other.first) > half + 0.05)
                    wide = std::max(wide, halfOf(other.first));
            }
        }
        return {half, !ahead, wide};
    }

    // Half round a road's end, from one side to the other.
    QPolygonF capOf(int road, bool first) const {
        const QPolygonF &p = m_mesh.roads[road].points;
        const QPointF out = wayOut(road, first);
        const QPointF side(-out.y(), out.x());
        const double half = halfOf(road);
        QPolygonF curve;
        for (double deg = 0; deg <= 180.0; deg += kCapStepDeg) {
            const double a = qDegreesToRadians(deg);
            curve.append((first ? p.first() : p.last()) + side * (half * std::cos(a)) + out * (half * std::sin(a)));
        }
        return curve;
    }

    // Keeps what of `line`, an edge of `road`, lies in no carriageway it opens into, in pieces
    // of `shortest` metres or more.
    void cut(int road, const QPolygonF &line, double shortest) {
        const bool tunnel = m_mesh.roads[road].flags & Tunnel;
        QPolygonF piece;
        const auto flush = [&]() {
            double total = 0;
            for (qsizetype i = 0; i + 1 < piece.size(); ++i)
                total += length(piece[i + 1] - piece[i]);
            if (total > std::max(shortest, 1e-3))
                m_pieces.append({piece, tunnel});
            piece.clear();
        };
        for (qsizetype i = 0; i + 1 < line.size(); ++i) {
            const QPointF a = line[i];
            const QPointF b = line[i + 1];
            const double l = length(b - a);
            if (l < 1e-6)
                continue;
            hidden(road, a, (b - a) / l, l);
            // From where the last hidden stretch ends to where the next begins.
            double from = 0;
            for (const auto &[begin, end] : std::as_const(m_hidden)) {
                if (begin > from)
                    appendPoints(piece, {a + (b - a) * (from / l), a + (b - a) * (begin / l)});
                if (end > from) {
                    flush();
                    from = end;
                }
            }
            if (from < l)
                appendPoints(piece, {a + (b - a) * (from / l), b});
        }
        flush();
    }

    // Fills m_hidden with the stretches, in order, of the line from `a` along `way` for `l` metres
    // that lie inside a carriageway `road` opens into, its own included: the inside of a tight bend.
    void hidden(int road, QPointF a, QPointF way, double l) {
        m_hidden.clear();
        ++m_pass;
        const QPointF b = a + way * l;
        nearSegments(m_mesh, a, b, kMaxHalfWidth, [&](int index) {
            if (m_seen[index] == m_pass)
                return;
            m_seen[index] = m_pass;
            const Mesh::Segment &s = m_mesh.segments[index];
            const double half = halfOf(s.road) - kCoverSlack;
            const double sl = length(s.b - s.a);
            if (sl < 1e-6)
                return;
            const QPointF d = (s.b - s.a) / sl;
            // The line in the segment's own frame: along it from its first point, and off it.
            const double x = dot(a - s.a, d);
            const double y = d.x() * (a.y() - s.a.y()) - d.y() * (a.x() - s.a.x());
            const double dx = dot(way, d);
            const double dy = d.x() * way.y() - d.y() * way.x();
            const double widest = std::max({halfOf(s.road), m_ends[s.road].first.half, m_ends[s.road].second.half});
            if ((y > widest && y + dy * l > widest) || (y < -widest && y + dy * l < -widest))
                return;
            // Its rectangle — in steps where it changes width — and round each of its points.
            const auto add = [&](double from, double to) {
                from = std::max(from, 0.0);
                to = std::min(to, l);
                if (from < to && (s.road == road || m_meeting.at(road, s.road, a + way * from)))
                    m_hidden.append({from, to});
            };
            // The stretch where `at + step * t` lies between lo and hi.
            const auto within = [](double at, double step, double lo, double hi, double *from, double *to) {
                if (std::abs(step) < 1e-12) {
                    if (at < lo || at > hi)
                        *to = -std::numeric_limits<double>::infinity();
                    return;
                }
                const double p = (lo - at) / step;
                const double q = (hi - at) / step;
                *from = std::max(*from, std::min(p, q));
                *to = std::min(*to, std::max(p, q));
            };
            const auto rectangle = [&](double begin, double end, double wide) {
                double from = 0;
                double to = l;
                within(x, dx, begin, end, &from, &to);
                within(y, dy, -wide, wide, &from, &to);
                add(from, to);
            };
            const double total = m_mesh.along[s.road].last();
            const double start = m_mesh.along[s.road][s.point];
            const double taper = m_tapers[s.road];
            if (taper > 0 && (start < taper || start + sl > total - taper)) {
                for (double at = 0; at < sl; at += kTaperStep) {
                    const double next = std::min(at + kTaperStep, sl);
                    rectangle(at, next,
                              std::min(halfAt(s.road, start + at), halfAt(s.road, start + next)) - kCoverSlack);
                }
            } else {
                rectangle(0.0, sl, half);
            }
            const auto disc = [&](double centre, double radius) {
                const double along = (centre - x) * dx - y * dy;
                const double left = radius * radius - ((x - centre) * (x - centre) + y * y - along * along);
                if (radius > 0 && left > 0)
                    add(along - std::sqrt(left), along + std::sqrt(left));
            };
            const auto &[firstEnd, lastEnd] = m_ends[s.road];
            disc(0.0, (s.point > 0 ? jointReach(s.road, start) : firstEnd.reach) - kCoverSlack);
            disc(sl, (s.point + 2 < m_mesh.roads[s.road].points.size() ? jointReach(s.road, start + sl) : lastEnd.reach)
                         - kCoverSlack);
        });
        std::sort(m_hidden.begin(), m_hidden.end());
    }

    // The pieces joined where their ends meet, nearest first, their corners rounded into kerbs.
    QList<Line> joined() const {
        struct Pair {
            double apart;
            int a;
            int b;
        };
        // End 2k is piece k's first point, 2k + 1 its last.
        const auto pointOf = [&](int end) {
            const QPolygonF &p = m_pieces[end / 2].points;
            return end % 2 ? p.last() : p.first();
        };
        const int ends = int(m_pieces.size()) * 2;
        QHash<quint64, QList<int>> grid;
        const auto key = [](QPointF p, int dx, int dy) {
            return cellKey(int(std::floor(p.x())) + dx, int(std::floor(p.y())) + dy);
        };
        for (int e = 0; e < ends; ++e)
            grid[key(pointOf(e), 0, 0)].append(e);
        QList<Pair> pairs;
        for (int e = 0; e < ends; ++e) {
            for (int dx = -1; dx <= 1; ++dx) {
                for (int dy = -1; dy <= 1; ++dy) {
                    for (const int other : grid.value(key(pointOf(e), dx, dy))) {
                        const double apart = length(pointOf(other) - pointOf(e));
                        // A piece shorter than the reach is not joined to itself.
                        if (other > e && apart <= kJoinReach && m_pieces[e / 2].tunnel == m_pieces[other / 2].tunnel
                            && (other / 2 != e / 2 || m_pieces[e / 2].points.size() > 3))
                            pairs.append({apart, e, other});
                    }
                }
            }
        }
        std::sort(pairs.begin(), pairs.end(), [](const Pair &a, const Pair &b) { return a.apart < b.apart; });
        QList<int> next(ends, -1);
        for (const Pair &p : std::as_const(pairs)) {
            if (next[p.a] < 0 && next[p.b] < 0) {
                next[p.a] = p.b;
                next[p.b] = p.a;
            }
        }

        QList<Line> lines;
        QList<bool> used(m_pieces.size(), false);
        const auto follow = [&](int start) {
            Line line{{}, false, m_pieces[start / 2].tunnel};
            for (int e = start; e >= 0;) {
                if (used[e / 2]) {
                    line.closed = true;
                    break;
                }
                used[e / 2] = true;
                QPolygonF points = m_pieces[e / 2].points;
                if (e % 2)
                    std::reverse(points.begin(), points.end());
                meet(line.points, points);
                e = next[e ^ 1];
            }
            if (line.closed) {
                // The last piece's end meets the first's beginning.
                QPolygonF start = line.points.mid(0, 2);
                QPolygonF tail = line.points;
                meet(tail, start);
                tail.removeLast();
                tail.removeFirst();
                line.points = tail;
            }
            line.points = kerbed(line.points, line.closed);
            double total = 0;
            for (qsizetype i = 0; i + 1 < line.points.size(); ++i)
                total += length(line.points[i + 1] - line.points[i]);
            if (total > kShortestLine)
                lines.append(line);
        };
        for (int e = 0; e < ends; ++e) {
            if (next[e] < 0 && !used[e / 2])
                follow(e);
        }
        for (int k = 0; k < m_pieces.size(); ++k) {
            if (!used[k])
                follow(2 * k);
        }
        return lines;
    }

    // `more` put on the end of `line`: at the corner their last and first segments make where the
    // two cross near there, else halfway between their ends. What either has past that point is
    // left out, or the line would turn back on itself for a few centimetres.
    static void meet(QPolygonF &line, const QPolygonF &more) {
        if (line.size() < 2 || more.size() < 2) {
            appendPoints(line, more);
            return;
        }
        const QPointF p = line.last();
        const QPointF q = more.first();
        // Over kWayReach or more: the last bit cut off a line may be a hair long and point anywhere.
        qsizetype back = line.size() - 2;
        while (back > 0 && length(p - line[back]) < kWayReach)
            --back;
        qsizetype on = 1;
        while (on + 1 < more.size() && length(more[on] - q) < kWayReach)
            ++on;
        const QPointF in = unit(p - line[back]);
        const QPointF out = unit(more[on] - q);
        const double cross = in.x() * out.y() - in.y() * out.x();
        QPointF at = (p + q) / 2;
        if (std::abs(cross) > 0.09) {
            const QPointF gap = q - p;
            const QPointF corner = p + in * ((gap.x() * out.y() - gap.y() * out.x()) / cross);
            if (length(corner - p) < kJoinReach && length(corner - q) < kJoinReach)
                at = corner;
        }
        // A point abreast of it but to the side stays: without it a long segment would run slanting
        // from its far end to the join.
        const auto past = [&](QPointF point, double before) {
            return (before <= -kJoinStep && length(point - at) < 2 * kJoinReach) || length(point - at) < kJoinStep;
        };
        while (line.size() > 1 && past(line.last(), dot(at - line.last(), in)))
            line.removeLast();
        qsizetype from = 0;
        while (from + 1 < more.size() && past(more[from], dot(more[from] - at, out)))
            ++from;
        appendPoints(line, {at});
        appendPoints(line, more.mid(from));
    }

    static QPolygonF kerbed(const QPolygonF &line, bool closed) {
        const qsizetype n = line.size();
        if (n < 3)
            return line;
        QPolygonF out;
        for (qsizetype i = 0; i < n; ++i) {
            const QPointF at = line[i];
            const QPointF from = line[(i + n - 1) % n];
            const QPointF to = line[(i + 1) % n];
            if (!closed && (i == 0 || i + 1 == n))
                appendPoints(out, {at});
            else
                appendPoints(out, roundCorner(from, at, to, kKerbReach, std::numeric_limits<double>::infinity()));
        }
        return out;
    }

    const Mesh &m_mesh;
    const Meeting &m_meeting;
    const double m_radius;
    QList<std::pair<End, End>> m_ends;
    // taperLength() of each road.
    QList<double> m_tapers;
    QList<Piece> m_pieces;
    // hidden()'s answer, and the segments it has looked at this pass.
    QList<std::pair<double, double>> m_hidden;
    QList<int> m_seen;
    int m_pass = 0;
};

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
            // In the cells it runs through, a long one in pieces: a slanting one's box is mostly
            // nowhere near it.
            const QPointF d = points[j + 1] - points[j];
            const int pieces = std::max(1, int(std::ceil(length(d) / kCell)));
            for (int k = 0; k < pieces; ++k) {
                const QRectF box = QRectF(points[j] + d * (double(k) / pieces), points[j] + d * (double(k + 1) / pieces))
                                       .normalized();
                for (int x = cellOf(box.left()); x <= cellOf(box.right()); ++x) {
                    for (int y = cellOf(box.top()); y <= cellOf(box.bottom()); ++y) {
                        QList<int> &cell = mesh.cells[cellKey(x, y)];
                        if (cell.isEmpty() || cell.last() != index)
                            cell.append(index);
                    }
                }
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
                        // A bridge's point over the road below is no way down to it: roads at two
                        // levels meet only where one of them ends.
                        if (levelOf(mesh.roads[l.road]) != levelOf(mesh.roads[i])
                            && endAt(mesh, i, j) == 0 && endAt(mesh, l.road, l.point) == 0)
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

    const Meeting meeting(mesh);
    EdgeLines edges(mesh, meeting, radius);
    for (const EdgeLines::Line &line : edges.trace())
        addRibbon(vertices, indices, line.points, line.closed, kEdgeHalf, line.tunnel ? kInTunnel : 0.0f, 0.0);

    // The lane lines, stopped where another road crosses.
    for (int i = 0; i < mesh.roads.size(); ++i) {
        const Road &road = mesh.roads[i];
        const Profile p = profile(road);
        if (!p.marked || p.lanes < 2)
            continue;
        const float flags = kDashed + ((road.flags & Tunnel) ? kInTunnel : 0.0f);
        QList<double> halves;
        const QPolygonF centre = edges.shape(i, &halves);
        for (int lane = 1; lane < p.lanes; ++lane) {
            // The lanes narrow with the road.
            QList<double> offsets = halves;
            for (double &offset : offsets)
                offset *= 2.0 * lane / p.lanes - 1.0;
            const QPolygonF line = offsetLine(centre, offsets);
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
                    if (inCrossingRoad(mesh, meeting, at, dir, i)) {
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
