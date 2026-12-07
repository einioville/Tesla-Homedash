// The roads from the map under the driving car (items/car/CarView.qml): each line a ribbon
// (core/map/roadmesh.hh) whose middle `half` metres are drawn, smoothed over a pixel, lane lines
// dashed 3 m of line to 9 m of gap. Faded as road.frag fades the plain road, so the two cross
// over unseen. Tunnels show only from inside one. Premultiplied and not tonemapped, as road.frag.
VARYING vec2 ground;
VARYING vec2 line;
VARYING vec2 style;

void MAIN()
{
    const float dashPeriod = 12.0;
    const float dashLength = 3.0;

    float pixel = fwidth(line.x);
    float cover = 1.0 - smoothstep(style.x - pixel, style.x + pixel, abs(line.x));
    if (mod(style.y, 2.0) > 0.5) {
        float along = fwidth(line.y);
        float dashAt = abs(fract(line.y / dashPeriod) - 0.5) * dashPeriod;
        cover *= 1.0 - smoothstep(dashLength / 2.0 - along, dashLength / 2.0 + along, dashAt);
    }
    cover *= 1.0 - abs(step(1.5, style.y) - inTunnel);

    vec2 at = ground / reachScale;
    float reach = (1.0 - smoothstep(8.0, 21.0, at.y)) * smoothstep(-7.0, -2.5, at.y)
                * (1.0 - smoothstep(20.0, 30.0, length(at)));
    float alpha = cover * 0.6 * reach * fade;
    FRAGCOLOR = vec4(vec3(0.92, 0.94, 0.96) * alpha, alpha);
}
