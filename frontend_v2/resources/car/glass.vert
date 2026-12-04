// The car's glass (glass.frag): hands the fragment its place in the model's own space, where
// CarView gives the car's length as carCentre and noseAxis.
VARYING vec3 modelPosition;

void MAIN()
{
    modelPosition = VERTEX;
}
