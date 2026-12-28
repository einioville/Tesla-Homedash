// The green pulse at `head` along the home charger's cable while the car charges (items/car/CarView.qml):
// a soft band pulseLength long, in the cable's own u (tether.vert); below 0 there is none. The rest of
// the cable is black, covering what is behind it; its own light comes from the car's view (tether.frag),
// added after both are tonemapped, so a stronger glow than the plain colour comes out white.
VARYING float along;

void MAIN()
{
    BASE_COLOR = vec4(0.0, 0.0, 0.0, 1.0);
    float d = abs(along - head) / (0.5 * pulseLength);
    EMISSIVE_COLOR = pulseColor.rgb * (1.0 - smoothstep(0.4, 1.0, d));
}

void POST_PROCESS()
{
    COLOR_SUM = vec4(EMISSIVE, 1.0);
}
