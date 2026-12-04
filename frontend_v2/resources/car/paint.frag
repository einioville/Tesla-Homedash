// The car's paint (items/car/CarView.qml, which puts it on every clear-coated metal of the
// model): a metal flake layer that mirrors the studio through the paint's colour, under a clear
// coat that reflects it untinted. Lit by the light probe alone, as the rest of the car is.
//
// Why not PrincipledMaterial: its probe reflection is `light * (F * a + b)`, and the `b` term
// (about 0.09) stays white whatever the paint, so a saturated blue metal greys wherever it mirrors
// the studio's overhead light — measured against the Tesla app's render of the same paint, which
// has no white in it at all. Its clear coat also takes the paint away by
// `1 - pow(N·V, fresnelPower)` (Qt 6.12), about 94 % on a flank seen at 55°, where a real clear
// coat's Schlick Fresnel takes 5 %. Here the flake layer is tinted all the way and the coat
// follows Schlick with a 4 % reflectance (IOR 1.5).
//
// The probe's light is compressed as Qt's own probe sampling does it, 1 - exp(-light * exposure),
// so the paint sits with the glass and the tyres — but for the flakes toward a ceiling of
// lightHeadroom rather than 1: dim light comes out as Qt's, and the studio's lights go past the
// paint's own colour into the bright blue highlights of the Tesla app's render, where a ceiling
// of 1 stopped every highlight at the paint's colour. IBL_ORIENTATION exists only inside
// IBL_PROBE.

void MAIN()
{
    BASE_COLOR = vec4(paintColor.rgb, 1.0);
    METALNESS = 1.0;
    ROUGHNESS = paintRoughness;
}

void IBL_PROBE()
{
    vec3 n = normalize(NORMAL);
    vec3 v = normalize(VIEW_VECTOR);
    float nv = clamp(dot(n, v), 0.0, 1.0);
    vec3 r = IBL_ORIENTATION * reflect(-v, n);

    vec3 flakeLight = lightHeadroom * (vec3(1.0) - exp(-textureLod(IBL_TEXTURE, r, clamp(paintRoughness * 5.0, 0.0, IBL_MAXMIPMAP)).rgb
                                                      * IBL_EXPOSE / lightHeadroom));
    vec3 coatLight = vec3(1.0) - exp(-textureLod(IBL_TEXTURE, r, clamp(coatRoughness * 5.0, 0.0, IBL_MAXMIPMAP)).rgb * IBL_EXPOSE);

    // A flake paint darkens toward its edges (its flop): edgeFlop 0 is none, 1 falls to black at
    // a grazing view.
    float flop = mix(1.0, nv, edgeFlop);
    float coatFresnel = 0.04 + 0.96 * pow(1.0 - nv, 5.0);
    SPECULAR += AO_FACTOR * (flop * (1.0 - coat * coatFresnel) * paintColor.rgb * flakeLight
                             + coat * coatFresnel * coatLight);
}
