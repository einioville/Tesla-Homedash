// The weather round the car (items/car/WeatherEffects.qml). Each instance of a quad is one rain
// streak, snowflake, streak of air or ripple, placed and moved here from its index and `clock`
// alone, so a step of the weather changes one uniform and the CPU does nothing per particle. They
// fill a box of 2·extent round the car, in its frame (nose +Z, its right −X, metres), carried by
// the wind round the box's edges and faded out toward them, so none pops in or out in sight.
//
// kind: 0 rain, 1 snow, 2 air, 3 ripples on the wet floor. Only the share shown is drawn
// (WeatherEffects.qml), so every instance here is one to place.
//
// `carToWorld` takes the car's frame into the view's world, from WeatherEffects' own node: for an
// instanced model Qt hands MODEL_MATRIX only the model's local turn, its parents' transform —
// the car's turn on the turntable, its place and turn on the road — going to the instances.
//
// The weather is drawn by two views of its own, one under the car's and one over it (CarView.qml),
// so that a step redraws neither the car nor its reflection. `side` says which this is: 0 draws
// what the car may hide, 1 the rest. The car is taken as its box (`carBox`: half its width, the
// height it stands, half its length): what the line from the camera to it passes through the box
// goes under the car, where the car hides what it really covers and the view, clear round the
// car, shows the rest. What enters the box is gone, as if it struck the car. The wind, in m/s in the car's frame, swings between `windMean` and
// windMean + windGust over tens of seconds (`gust`), and what it carries moves by its integral.
VARYING vec2 coord;  // across the quad −1…1, along it 0…1 (a streak's tail to its head)
VARYING float fade;

vec4 hash4(float n)
{
    return fract(sin(vec4(n, n + 1.31, n + 2.77, n + 4.13) * 0.731) * 43758.5453);
}

// 0–1, how far the wind is from its mean toward its gusts at time t; and its integral.
float gust(float t)
{
    return 0.5 + 0.25 * sin(0.31 * t) + 0.25 * sin(0.83 * t + 1.7);
}

float gustIntegral(float t)
{
    return 0.5 * t - 0.25 * cos(0.31 * t) / 0.31 - 0.25 * cos(0.83 * t + 1.7) / 0.83;
}

vec2 windAt(float t)
{
    return windMean + windGust * gust(t);
}

// Metres the wind carries something between t0 and t.
vec2 drift(float t0, float t)
{
    return windMean * (t - t0) + windGust * (gustIntegral(t) - gustIntegral(t0));
}

vec2 wrap(vec2 p)
{
    return mod(p + extent, 2.0 * extent) - extent;
}

float edges(vec2 p)
{
    // Falling edges as 1 − smoothstep: GLSL ES leaves smoothstep with edge0 ≥ edge1 undefined.
    vec2 e = 1.0 - smoothstep(0.8 * extent, extent, abs(p));
    return e.x * e.y;
}

// Gone within a few metres of the camera, where it would fill the card.
float nearCamera(vec3 world)
{
    return smoothstep(1.5, 3.5, distance(world, CAMERA_POSITION));
}

// A streak `width` wide from `head` back along `dir` (world), facing the camera; `corner` is the
// quad's UV0, which exists only in MAIN.
vec3 streak(vec3 head, vec3 dir, float len, float width, vec2 corner)
{
    vec3 across = normalize(cross(dir, CAMERA_POSITION - head));
    return head - dir * len * (1.0 - corner.y) + across * (corner.x * 2.0 - 1.0) * width * 0.5;
}

// Whether the line from `from` to `to`, in the car's frame, passes through its box grown by
// `margin`: the slab test.
bool behindCar(vec3 from, vec3 to, float margin)
{
    vec3 lo = vec3(-carBox.x - margin, floorY, -carBox.z - margin);
    vec3 hi = vec3(carBox.x + margin, floorY + carBox.y + margin, carBox.z + margin);
    vec3 inv = 1.0 / (to - from + vec3(1e-6));
    vec3 t0 = (lo - from) * inv;
    vec3 t1 = (hi - from) * inv;
    vec3 near = min(t0, t1);
    vec3 far = max(t0, t1);
    float enter = max(max(near.x, near.y), near.z);
    float leave = min(min(far.x, far.y), far.z);
    return enter <= leave && leave > 0.0 && enter < 1.0;
}

// Whether this view draws something at `local`, in the car's frame, that reaches `radius`
// round it: the box grows by that much, and 0.1 m more so the car's edges are surely in it.
bool shown(vec3 local, float radius)
{
    if (abs(local.x) < carBox.x && abs(local.z) < carBox.z && local.y < floorY + carBox.y)
        return false;
    // The car's frame is turned and moved, never scaled: its inverse is the turn transposed,
    // where inverse() would be a 4×4 inversion for every vertex.
    vec3 camera = transpose(mat3(carToWorld)) * (CAMERA_POSITION - carToWorld[3].xyz);
    return behindCar(camera, local, radius + 0.1) == (side == 0);
}

void MAIN()
{
    float i = float(INSTANCE_INDEX);
    vec4 h = hash4(i * 7.17 + float(kind) * 1000.0);
    coord = vec2(UV0.x * 2.0 - 1.0, UV0.y);
    fade = 0.0;
    // Past the far plane, not drawn.
    POSITION = vec4(0.0, 0.0, 2.0, 1.0);

    if (kind <= 1) {
        // Rain and snow, from fallHeight above the floor to the floor at `speed`; each pass
        // falls somewhere new.
        float period = fallHeight / speed;
        float cycles = clock / period + h.x;
        float age = fract(cycles) * period;
        vec4 p = hash4(floor(cycles) * 3.1 + i * 0.73);
        vec2 at = (p.xy * 2.0 - 1.0) * extent + drift(clock - age, clock);
        if (kind == 1)
            at += 0.25 * (0.5 + 0.5 * p.z) * vec2(sin(clock * 1.3 + p.w * 6.28), cos(clock * 1.1 + p.z * 6.28));
        at = wrap(at);
        vec3 local = vec3(at.x, floorY + fallHeight - speed * age, at.y);
        if (!shown(local, 0.0))
            return;
        vec3 world = (carToWorld * vec4(local, 1.0)).xyz;
        float through = age / period;
        fade = edges(at) * nearCamera(world) * smoothstep(0.0, 0.1, through);
        vec2 w = windAt(clock);
        vec3 dir = normalize(mat3(carToWorld) * vec3(w.x, -speed, w.y));
        if (kind == 0) {
            world = streak(world, dir, size.y * (0.7 + 0.6 * p.z), size.x, UV0);
        } else {
            // A flake, round in still air; a wind past 2 m/s smears it along its way by what it
            // moves in 30 ms, as a camera would. It melts into the floor over the last of its fall.
            fade *= 1.0 - smoothstep(0.92, 1.0, through);
            float d = size.x * (0.6 + 0.8 * p.z);
            world = streak(world, dir, d + max(0.0, length(w) - 2.0) * 0.03, d, UV0);
        }
        POSITION = VIEWPROJECTION_MATRIX * vec4(world, 1.0);
    } else if (kind == 2) {
        // Air: streaks along the wind from the floor to 2.5 m up, carried across the box, each
        // pass at a new place across it, swaying a little.
        vec2 along = windMean / max(length(windMean), 0.001);
        vec2 across = vec2(-along.y, along.x);
        float s = h.x * 2.0 * extent + dot(drift(0.0, clock), along);
        float u = fract(s / (2.0 * extent));
        vec4 p = hash4(floor(s / (2.0 * extent)) * 5.7 + i * 1.9);
        float off = (p.x * 2.0 - 1.0) * extent;
        vec2 at = along * (u * 2.0 - 1.0) * extent
                  + across * (off + 0.4 * sin(clock * 0.8 + p.w * 6.28));
        vec3 local = vec3(at.x, floorY + 0.15 + 2.3 * p.y + 0.15 * sin(clock * 1.2 + p.z * 6.28), at.y);
        if (!shown(local, 0.0))
            return;
        vec3 world = (carToWorld * vec4(local, 1.0)).xyz;
        vec2 w = windAt(clock);
        vec3 dir = normalize(mat3(carToWorld) * vec3(w.x, 0.0, w.y));
        fade = sin(3.14159 * u) * (1.0 - smoothstep(0.7 * extent, extent, abs(off))) * nearCamera(world);
        POSITION = VIEWPROJECTION_MATRIX * vec4(streak(world, dir, size.y * (0.6 + 0.8 * p.z), size.x, UV0), 1.0);
    } else {
        // Ripples where drops land, within `extent` of the car: each grows and fades over
        // 0.45 s, then starts again somewhere new.
        float cycles = clock / 0.45 + h.x;
        float age = fract(cycles);
        vec4 p = hash4(floor(cycles) * 5.3 + i * 1.37);
        float r = sqrt(p.x) * extent;
        float th = p.y * 6.2831853;
        vec3 centre = vec3(cos(th) * r, floorY + 0.004, sin(th) * r);
        // Placed by its full size, so it keeps to one view as it grows.
        float grown = size.x * (0.7 + 0.6 * p.z) * 0.5;
        if (!shown(centre, grown))
            return;
        float s = grown * mix(0.15, 1.0, sqrt(age));
        vec3 local = centre + vec3((UV0.x * 2.0 - 1.0) * s, 0.0, (UV0.y * 2.0 - 1.0) * s);
        vec3 world = (carToWorld * vec4(local, 1.0)).xyz;
        fade = (1.0 - age) * nearCamera(world);
        POSITION = VIEWPROJECTION_MATRIX * vec4(world, 1.0);
    }
}
