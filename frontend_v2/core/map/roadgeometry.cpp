#include "roadgeometry.hh"

#include "../frameticker.hh"
#include "../logger.hh"
#include "../tesla/carmotion.hh"
#include "roadnetwork.hh"
#include "webmercator.hh"

#include <QtConcurrent/QtConcurrentRun>
#include <QtMath>

#include <algorithm>
#include <cmath>

namespace {
const Logger logger = Logger::get("map");

// Ground metres: the mesh's reach round where it was built, and how far the car goes before
// the next build — which leaves it 180 m of mesh ahead while that runs.
constexpr double kRadiusM = 300.0;
constexpr double kRebuildM = 120.0;
// Tiles come in a burst of up to nine: one build once they have stopped coming.
constexpr int kSettleMs = 2000;
// A jump — the RoadFollower putting the car somewhere new, or taking over from the maps' car and
// handing back — glides out on a critically damped spring of kGlideRate (1/s, about 0.6 s), its
// turn of kTurnRate (about 0.3 s): a spring starts from rest, where an exponential ease set off
// at full speed, a jolt of its own.
constexpr double kGlideRate = 6.0;
constexpr double kTurnRate = 10.0;
// The camera's heading trails the car's on a spring of kChaseTurnRate (1/s), nothing fed forward:
// through a bend turning r degrees a second it is 2r / kChaseTurnRate behind — 13° round a
// roundabout at 20 km/h — and never more than kChaseTurnDeg. Its place follows on a spring of
// kChaseRate fed kChaseFeed of the car's speed, so the car runs 2(1 − kChaseFeed)/kChaseRate
// seconds of road ahead of it — 1.4 m at 50 km/h — and never more than kChaseReachM; further
// apart than kChaseLostM (the car put somewhere new), the camera starts over on it.
constexpr double kChaseTurnRate = 3.0;
constexpr double kChaseTurnDeg = 30.0;
constexpr double kChaseRate = 3.0;
constexpr double kChaseFeed = 0.85;
constexpr double kChaseReachM = 5.0;
constexpr double kChaseLostM = 30.0;
// The steps the car moves and turns by in the camera's frame: under a quarter of a pixel on the
// dashboard's card, which shows some 26 m across 620 of them.
constexpr float kCarStepM = 0.01f;
constexpr float kCarStepDeg = 0.2f;

// Pulls `offset` toward zero on a critically damped spring of `rate`, carrying its `velocity`.
template <typename T>
void settle(T &offset, T &velocity, double rate, double seconds) {
    constexpr double kStepS = 1.0 / 120.0;
    for (double left = seconds; left > 1e-9;) {
        const double h = std::min(left, kStepS);
        left -= h;
        velocity += (offset * (-rate * rate) - velocity * (2 * rate)) * h;
        offset += velocity * h;
    }
}
}  // namespace

RoadGeometry::RoadGeometry(QQuick3DObject *parent)
    : QQuick3DGeometry(parent), m_ticker(new FrameTicker([this]() {
          place();
          syncTicker();
      }, this)) {
    connect(&m_watcher, &QFutureWatcher<roadmesh::Mesh>::finished, this, &RoadGeometry::onBuilt);
    m_settle.setSingleShot(true);
    m_settle.setInterval(kSettleMs);
    connect(&m_settle, &QTimer::timeout, this, &RoadGeometry::onMoved);
    m_sinceRevision.start();
}

QObject *RoadGeometry::network() const {
    return m_network;
}

void RoadGeometry::setNetwork(QObject *network) {
    RoadNetwork *roads = qobject_cast<RoadNetwork *>(network);
    if (roads == m_network)
        return;
    if (m_network)
        disconnect(m_network, nullptr, this, nullptr);
    m_network = roads;
    if (m_network) {
        connect(m_network, &RoadNetwork::revisionChanged, this, [this]() {
            m_sinceRevision.restart();
            m_settle.start();
        });
    }
    emit networkChanged();
    onMoved();
}

QObject *RoadGeometry::motion() const {
    return m_motion;
}

void RoadGeometry::setMotion(QObject *motion) {
    CarMotion *car = qobject_cast<CarMotion *>(motion);
    if (car == m_motion)
        return;
    if (m_motion)
        disconnect(m_motion, nullptr, this, nullptr);
    m_motion = car;
    if (m_motion) {
        connect(m_motion, &CarMotion::positionChanged, this, &RoadGeometry::onMoved);
        connect(m_motion, &CarMotion::headingChanged, this, &RoadGeometry::onMoved);
        connect(m_motion, &CarMotion::sourceChanged, this, &RoadGeometry::connectTrack);
        connect(m_motion, &CarMotion::liveChanged, this, &RoadGeometry::syncTicker);
    }
    connectTrack();
    emit motionChanged();
    onMoved();
}

void RoadGeometry::setActive(bool active) {
    if (active == m_active)
        return;
    m_active = active;
    m_fresh = true;
    m_follower.reset();
    emit activeChanged();
    onMoved();
    syncTicker();
}

void RoadGeometry::setReversing(bool reversing) {
    if (reversing == m_reversing)
        return;
    m_reversing = reversing;
    m_follower.reset();
    emit reversingChanged();
    syncTicker();
}

CarTrack *RoadGeometry::track() const {
    return m_motion ? m_motion->track() : nullptr;
}

void RoadGeometry::connectTrack() {
    CarTrack *now = track();
    if (now == m_track)
        return;
    if (m_track)
        disconnect(m_track, nullptr, this, nullptr);
    m_track = now;
    if (m_track) {
        connect(m_track, &CarTrack::fixAdded, this, &RoadGeometry::onFix);
        connect(m_track, &CarTrack::changed, this, &RoadGeometry::syncTicker);
    }
}

void RoadGeometry::onMoved() {
    if (!m_motion || !m_network || !m_motion->valid())
        return;
    const double latitude = m_motion->latitude();
    const double longitude = m_motion->longitude();
    m_network->want(latitude, longitude);
    if (!m_active)
        return;
    maybeBuild(webmercator::merc(latitude, longitude), latitude);
    // While the ticker runs, it places the car on the frames.
    if (m_hasMesh && m_ticker->state() != QAbstractAnimation::Running)
        place();
    syncTicker();
}

void RoadGeometry::onFix(double latitude, double longitude) {
    if (!m_active || !m_hasMesh || m_reversing)
        return;
    m_follower.addFix(local(latitude, longitude));
    syncTicker();
}

QPointF RoadGeometry::local(double latitude, double longitude) const {
    return (webmercator::merc(latitude, longitude) - m_mesh.origin) * m_mesh.groundScale;
}

void RoadGeometry::syncTicker() {
    const bool run = m_active && m_hasMesh && m_motion && m_motion->live() && m_track
                     && (m_track->moving() || m_follower.settling() || !m_jump.isNull() || m_turnLeft != 0
                         || chasing());
    if (run && m_ticker->state() != QAbstractAnimation::Running)
        m_ticker->start();
    else if (!run && m_ticker->state() == QAbstractAnimation::Running)
        m_ticker->stop();
}

void RoadGeometry::maybeBuild(QPointF merc, double latitude) {
    if (m_watcher.isRunning())
        return;
    const QPointF away = (merc - m_mesh.origin) * m_mesh.groundScale;
    const bool far = !m_hasMesh || std::hypot(away.x(), away.y()) > kRebuildM;
    const bool newTiles = m_network->revision() != m_builtRevision && m_sinceRevision.elapsed() >= kSettleMs;
    if (!far && !newTiles)
        return;
    const double scale = std::cos(qDegreesToRadians(latitude));
    const QList<roadmesh::Road> roads = m_network->near(merc, kRadiusM / scale);
    m_builtRevision = m_network->revision();
    m_watcher.setFuture(QtConcurrent::run([roads, merc, scale]() {
        QElapsedTimer took;
        took.start();
        roadmesh::Mesh mesh = roadmesh::build(roads, merc, scale, kRadiusM);
        logger.debug(QStringLiteral("Road mesh built | roads=%1 vertices=%2 ms=%3")
                         .arg(mesh.roads.size())
                         .arg(mesh.vertices.size() / qsizetype(roadmesh::kVertexFloats * sizeof(float)))
                         .arg(took.nsecsElapsed() / 1e6, 0, 'f', 1));
        return mesh;
    }));
}

void RoadGeometry::onBuilt() {
    const roadmesh::Mesh built = m_watcher.result();
    // Where the car was shown, in the new mesh's metres.
    const QPointF shift = m_hasMesh ? (m_mesh.origin - built.origin) * built.groundScale : QPointF();
    m_shown += shift;
    m_mesh = built;
    m_hasMesh = true;
    m_follower.setMesh(&m_mesh, shift);
    m_view += shift;
    m_lastShown += shift;
    // The pose in the new mesh's metres with it, or the roads jump for a frame.
    expose();
    clear();
    setVertexData(m_mesh.vertices);
    setIndexData(m_mesh.indices);
    setStride(roadmesh::kVertexFloats * sizeof(float));
    setPrimitiveType(PrimitiveType::Triangles);
    addAttribute(Attribute::PositionSemantic, 0, Attribute::F32Type);
    addAttribute(Attribute::TexCoord0Semantic, 3 * sizeof(float), Attribute::F32Type);
    addAttribute(Attribute::TexCoord1Semantic, 5 * sizeof(float), Attribute::F32Type);
    addAttribute(Attribute::IndexSemantic, 0, Attribute::U32Type);
    setBounds(m_mesh.boundsMin, m_mesh.boundsMax);
    update();
    // On the new mesh at once — and built again if the car has gone far meanwhile.
    onMoved();
}

void RoadGeometry::place() {
    if (!m_hasMesh || !m_track)
        return;
    // The maps' car now: the track's one clock, so every view of it agrees within a frame.
    const double nowMs = m_track->now();
    const CarTrack::State car = m_track->advance(nowMs);
    if (!car.valid)
        return;
    const double now = nowMs / 1000.0;
    const double dt = m_placedAt < 0 ? 0.0 : std::clamp(now - m_placedAt, 0.0, 0.5);
    m_placedAt = now;
    const QPointF mapAt = local(car.latitude, car.longitude);

    QPointF at;
    double facing = 0;
    bool mapped = true;
    bool tunnel = m_inTunnel;
    const RoadFollower::Pose pose = m_reversing ? RoadFollower::Pose{}
                                                : m_follower.advance(now, mapAt, car.heading, m_track->reportedSpeed(nowMs));
    if (pose.onRoad) {
        at = pose.at;
        facing = pose.heading;
        tunnel = pose.tunnel;
    } else {
        // Off the roads — a yard, a car park — or reversing: where the maps show the car. Put on
        // the nearest road each frame instead, it jolted between the roads round a car park.
        at = mapAt;
        facing = car.heading;
        mapped = roadmesh::snap(m_mesh, mapAt, facing, -1).mapped;
    }
    const bool predicted = pose.onRoad;
    const bool fresh = m_fresh;
    if (m_fresh) {
        m_jump = m_jumpVelocity = QPointF();
        m_turnLeft = m_turnVelocity = 0;
        m_facing = facing;
    } else if (predicted != m_predicted || pose.jumped) {
        m_jump = m_shown - at;
        m_turnLeft = std::remainder(m_facing - facing, 360.0);
    }
    m_fresh = false;
    m_predicted = predicted;
    settle(m_jump, m_jumpVelocity, kGlideRate, dt);
    if (std::hypot(m_jump.x(), m_jump.y()) < 0.005 && std::hypot(m_jumpVelocity.x(), m_jumpVelocity.y()) < 0.01)
        m_jump = m_jumpVelocity = QPointF();
    // Either heading turns smoothly by itself; only a change between them glides.
    settle(m_turnLeft, m_turnVelocity, kTurnRate, dt);
    if (std::abs(m_turnLeft) < 0.05 && std::abs(m_turnVelocity) < 0.1)
        m_turnLeft = m_turnVelocity = 0;
    m_facing = facing + m_turnLeft;
    m_shown = at + m_jump;
    if (fresh) {
        m_view = m_lastShown = m_shown;
        m_viewVelocity = QPointF();
        m_viewFacing = m_facing;
        m_viewTurning = 0;
    }
    const QPointF gone = m_shown - m_lastShown;
    // Farther in a frame is a jump, not driven: the camera jumps after it too (chase()).
    if (std::hypot(gone.x(), gone.y()) <= kChaseLostM) {
        const double way = qDegreesToRadians(m_facing);
        m_travelled += gone.x() * std::sin(way) + gone.y() * std::cos(way);
    }
    chase(dt);
    expose();
    if (mapped != m_mapped) {
        m_mapped = mapped;
        emit mappedChanged();
    }
    if (tunnel != m_inTunnel) {
        m_inTunnel = tunnel;
        emit inTunnelChanged();
    }
}

void RoadGeometry::chase(double seconds) {
    const QPointF carVelocity = seconds > 0 ? (m_shown - m_lastShown) / seconds : QPointF();
    m_lastShown = m_shown;
    if (std::hypot(m_shown.x() - m_view.x(), m_shown.y() - m_view.y()) > kChaseLostM) {
        m_view = m_shown;
        m_viewVelocity = carVelocity;
        m_viewFacing = m_facing;
        m_viewTurning = 0;
        return;
    }
    constexpr double kStepS = 1.0 / 120.0;
    for (double left = seconds; left > 1e-9;) {
        const double h = std::min(left, kStepS);
        left -= h;
        m_viewVelocity += ((m_shown - m_view) * (kChaseRate * kChaseRate)
                           + (carVelocity * kChaseFeed - m_viewVelocity) * (2 * kChaseRate)) * h;
        m_view += m_viewVelocity * h;
        const double behind = std::remainder(m_facing - m_viewFacing, 360.0);
        m_viewTurning += (behind * kChaseTurnRate * kChaseTurnRate - m_viewTurning * 2 * kChaseTurnRate) * h;
        m_viewFacing += m_viewTurning * h;
    }
    const QPointF ahead = m_shown - m_view;
    const double apart = std::hypot(ahead.x(), ahead.y());
    if (apart > kChaseReachM)
        m_view = m_shown - ahead * (kChaseReachM / apart);
    const double behind = std::remainder(m_facing - m_viewFacing, 360.0);
    if (std::abs(behind) > kChaseTurnDeg)
        m_viewFacing = m_facing - std::copysign(kChaseTurnDeg, behind);
    m_viewFacing = std::fmod(m_viewFacing + 360.0, 360.0);
}

bool RoadGeometry::chasing() const {
    return std::hypot(m_shown.x() - m_view.x(), m_shown.y() - m_view.y()) > 0.01
           || std::hypot(m_viewVelocity.x(), m_viewVelocity.y()) > 0.01
           || std::abs(std::remainder(m_facing - m_viewFacing, 360.0)) > 0.05 || std::abs(m_viewTurning) > 0.05;
}

void RoadGeometry::expose() {
    m_viewAt = QVector2D(float(-m_view.x()), float(m_view.y()));
    const double heading = qDegreesToRadians(m_viewFacing);
    m_viewHeading = float(heading);
    // As the shaders turn a point into the camera's frame (maproad.vert).
    const double west = m_view.x() - m_shown.x();
    const double north = m_shown.y() - m_view.y();
    const double s = std::sin(heading);
    const double c = std::cos(heading);
    emit poseChanged();
    const QVector2D offset(float(west * c + north * s), float(-west * s + north * c));
    const float turned = float(std::remainder(m_facing - m_viewFacing, 360.0));
    if ((offset - m_carOffset).length() >= kCarStepM || std::abs(turned - m_carTurn) >= kCarStepDeg) {
        m_carOffset = offset;
        m_carTurn = turned;
        emit carPoseChanged();
    }
}
