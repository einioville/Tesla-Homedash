#include "roadfollower.hh"

#include <QVarLengthArray>
#include <QtMath>

#include <algorithm>
#include <cmath>

namespace {
// The place runs at the speed the car reported, corrected toward the maps' car only beyond a band
// of kBandM or kBandS of road, over kCorrectionS and at most kMaxCorrection: the maps' car slows
// for a fix that comes late and makes the road up after, which the car shown need not copy. The
// pace eases over kPaceEaseS.
constexpr double kBandM = 2.0;
constexpr double kBandS = 0.5;
constexpr double kCorrectionS = 3.0;
constexpr double kMaxCorrection = 4.0;
constexpr double kPaceEaseS = 0.4;
// The speedometer reads a few per cent over the road actually driven, so the gap is also summed
// into a lasting offset of the pace, over kOffsetS squared, at most kMaxOffset; within the band
// the car would otherwise sit at its far edge.
constexpr double kOffsetS = 8.0;
constexpr double kMaxOffset = 3.0;
// Stopped at the end of a road while the car reports this speed, the car is found again.
constexpr double kStuckSpeed = 1.0;
// A gap wider than this is not driven: the car is put where the maps' car is.
constexpr double kTargetReachM = 30.0;
// Where a point lies on the way, a metre further along it weighs as kAlongWeight metres off it: a
// way that bends back near a fix further on must not take it from where the fix really is.
constexpr double kAlongWeight = 0.05;
// A fix this far off the way is off it; two in a row, and the car is put on the road they are on.
constexpr double kOffPathM = 8.0;
// This long with the maps' car off every road, and the caller shows the maps' car itself; this
// long on one before the car is put on it. Round a car park the maps' car comes within reach of
// a road and leaves it again, and each change glides.
constexpr double kOffRoadS = 2.0;
constexpr double kOnRoadS = 1.0;
// The maps' car moving this far in one frame jumped (nothing asked for a while): start afresh.
constexpr double kJumpM = 30.0;
// At a junction each way is followed kChoiceM past the newest fix's distance; one at least
// kChoiceNearM from the junction decides. A degree of turn weighs as kChoiceDegM metres, so of two
// ways passing alike, the straighter wins.
constexpr double kChoiceM = 15.0;
constexpr double kChoiceNearM = 3.0;
constexpr double kChoiceDegM = 0.05;
// Without a fix ahead: another road costs kSwitchDeg, a smaller one kClassDeg a class.
constexpr double kSwitchDeg = 20.0;
constexpr double kClassDeg = 5.0;
constexpr double kMaxTurnDeg = 150.0;
// The car shown is the lane averaged over kSmoothM of road either side of its place, in
// kSmoothSamples a side: a junction's corner and the hop from one road's end to the next become a
// curve, and a steady bend is followed within kSmoothM²/6R (8 cm in a 50 m bend). Steering after
// the place instead (pure pursuit) cut every bend by L²/2R, a metre and more in town.
constexpr double kSmoothM = 5.0;
constexpr int kSmoothSamples = 5;
// The way behind is kept every kTrailStepM for kTrailM; the way ahead is looked along kLookaheadM.
constexpr double kTrailStepM = 2.0;
constexpr double kTrailM = 150.0;
constexpr double kLookaheadM = 120.0;
constexpr int kKeptMarks = 8;
// The longest integration step.
constexpr double kStepS = 1.0 / 60.0;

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

// Degrees clockwise from north of a direction east, north.
double bearing(QPointF d) {
    return qRadiansToDegrees(std::atan2(d.x(), d.y()));
}

// Degrees from `from` to `to`, in [-180, 180].
double turn(double from, double to) {
    return std::remainder(to - from, 360.0);
}

// The right of a way east, north.
QPointF rightOf(QPointF travel) {
    return {travel.y(), -travel.x()};
}

double segmentDistance(QPointF p, QPointF a, QPointF b, double *fraction = nullptr) {
    const QPointF d = b - a;
    const double l2 = dot(d, d);
    const double t = l2 > 1e-12 ? std::clamp(dot(p - a, d) / l2, 0.0, 1.0) : 0.0;
    if (fraction)
        *fraction = t;
    return length(p - (a + d * t));
}
}  // namespace

void RoadFollower::setMesh(const roadmesh::Mesh *mesh, QPointF shift) {
    for (TrailPoint &p : m_trail)
        p.at += shift;
    for (Mark &m : m_marks)
        m.at += shift;
    m_lastMapAt += shift;
    const bool onRoad = m_onRoad && m_mesh && mesh;
    m_mesh = mesh;
    if (!onRoad) {
        m_onRoad = false;
        return;
    }
    // Found again where it was: the new mesh rounds the same roads the same way.
    const roadmesh::Snap snap = roadmesh::snap(*mesh, m_centre + shift, bearing(m_travel), -1);
    if (!snap.onRoad) {
        m_onRoad = false;
        return;
    }
    m_place = placeOf(snap);
    m_centre = centreAt(m_place);
    m_travel = travelAt(m_place);
}

void RoadFollower::reset() {
    m_onRoad = false;
    m_hasMapAt = false;
    m_trail.clear();
    m_marks.clear();
    m_offRoadS = 0;
    m_onRoadS = 0;
    m_last = -1;
}

void RoadFollower::addFix(QPointF at) {
    m_marks.append({at, std::numeric_limits<double>::quiet_NaN()});
    if (m_marks.size() > kKeptMarks)
        m_marks.removeFirst();
    if (!m_onRoad || !m_mesh)
        return;
    const PathHit hit = onPath(at);
    if (hit.found && hit.off <= kOffPathM) {
        m_marks.last().odometer = hit.odometer;
        return;
    }
    // Two fixes in a row off the way: the turn went the other way. Onto their road; the caller
    // glides the car there.
    const qsizetype n = m_marks.size();
    if (n >= 2 && std::isnan(m_marks[n - 2].odometer) && m_hasMapAt) {
        const double heading = bearing(at - m_marks[n - 2].at);
        const roadmesh::Snap snap = roadmesh::snap(*m_mesh, m_lastMapAt, heading, -1);
        if (snap.onRoad) {
            m_place = placeOf(snap);
            m_trail.clear();
            m_jumped = true;
            markFixes();
        }
    }
}

RoadFollower::Pose RoadFollower::advance(double nowS, QPointF mapAt, double mapHeading, double speed) {
    const double dt = m_last < 0 ? 0.0 : std::clamp(nowS - m_last, 0.0, 0.5);
    m_last = std::max(m_last, nowS);
    Pose pose;
    if (!m_mesh)
        return pose;
    const bool jumped = m_hasMapAt && length(mapAt - m_lastMapAt) > kJumpM;
    m_lastMapAt = mapAt;
    m_hasMapAt = true;

    if (!m_onRoad || jumped) {
        const roadmesh::Snap snap = roadmesh::snap(*m_mesh, mapAt, mapHeading, -1);
        m_onRoadS = snap.onRoad ? m_onRoadS + dt : 0.0;
        if (!snap.onRoad || (!jumped && m_onRoadS < kOnRoadS)) {
            m_onRoad = false;
            return pose;
        }
        putOn(snap);
        pose.jumped = true;
    } else {
        // Off every road a while: off the roads, where the caller shows the maps' car.
        const roadmesh::Snap where = roadmesh::snap(*m_mesh, mapAt, mapHeading, m_place.road);
        m_offRoadS = where.onRoad ? 0.0 : m_offRoadS + dt;
        if (m_offRoadS > kOffRoadS) {
            m_onRoad = false;
            return pose;
        }
        double target = targetOf(mapAt);
        if (!std::isnan(target) && std::abs(target - m_odometer) > kTargetReachM) {
            const roadmesh::Snap snap = roadmesh::snap(*m_mesh, mapAt, mapHeading, -1);
            if (snap.onRoad) {
                putOn(snap);
                pose.jumped = true;
                target = m_odometer;
            }
        }
        for (double left = dt; left > 1e-9;) {
            const double h = std::min(left, kStepS);
            left -= h;
            const double gap = std::isnan(target) ? 0.0 : target - m_odometer;
            const double band = std::max(kBandM, speed * kBandS);
            const double beyond = std::abs(gap) > band ? gap - std::copysign(band, gap) : 0.0;
            const double correction = std::clamp(beyond / kCorrectionS, -kMaxCorrection, kMaxCorrection);
            if (speed > 0)
                m_offset = std::clamp(m_offset + gap / (kOffsetS * kOffsetS) * h, -kMaxOffset, kMaxOffset);
            // The offset corrects the speedometer, so a car reporting no speed runs on the
            // correction alone: with the offset, a stopped car would creep on and never rest.
            const double wanted = std::max(0.0, (speed > 0 ? speed + m_offset : 0.0) + correction);
            m_pace += (wanted - m_pace) * (1.0 - std::exp(-h / kPaceEaseS));
            if (wanted < 0.05 && m_pace < 0.05)
                m_pace = 0.0;
            const double want = m_pace * h;
            const double went = move(m_place, want, true);
            m_odometer += went;
            if (went < want - 1e-9 && speed > kStuckSpeed) {
                const roadmesh::Snap snap = roadmesh::snap(*m_mesh, mapAt, mapHeading, -1);
                if (snap.onRoad) {
                    putOn(snap);
                    pose.jumped = true;
                    break;
                }
            }
            if (went < want - 1e-9)
                m_pace = 0.0;   // a dead end: the next fixes find the car's road
            pushTrail();
        }
    }
    m_centre = centreAt(m_place);
    m_travel = travelAt(m_place);

    pose.onRoad = true;
    shown(&pose.at, &pose.heading);
    pose.jumped = pose.jumped || m_jumped;
    m_jumped = false;
    pose.tunnel = m_mesh->roads[m_place.road].flags & roadmesh::Tunnel;
    return pose;
}

bool RoadFollower::settling() const {
    return m_onRoad && m_mesh && m_pace > 0;
}

void RoadFollower::shown(QPointF *at, double *heading) const {
    const QPointF here = laneAt(m_place);
    // As far along either way as both reach: a window lopsided toward the way ahead would set
    // the car forward, at the start of the trail and before a dead end.
    QPointF behind[kSmoothSamples];
    QPointF ahead[kSmoothSamples];
    int back = 0;
    for (; back < kSmoothSamples; ++back) {
        const double odometer = m_odometer - kSmoothM * (back + 1) / kSmoothSamples;
        if (m_trail.isEmpty() || odometer < m_trail.first().odometer)
            break;
        qsizetype k = m_trail.size() - 1;
        while (k > 0 && m_trail[k].odometer > odometer)
            --k;
        const TrailPoint &a = m_trail[k];
        const TrailPoint b = k + 1 < m_trail.size() ? m_trail[k + 1] : TrailPoint{here, m_odometer};
        const double span = b.odometer - a.odometer;
        behind[back] = span > 1e-9 ? a.at + (b.at - a.at) * ((odometer - a.odometer) / span) : a.at;
    }
    int front = 0;
    Place place = m_place;
    for (; front < kSmoothSamples; ++front) {
        const double step = kSmoothM / kSmoothSamples;
        if (move(place, step, true) < step * 0.99)
            break;
        ahead[front] = laneAt(place);
    }
    const int n = std::min(back, front);
    QPointF sumBehind;
    QPointF sumAhead;
    for (int k = 0; k < n; ++k) {
        sumBehind += behind[k];
        sumAhead += ahead[k];
    }
    *at = (here + sumBehind + sumAhead) / (2 * n + 1);
    const QPointF way = sumAhead - sumBehind;
    *heading = std::fmod(bearing(n > 0 && length(way) > 1e-6 ? way : travelAt(m_place)) + 720.0, 360.0);
}

void RoadFollower::putOn(const roadmesh::Snap &snap) {
    m_onRoad = true;
    m_place = placeOf(snap);
    m_odometer = 0;
    m_pace = 0;
    m_offRoadS = 0;
    m_trail.clear();
    m_jumped = true;
    markFixes();
}

void RoadFollower::markFixes() {
    for (Mark &m : m_marks) {
        const PathHit hit = onPath(m.at);
        m.odometer = hit.found && hit.off <= kOffPathM ? hit.odometer : std::numeric_limits<double>::quiet_NaN();
    }
}

double RoadFollower::targetOf(QPointF mapAt) const {
    // The maps' car lies on the line between two consecutive fixes.
    double best = std::numeric_limits<double>::infinity();
    double target = std::numeric_limits<double>::quiet_NaN();
    for (qsizetype i = 0; i + 1 < m_marks.size(); ++i) {
        const Mark &a = m_marks[i];
        const Mark &b = m_marks[i + 1];
        double f = 0;
        const double off = segmentDistance(mapAt, a.at, b.at, &f);
        if (off < best) {
            best = off;
            target = std::isnan(a.odometer) || std::isnan(b.odometer)
                         ? std::numeric_limits<double>::quiet_NaN()
                         : a.odometer + (b.odometer - a.odometer) * f;
        }
    }
    if (best < 1.0 && !std::isnan(target))
        return target;
    // Not between two fixes on the way: where it lies nearest the way.
    const PathHit hit = onPath(mapAt);
    return hit.found && hit.off <= kOffPathM ? hit.odometer : std::numeric_limits<double>::quiet_NaN();
}

RoadFollower::Place RoadFollower::placeOf(const roadmesh::Snap &snap) const {
    const QList<double> &along = m_mesh->along[snap.road];
    return {snap.road, snap.segment,
            along[snap.segment] + snap.fraction * (along[snap.segment + 1] - along[snap.segment]), snap.forward};
}

QPointF RoadFollower::centreAt(const Place &place) const {
    const QPolygonF &line = m_mesh->roads[place.road].points;
    const QList<double> &along = m_mesh->along[place.road];
    const int s = place.segment;
    const double span = along[s + 1] - along[s];
    const double f = span > 1e-9 ? std::clamp((place.along - along[s]) / span, 0.0, 1.0) : 0.0;
    return line[s] + (line[s + 1] - line[s]) * f;
}

QPointF RoadFollower::tangentAt(int road, int point) const {
    const QPolygonF &line = m_mesh->roads[road].points;
    QPointF sum;
    if (point > 0)
        sum += unit(line[point] - line[point - 1]);
    if (point + 1 < line.size())
        sum += unit(line[point + 1] - line[point]);
    return unit(sum);
}

QPointF RoadFollower::travelAt(const Place &place) const {
    const QList<double> &along = m_mesh->along[place.road];
    const int s = place.segment;
    const double span = along[s + 1] - along[s];
    const double f = span > 1e-9 ? std::clamp((place.along - along[s]) / span, 0.0, 1.0) : 0.0;
    QPointF t = unit(tangentAt(place.road, s) * (1 - f) + tangentAt(place.road, s + 1) * f);
    if (t.isNull())
        t = unit(m_mesh->roads[place.road].points[s + 1] - m_mesh->roads[place.road].points[s]);
    return place.forward ? t : -t;
}

QPointF RoadFollower::laneAt(const Place &place) const {
    return centreAt(place) + rightOf(travelAt(place)) * roadmesh::laneOffset(m_mesh->roads[place.road]);
}

double RoadFollower::move(Place &place, double metres, bool guided) const {
    double left = metres;
    // Bounded: a junction of points a hair apart must not spin here.
    for (int guard = 0; left > 1e-9 && guard < 1000; ++guard) {
        const QList<double> &along = m_mesh->along[place.road];
        const int next = place.forward ? place.segment + 1 : place.segment;
        const double room = std::abs(along[next] - place.along);
        if (left < room) {
            place.along += place.forward ? left : -left;
            return metres;
        }
        left -= room;
        place.along = along[next];
        if (!turnAt(place, next, guided))
            return metres - left;
    }
    return metres - left;
}

bool RoadFollower::turnAt(Place &place, int point, bool guided) const {
    const roadmesh::Mesh &mesh = *m_mesh;
    const QPolygonF &line = mesh.roads[place.road].points;
    const int from = place.forward ? point - 1 : point + 1;
    if (from < 0 || from >= line.size())
        return false;
    const QPointF in = unit(line[point] - line[from]);
    const double inHeading = bearing(in);
    const int kind = mesh.roads[place.road].kind;

    struct Way {
        Place place;
        double cost;
    };
    QVarLengthArray<Way, 8> ways;
    bool againstOneway = false;
    const auto consider = [&](int road, int at, bool forward) {
        const QPolygonF &l = mesh.roads[road].points;
        const int to = forward ? at + 1 : at - 1;
        if (to < 0 || to >= l.size())
            return;
        const qint8 oneway = mesh.roads[road].oneway;
        if (!againstOneway && ((oneway > 0 && !forward) || (oneway < 0 && forward)))
            return;
        const double turnDeg = std::abs(turn(inHeading, bearing(l[to] - l[at])));
        if (turnDeg > kMaxTurnDeg)
            return;
        double cost = turnDeg;
        if (road != place.road)
            cost += kSwitchDeg + kClassDeg * std::max(0, int(mesh.roads[road].kind) - kind);
        ways.append({{road, forward ? at : at - 1, mesh.along[road][at], forward}, cost});
    };
    const QList<roadmesh::Mesh::Link> links = mesh.links.value(roadmesh::linkKey(place.road, point));
    consider(place.road, point, place.forward);
    for (const roadmesh::Mesh::Link &link : links) {
        consider(link.road, link.point, true);
        consider(link.road, link.point, false);
    }
    // No way on that its one-way rules allow, yet the car is here: OSM's directions are wrong,
    // or the car was put on the road the wrong way. Better on than stopped dead.
    if (ways.isEmpty()) {
        againstOneway = true;
        for (const roadmesh::Mesh::Link &link : links) {
            consider(link.road, link.point, true);
            consider(link.road, link.point, false);
        }
    }
    if (ways.isEmpty())
        return false;

    if (guided && ways.size() > 1 && !m_marks.isEmpty()) {
        const QPointF toFix = m_marks.last().at - line[point];
        const double far = length(toFix);
        // A fix behind the junction says nothing about the way on.
        if (far > kChoiceNearM && dot(toFix, in) > -0.3 * far) {
            for (Way &way : ways)
                way.cost = passesFix(way.place, far + kChoiceM) + way.cost * kChoiceDegM;
        }
    }
    place = std::min_element(ways.begin(), ways.end(), [](const Way &a, const Way &b) { return a.cost < b.cost; })->place;
    return true;
}

double RoadFollower::passesFix(Place place, double reach) const {
    const QPointF fix = m_marks.last().at;
    QPointF previous = centreAt(place);
    double nearest = length(fix - previous);
    for (double walked = 0; walked < reach;) {
        const double went = move(place, kTrailStepM, false);
        if (went <= 1e-9)
            break;
        walked += went;
        const QPointF next = centreAt(place);
        nearest = std::min(nearest, segmentDistance(fix, previous, next));
        previous = next;
    }
    return nearest;
}

RoadFollower::PathHit RoadFollower::onPath(QPointF at) const {
    PathHit best;
    double bestCost = 0;
    const auto consider = [&](QPointF a, double odometerA, QPointF b, double odometerB) {
        double t = 0;
        const double off = segmentDistance(at, a, b, &t);
        const double odometer = odometerA + (odometerB - odometerA) * t;
        const double cost = off + kAlongWeight * std::abs(odometer - m_odometer);
        if (!best.found || cost < bestCost) {
            best = {true, off, odometer};
            bestCost = cost;
        }
    };
    // Behind: the trail, up to the place.
    const QPointF here = laneAt(m_place);
    for (qsizetype i = 0; i < m_trail.size(); ++i) {
        const TrailPoint &a = m_trail[i];
        const TrailPoint b = i + 1 < m_trail.size() ? m_trail[i + 1] : TrailPoint{here, m_odometer};
        consider(a.at, a.odometer, b.at, b.odometer);
    }
    // Ahead: the way the car will go.
    Place ahead = m_place;
    QPointF previous = here;
    for (double walked = 0; walked < kLookaheadM;) {
        const double went = move(ahead, kTrailStepM, true);
        if (went <= 1e-9)
            break;
        const QPointF next = laneAt(ahead);
        consider(previous, m_odometer + walked, next, m_odometer + walked + went);
        walked += went;
        previous = next;
    }
    return best;
}

void RoadFollower::pushTrail() {
    const QPointF here = laneAt(m_place);
    if (!m_trail.isEmpty() && length(here - m_trail.last().at) < kTrailStepM)
        return;
    m_trail.append({here, m_odometer});
    while (!m_trail.isEmpty() && m_trail.first().odometer < m_odometer - kTrailM)
        m_trail.removeFirst();
}
