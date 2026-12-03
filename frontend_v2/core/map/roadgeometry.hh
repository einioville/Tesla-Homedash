#ifndef FRONTEND_V2_ROADGEOMETRY_HH
#define FRONTEND_V2_ROADGEOMETRY_HH

#include "roadmesh.hh"

#include <QElapsedTimer>
#include <QFutureWatcher>
#include <QPointer>
#include <QTimer>
#include <QVector2D>
#include <QtQuick3D/qquick3dgeometry.h>

class CarMotion;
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
 *  - **The car is put on its road** (roadmesh::snap): a fix is metres out, and the car would
 *    wander across the edge lines. It goes straight into its lane, facing along the road —
 *    easing the correction in let the fixes' wander through, a metre and more. Only a jump is
 *    eased: onto another road through a junction, the car glides over kEaseS from where it was
 *    shown. Turning across a road, it keeps its own heading.
 */
class RoadGeometry : public QQuick3DGeometry {
    Q_OBJECT
    // The Roads singleton.
    Q_PROPERTY(QObject *network READ network WRITE setNetwork NOTIFY networkChanged)
    // The CarMotion the car is placed by.
    Q_PROPERTY(QObject *motion READ motion WRITE setMotion NOTIFY motionChanged)
    // Builds and places only while active; the roads are fetched whenever the car moves.
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    // Where the car is, in the mesh's coordinates: metres west and north of its origin.
    Q_PROPERTY(QVector2D carAt READ carAt NOTIFY poseChanged)
    // Radians clockwise from north.
    Q_PROPERTY(float heading READ heading NOTIFY poseChanged)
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
    QVector2D carAt() const { return m_carAt; }
    float heading() const { return m_heading; }
    bool mapped() const { return m_mapped; }
    bool inTunnel() const { return m_inTunnel; }

signals:
    void networkChanged();
    void motionChanged();
    void activeChanged();
    void poseChanged();
    void mappedChanged();
    void inTunnelChanged();

private:
    void onMoved();
    void maybeBuild(QPointF merc, double latitude);
    void onBuilt();
    void place(QPointF merc, double heading);

    QPointer<RoadNetwork> m_network;
    QPointer<CarMotion> m_motion;
    bool m_active = false;

    QFutureWatcher<roadmesh::Mesh> m_watcher;
    roadmesh::Mesh m_mesh;
    bool m_hasMesh = false;
    int m_builtRevision = -1;
    QElapsedTimer m_sinceRevision;
    QTimer m_settle;

    // The road the car is on, in m_mesh; where it was shown (ground metres east and north of
    // the mesh's origin) and facing (degrees); and what is left of its glide from a jump.
    int m_road = -1;
    QPointF m_shown;
    double m_facing = 0;
    QPointF m_jump;
    // Placed without easing next: the drive view has just come.
    bool m_fresh = true;
    QElapsedTimer m_clock;

    QVector2D m_carAt;
    float m_heading = 0;
    bool m_mapped = false;
    bool m_inTunnel = false;
};

#endif  // FRONTEND_V2_ROADGEOMETRY_HH
