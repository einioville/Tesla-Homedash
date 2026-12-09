// The road under the driving car (items/car/CarView.qml): a #Rectangle laid flat in the car's
// frame, whose vertices run ±50 units, `planeSize` metres across and along, its middle
// `planeAcross` to the left and `planeAhead` ahead. `ground` is a point on it in metres of the
// car's frame: x across (+ to the car's left), y along (+ ahead of the nose). The car is 4.7
// units long after framing, so a unit is about a metre.
VARYING vec2 ground;

void MAIN()
{
    ground = vec2(VERTEX.x * planeSize.x, -VERTEX.y * planeSize.y) / 100.0 + vec2(planeAcross, planeAhead);
    POSITION = MODELVIEWPROJECTION_MATRIX * vec4(VERTEX, 1.0);
}
