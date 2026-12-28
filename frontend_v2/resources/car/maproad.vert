// The roads from the map under the driving car (items/car/CarView.qml, core/map/roadgeometry.hh).
// The mesh is in metres west and north of where it was built; turned about the camera's frame by
// its heading (RoadGeometry's `viewX`, `viewZ` and `viewHeading`, which trail the car) it is in the
// Model's own frame: x across (+ left), z along (+ ahead). Only those three change as the car moves.
VARYING vec2 ground;
VARYING vec2 line;
VARYING vec2 style;

void MAIN()
{
    vec2 d = VERTEX.xz - vec2(viewX, viewZ);
    float s = sin(viewHeading);
    float c = cos(viewHeading);
    ground = vec2(d.x * c + d.y * s, -d.x * s + d.y * c);
    // Metres across the line from its middle and along it; its half-width and flags.
    line = UV0;
    style = UV1;
    POSITION = MODELVIEWPROJECTION_MATRIX * vec4(ground.x, VERTEX.y, ground.y, 1.0);
}
