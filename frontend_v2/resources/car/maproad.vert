// The roads from the map under the driving car (items/car/CarView.qml, core/map/roadgeometry.hh).
// The mesh is in metres west and north of where it was built; turned about the car by its
// heading it is in the car's frame, the Model's own: x across (+ to the car's left), z along
// (+ ahead). Only `carAt` and `heading` change as the car moves.
VARYING vec2 ground;
VARYING vec2 line;
VARYING vec2 style;

void MAIN()
{
    vec2 d = VERTEX.xz - carAt;
    float s = sin(heading);
    float c = cos(heading);
    ground = vec2(d.x * c + d.y * s, -d.x * s + d.y * c);
    // Metres across the line from its middle and along it; its half-width and flags.
    line = UV0;
    style = UV1;
    POSITION = MODELVIEWPROJECTION_MATRIX * vec4(ground.x, VERTEX.y, ground.y, 1.0);
}
