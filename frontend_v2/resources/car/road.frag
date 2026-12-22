// The plain road under the driving car where the map has none yet (items/car/CarView.qml): a
// two-lane paved road, the car in the right-hand lane as in Finland, drawn as Tesla's driving
// view draws it — lines only, no texture; maproad.frag draws the map's roads alike.
// `travelled` metres run the markings back past the car, and the road fades in with `fade`. It
// fades out 8–21 m ahead, before the battery bar along the card's top, and 2.5–7 m behind the
// car, before the stats in its bottom corners: distances fitted to CarView's driving camera at
// its `fadeZoom`, times `reachScale` for the zoom it has. While the camera swings in behind the
// car, its sides face the camera: there it fades out 20–30 m away, likewise scaled.
// Unshaded output is not tonemapped, so the colours are the ones shown. Premultiplied: the
// view's texture is.
VARYING vec2 ground;

// A line of half-width `halfWidth` metres at `at`, its edges smoothed over a pixel.
float stripe(float x, float at, float halfWidth, float pixel)
{
    return 1.0 - smoothstep(halfWidth - pixel, halfWidth + pixel, abs(x - at));
}

void MAIN()
{
    // Lanes 3.5 m wide; edge lines on the lane edges and a dashed centre line, 3 m of line to
    // 9 m of gap, as Finnish two-lane roads are marked.
    const float rightEdge = -1.85;
    const float centre = 1.75;
    const float leftEdge = 5.35;
    const float lineHalf = 0.07;
    const float dashPeriod = 12.0;
    const float dashLength = 3.0;

    float across = fwidth(ground.x);
    float along = fwidth(ground.y);

    float lines = stripe(ground.x, rightEdge, lineHalf, across)
                + stripe(ground.x, leftEdge, lineHalf, across);
    float dashAt = abs(fract((ground.y + travelled) / dashPeriod) - 0.5) * dashPeriod;
    lines += stripe(ground.x, centre, lineHalf, across)
           * (1.0 - smoothstep(dashLength / 2.0 - along, dashLength / 2.0 + along, dashAt));
    lines = min(lines, 1.0);

    vec2 at = ground / reachScale;
    float reach = (1.0 - smoothstep(8.0, 21.0, at.y)) * smoothstep(-7.0, -2.5, at.y)
                * (1.0 - smoothstep(20.0, 30.0, length(at)));

    float alpha = lines * 0.6 * reach * fade;
    FRAGCOLOR = vec4(vec3(0.92, 0.94, 0.96) * alpha, alpha);
}
