// The glow in the home charger's cable (items/car/CarView.qml, pulse.frag): hands the fragment how far
// along the cable it is, the moving lead's u, 0 at the zappi and 1 at the plug. Qt skins the vertex first.
VARYING float along;

void MAIN()
{
    along = UV0.x;
}
