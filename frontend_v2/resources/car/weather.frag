// The weather round the car (weather.vert, which places each quad). Unshaded and premultiplied,
// as the view's texture is: blended One / OneMinusSrcAlpha.
VARYING vec2 coord;
VARYING float fade;

void MAIN()
{
    float a;
    if (kind == 1) {
        // A soft round flake, drawn out along its way by the wind.
        // Falling edges as 1 − smoothstep, as weather.vert's.
        a = 1.0 - smoothstep(0.2, 1.0, length(vec2(coord.x, coord.y * 2.0 - 1.0)));
    } else if (kind == 3) {
        // A thin ring.
        float d = length(vec2(coord.x, coord.y * 2.0 - 1.0));
        a = smoothstep(0.62, 0.8, d) * (1.0 - smoothstep(0.88, 1.0, d));
    } else {
        // A streak: soft across, brightest at its head.
        a = (1.0 - coord.x * coord.x) * coord.y;
    }
    a *= tint.a * fade;
    FRAGCOLOR = vec4(tint.rgb * a, a);
}
