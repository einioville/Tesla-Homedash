#ifndef FRONTEND_V2_ROADGEOMETRY_HH
#define FRONTEND_V2_ROADGEOMETRY_HH

#include "roadfollower.hh"
#include "roadmesh.hh"

#include <QElapsedTimer>
#include <QFutureWatcher>
#include <QPointer>
#include <QTimer>
#include <QVector2D>
#include <QtQuick3D/qquick3dgeometry.h>

class CarMotion;
class CarTrack;
class FrameTicker;
class RoadNetwork;

/**
 * RoadGeometry — the roads under the dashboard's 3D car while it drives (QML `RoadGeometry`, a
 * Model's geometry in `../../items/car/CarView.qml`; the feature is `../../items/car/CLAUDE.md`,
 * *Driving*). It follows a CarMotion, so the roads pass under the car as the map's car passes
 * over them: the same CarTrack, on the same frames.
 *
 *  - **The mesh is built on a worker, never per frame** (roadmesh::build): kRadiusM round where
 *    the car was, again once it is kRebuildM from there or tiles have come in since. Between
 *    builds only the pose changes — two of the material's uniforms.
 *  - **On a road the car drives along its lane** (RoadFollower): as far as the maps' car has
 *    gone, on the road's path rather than the straight lines between fixes, every frame on a
 *    FrameTicker. Put on the nearest road each frame instead, it jolted metres sideways and
 *    stepped its speed at every fix.
 *  - **Off the roads, and reversing, it is where the maps show it**: the maps' car itself. A
 *    change between the two glides, on a spring (kGlideRate), as does any jump the RoadFollower
 *    makes.
 *  - **The camera trails the car, as in a driving game**: its heading follows the car's on a
 *    spring with nothing fed forward, so through a bend the car turns ahead of the camera and the
 *    camera swings round after it; its place follows on a spring fed most of the car's speed, so
 *    the car pulls a little ahead as it speeds up and settles back. The roads are drawn in the
 *    camera's frame (`viewX`, `viewZ`, `viewHeading`), the car where it is in it (`carX`, `carZ`,
 *    `carTurn`): numbers, not vectors, as each step is read from QML (../../CLAUDE.md, *QML ↔ C++
 *    traps*).
 *  - **The car's place in that frame moves in steps too small to see** (kCarStepM, kCarStepDeg),
 *    with a signal of its own: each step draws the whole 3D car again, and at a steady speed
 *    along a straight there is none.
 */
class RoadGeometry : public QQuick3DGeometry {
    Q_OBJECT
    // The Roads singleton.
    Q_PROPERTY(QObject *network READ network WRITE setNetwork NOTIFY networkChanged)
    // The CarMotion the car is placed by.
    Q_PROPERTY(QObject *motion READ motion WRITE setMotion NOTIFY motionChanged)
    // Builds and places only while active; the roads are fetched whenever the car moves.
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    // In R: shown where the maps show the car, not driven along a road.
    Q_PROPERTY(bool reversing READ reversing WRITE setReversing NOTIFY reversingChanged)
    // Where the camera's frame is — the point the roads are turned about, in the
    // mesh's metres west (x) and north (z) of its origin — and its heading, radians clockwise from north.
    Q_PROPERTY(float viewX READ viewX NOTIFY poseChanged)
    Q_PROPERTY(float viewZ READ viewZ NOTIFY poseChanged)
    Q_PROPERTY(float viewHeading READ viewHeading NOTIFY poseChanged)
    // Where the car is in that frame, in steps: metres across (x, + left) and along (z, + ahead), and
    // its turn from it, degrees clockwise.
    Q_PROPERTY(float carX READ carX NOTIFY carPoseChanged)
    Q_PROPERTY(float carZ READ carZ NOTIFY carPoseChanged)
    Q_PROPERTY(float carTurn READ carTurn NOTIFY carPoseChanged)
    // Metres the car shown has gone the way it faces, backwards counted off, since it was first
    // placed: what its wheels have rolled, so they turn as the road passes under them.
    Q_PROPERTY(double travelled READ travelled NOTIFY poseChanged)
    // The mesh holds the roads where the car is.
    Q_PROPERTY(bool mapped READ mapped NOTIFY mappedChanged)
    Q_PROPERTY(bool inTunnel READ inTunnel NOTIFY inTunnelChanged)

public:
    explicit RoadGeometry(QQuick3DObject *parent = nullptr);

    QObject *network() const;
    void setNetwork(QObject *network);
    QObject *motion() const;
    void setMotion(QObject *motion);
    bool active() const { return m_active; }
    void setActive(bool active);
    bool reversing() const { return m_reversing; }
    void setReversing(bool reversing);
    float viewX() const { return m_viewAt.x(); }
    float viewZ() const { return m_viewAt.y(); }
    float viewHeading() const { return m_viewHeading; }
    float carX() const { return m_carOffset.x(); }
    float carZ() const { return m_carOffset.y(); }
    float carTurn() const { return m_carTurn; }
    double travelled() const { return m_travelled; }
    bool mapped() const { return m_mapped; }
    bool inTunnel() const { return m_inTunnel; }

signals:
    void networkChanged();
    void motionChanged();
    void activeChanged();
    void reversingChanged();
    void poseChanged();
    void carPoseChanged();
    void mappedChanged();
    void inTunnelChanged();

private:
    CarTrack *track() const;
    void connectTrack();
    void onMoved();
    void onFix(double latitude, double longitude);
    void maybeBuild(QPointF merc, double latitude);
    void onBuilt();
    // Ground metres east and north of the mesh's origin.
    QPointF local(double latitude, double longitude) const;
    void place();
    // The camera trailing the car (kChase*), and the poses QML reads.
    void chase(double seconds);
    void expose();
    bool chasing() const;
    // Runs the ticker while the car, a glide or the camera moves on a live dashboard.
    void syncTicker();

    QPointer<RoadNetwork> m_network;
    QPointer<CarMotion> m_motion;
    QPointer<CarTrack> m_track;
    bool m_active = false;
    bool m_reversing = false;
    RoadFollower m_follower;
    FrameTicker *m_ticker;

    QFutureWatcher<roadmesh::Mesh> m_watcher;
    roadmesh::Mesh m_mesh;
    bool m_hasMesh = false;
    int m_builtRevision = -1;
    QElapsedTimer m_sinceRevision;
    QTimer m_settle;

    // Where the car was shown (ground metres east and north of the mesh's origin) and facing
    // (degrees); and what is left of a jump's glide and turn, with their springs' speeds.
    QPointF m_shown;
    double m_facing = 0;
    QPointF m_jump;
    QPointF m_jumpVelocity;
    double m_turnLeft = 0;
    double m_turnVelocity = 0;
    // Shown by the RoadFollower last time.
    bool m_predicted = false;
    // Placed without easing next: the drive view has just come.
    bool m_fresh = true;
    double m_placedAt = -1;

    // The camera's frame: where it is and its speed (ground metres east and north of the mesh's
    // origin, a second), its heading and turning speed (degrees, a second); the car's place last
    // frame, for its speed.
    QPointF m_view;
    QPointF m_viewVelocity;
    double m_viewFacing = 0;
    double m_viewTurning = 0;
    QPointF m_lastShown;

    QVector2D m_viewAt;
    float m_viewHeading = 0;
    QVector2D m_carOffset;
    float m_carTurn = 0;
    double m_travelled = 0;
    bool m_mapped = false;
    bool m_inTunnel = false;
};

#endif  // FRONTEND_V2_ROADGEOMETRY_HH
