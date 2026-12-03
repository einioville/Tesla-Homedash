#include "roadgeometry.hh"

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
// A jump to another road glides out over this; the heading follows a road's bends over
// kTurnEaseS.
constexpr double kEaseS = 0.6;
constexpr double kTurnEaseS = 0.3;
// Further off the road's way than kTurnFromDeg the car is turning across it, and from
// kTurnToDeg it keeps its own heading wholly.
constexpr double kTurnFromDeg = 20.0;
constexpr double kTurnToDeg = 40.0;
}  // namespace

RoadGeometry::RoadGeometry(QQuick3DObject *parent) : QQuick3DGeometry(parent) {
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
    }
    emit motionChanged();
    onMoved();
}

void RoadGeometry::setActive(bool active) {
    if (active == m_active)
        return;
    m_active = active;
    m_fresh = true;
    emit activeChanged();
    onMoved();
}

void RoadGeometry::onMoved() {
    if (!m_motion || !m_network || !m_motion->valid())
        return;
    const double latitude = m_motion->latitude();
    const double longitude = m_motion->longitude();
    m_network->want(latitude, longitude);
    if (!m_active)
        return;
    const QPointF merc = webmercator::merc(latitude, longitude);
    maybeBuild(merc, latitude);
    if (m_hasMesh)
        place(merc, m_motion->heading());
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
    if (m_hasMesh)
        m_shown += (m_mesh.origin - built.origin) * built.groundScale;
    m_mesh = built;
    m_hasMesh = true;
    m_road = -1;   // the roads are numbered afresh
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

void RoadGeometry::place(QPointF merc, double heading) {
    const QPointF fix = (merc - m_mesh.origin) * m_mesh.groundScale;
    const roadmesh::Snap snap = roadmesh::snap(m_mesh, fix, heading, m_road);

    // In its lane, along the road; across a road it is turning onto, its own heading.
    QPointF at = fix;
    double facing = heading;
    if (snap.onRoad) {
        at = snap.at;
        const double off = std::remainder(snap.heading - heading, 360.0);
        facing = heading + off * std::clamp((kTurnToDeg - std::abs(off)) / (kTurnToDeg - kTurnFromDeg), 0.0, 1.0);
    }

    const double dt = m_clock.isValid() ? std::min(m_clock.restart() / 1000.0, 0.5) : 0.0;
    if (!m_clock.isValid())
        m_clock.start();
    if (m_fresh) {
        m_jump = QPointF();
        m_facing = facing;
    } else if (snap.road != m_road) {
        // Onto another road or off one: the car goes on from where it was shown and glides
        // into its new place.
        m_jump = m_shown - at;
    }
    m_fresh = false;
    m_jump *= std::exp(-dt / kEaseS);
    // A road's heading steps at each bend of its line.
    m_facing += std::remainder(facing - m_facing, 360.0) * (1.0 - std::exp(-dt / kTurnEaseS));
    m_road = snap.road;
    m_shown = at + m_jump;

    m_carAt = QVector2D(float(-m_shown.x()), float(m_shown.y()));
    m_heading = float(qDegreesToRadians(m_facing));
    emit poseChanged();
    if (snap.mapped != m_mapped) {
        m_mapped = snap.mapped;
        emit mappedChanged();
    }
    if (snap.onRoad && snap.tunnel != m_inTunnel) {
        m_inTunnel = snap.tunnel;
        emit inTunnelChanged();
    }
}
