// The home charger's cable as the model has it, with a green pulse at `head` along it while the car
// charges: a soft band pulseLength long, in the cable's own u (tether.vert); below 0 there is none.
VARYING float along;

void MAIN()
{
    BASE_COLOR = vec4(cableColor.rgb, 1.0);
    ROUGHNESS = cableRoughness;
    float d = abs(along - head) / (0.5 * pulseLength);
    EMISSIVE_COLOR = pulseColor.rgb * pulseStrength * (1.0 - smoothstep(0.4, 1.0, d));
}
