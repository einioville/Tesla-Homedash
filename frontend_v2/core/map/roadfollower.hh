#ifndef FRONTEND_V2_ROADFOLLOWER_HH
#define FRONTEND_V2_ROADFOLLOWER_HH

#include "roadmesh.hh"

#include <QList>
#include <QPointF>

#include <limits>

/**
 * RoadFollower — the dashboard's 3D car driven along the map's roads (`../../items/car/CLAUDE.md`,
 * *Driving*). Only the car's path is predicted, never its speed: it runs at the speed the car
 * reported, at the moment the maps' car (CarTrack) shows — kLagS behind, between fixes already
 * in hand — so nothing shown runs ahead of the data and has to be pulled back. What it adds is
 * the road under it: the car runs along its lane, through bends and onto the next road at a
 * junction, instead of along the straight lines between fixes. Plain C++, so a bench can replay a
 * drive through it. Load-bearing:
 *
 *  - **Where the maps' car is, read off the road**: each fix is put on the road as it comes (its
 *    odometer along the way the car will go), and the maps' car, which runs along the straight
 *    lines between fixes, is read as that fraction of the way between the road places of the two
 *    it is between. Taking the nearest point of the road instead jumped metres at a junction,
 *    where the line between two fixes cuts the corner.
 *  - **The pace is the reported speed, held within a band of the maps' car**: only beyond kBandM
 *    or kBandS of road is it corrected, over kCorrectionS. The maps' car slows for a fix that
 *    comes late and makes the road up after; following it exactly, the car shown copied each
 *    of those hesitations (replayed over two logged drives: a frame in 17 braking or speeding up
 *    harder than 4 m/s²). The speedometer's few per cent over the road is learnt as a lasting
 *    offset, so the car keeps to the middle of the band, not its edge.
 *  - **Stopped at the end of a road while the car reports speed, it is found again** where the
 *    maps' car is; and with no way on that the one-way rules allow, it goes on against them.
 *  - **At a junction the way is toward the newest fix**, which lies ahead: the maps' car is
 *    kLagS behind it. Each way is followed kChoiceM past the fix's distance, and the one passing
 *    nearest it is taken; without a fix ahead, the straightest. Should two fixes in a row still
 *    lie kOffPathM off the predicted way, the car is put on the maps' car's road and glides
 *    over to it. kOffRoadS off every road, and the caller shows the maps' car itself; back on
 *    one for kOnRoadS, and it is put on it.
 *  - **The car shown is its lane averaged over kSmoothM either side of its place**, so a
 *    junction's corner, the hop between two roads' ends and a change of lane are a curve, never a
 *    turn on the spot, while a bend is followed within centimetres. A pure-pursuit steer after
 *    the place cut each bend by a metre and more in town.
 */
class RoadFollower {
public:
    struct Pose {
        bool onRoad = false;
        // Ground metres east and north of the mesh's origin.
        QPointF at;
        // Degrees clockwise from north.
        double heading = 0;
        bool tunnel = false;
        // Put somewhere new rather than driven there: the caller glides from where it showed it.
        bool jumped = false;
    };

    // The mesh the car drives on, or a new build of it: `shift` takes a point of the last one into
    // the new one's metres. The caller keeps the mesh alive.
    void setMesh(const roadmesh::Mesh *mesh, QPointF shift);
    // Off the roads, until advance() finds the car on one.
    void reset();
    // A fix, in the mesh's metres: the way ahead at a junction.
    void addFix(QPointF at);
    // Moves the car on to `nowS` (seconds) at `speed` (metres a second, CarTrack::reportedSpeed),
    // held near where the maps show it now: `mapAt` (the mesh's metres) facing `mapHeading`
    // (degrees).
    Pose advance(double nowS, QPointF mapAt, double mapHeading, double speed);
    // Whether advance() would still move the car.
    bool settling() const;

private:
    // Where on a road: `along` metres from its first point, on the segment from point `segment`;
    // `forward` when running in the order of its points.
    struct Place {
        int road = -1;
        int segment = 0;
        double along = 0;
        bool forward = true;
    };
    struct TrailPoint {
        QPointF at;
        double odometer;
    };
    // A fix and its place on the way: the odometer reading there, or NaN off it.
    struct Mark {
        QPointF at;
        double odometer;
    };
    struct PathHit {
        bool found = false;
        double off = 0;
        double odometer = 0;
    };

    QPointF centreAt(const Place &place) const;
    // The way the car runs, a unit vector east and north.
    QPointF travelAt(const Place &place) const;
    // The middle of the place's road's rightmost lane.
    QPointF laneAt(const Place &place) const;
    QPointF tangentAt(int road, int point) const;
    Place placeOf(const roadmesh::Snap &snap) const;
    // Moves `place` on by `metres` along its road and through junctions; answers how far it went,
    // short of `metres` at a dead end. Unguided, it takes the straightest way at every junction.
    double move(Place &place, double metres, bool guided) const;
    bool turnAt(Place &place, int point, bool guided) const;
    // How near the newest fix the way from `place` passes within `reach` metres.
    double passesFix(Place place, double reach) const;
    PathHit onPath(QPointF at) const;
    void markFixes();
    // Where the maps' car is on the way, on the odometer, or NaN.
    double targetOf(QPointF mapAt) const;
    void putOn(const roadmesh::Snap &snap);
    // The car shown: the lane averaged round its place.
    void shown(QPointF *at, double *heading) const;
    void pushTrail();

    const roadmesh::Mesh *m_mesh = nullptr;
    bool m_onRoad = false;
    Place m_place;
    // Its centreline point and way, kept to find it again on a new mesh.
    QPointF m_centre;
    QPointF m_travel;
    // Metres the place has gone, and its pace and the pace's lasting offset, metres a second.
    double m_odometer = 0;
    double m_pace = 0;
    double m_offset = 0;
    QList<TrailPoint> m_trail;
    // The newest fixes, the last of them the way at a junction.
    QList<Mark> m_marks;

    QPointF m_lastMapAt;
    bool m_hasMapAt = false;
    double m_offRoadS = 0;
    double m_onRoadS = 0;
    double m_last = -1;

    // Put somewhere new since the last advance(): its caller glides from where it showed the car.
    bool m_jumped = false;
};

#endif  // FRONTEND_V2_ROADFOLLOWER_HH
