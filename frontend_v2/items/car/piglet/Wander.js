/* A trip consists of a glance, a turn, a short walk and a pause.
 * Positions are in metres, relative to the centre of the car, with +Z forward.
 * Only the next trip is planned. The camera can move independently of the visitor.
 */
var pi = Math.PI;
var size = 1.08;
var pace = 0.08816 * size;
// Rest measurements from the plush skeleton, before the display scale.
var hipOffset = .057188;
var legLength = .106646;
var ankleHeight = .03219 - .00110029;
var stance = hipOffset * size;

function clamp(x, low, high) {
    return Math.min(high, Math.max(low, x));
}
function smooth(x) {
    x = clamp(x, 0, 1);
    return x * x * (3 - 2 * x);
}
function mix(a, b, t) {
    return a + (b - a) * t;
}
function wrap(a) {
    return Math.atan2(Math.sin(a), Math.cos(a));
}
function near(a, b) {
    return a + wrap(b - a);
}
function place(x, z, yaw) {
    return {
        x: x,
        z: z,
        yaw: yaw
    };
}
function between(a, b, t) {
    return place(mix(a.x, b.x, t), mix(a.z, b.z, t), mix(a.yaw, b.yaw, t));
}

// Somewhere beside the driver's door, facing ahead.
function start() {
    return place(1.70 + Math.random() * .32, .06 + Math.random() * 1.08, .08);
}

function create() {
    return {
        here: start(),
        age: 0,
        queue: [],
        elapsed: 0,
        next: 0,
        side: 1,
        trips: 0,
        blink: 1.3,
        lastWave: -20,
        freeRear: true,
        current: null,
        recent: [],
        look: 0
    };
}

// Keep a margin for the outstretched paw. Leave the rear quarter free for
// the home charger, its cable or a raised lid. Keep clear of the card corners.
function allowed(x, z, freeRear) {
    const dx = Math.max(0, Math.abs(x) - 1.04);
    const dz = Math.max(0, Math.abs(z) - 2.36);
    return dx * dx + dz * dz > .342 * .342 && x * x + z * z < 3.17 * 3.17 && Math.abs(x) < 2.64 && (freeRear || z > -1.29);
}

// Sample a curved walk at short intervals. The tangent at each sample is
// the facing direction. No projection onto a track, even after turning back.
function candidate(s, start, length, bend, bow) {
    const count = Math.ceil(length / .045);
    const path = [place(s.here.x, s.here.z, start)];
    for (let i = 1; i <= count; ++i) {
        const f = i / count;
        const heading = start + f * bend + bow * Math.sin(pi * f);
        const p = path[i - 1];
        const a = (heading + p.yaw) / 2;
        const x = p.x + length / count * Math.sin(a);
        const z = p.z + length / count * Math.cos(a);
        if (!allowed(x, z, s.freeRear))
            return null;
        path.push(place(x, z, heading));
    }
    return path;
}

function choose(s, eye) {
    // Sometimes continue ahead, sometimes investigate something to one side.
    const seek = s.trips > 0 && Math.random() < .32;
    let best = null, score = -Infinity;
    const here = s.here;
    for (let i = 0; i < 72; ++i) {
        const length = i < 48 ? .84 + Math.random() * 2.57 : .49 + Math.random() * .94;
        const start = here.yaw + (Math.random() - .5) * (i < 26 ? 1.66 : 2 * pi);
        const bend = (Math.random() - .5) * Math.min(3.65, 2.5 * length);
        const bow = (Math.random() - .5) * Math.min(.94, length * .68);
        const path = candidate(s, start, length, bend, bow);
        if (!path)
            continue;
        const end = path[path.length - 1];
        const depth = end.x * Math.sin(eye) + end.z * Math.cos(eye);
        const turn = Math.abs(start - here.yaw);
        // Prefer somewhere new to pacing back and forth along one door.
        let novelty = Math.min(1, Math.hypot(end.x - here.x, end.z - here.z));
        for (const p of s.recent)
            novelty = Math.min(novelty, Math.hypot(end.x - p.x, end.z - p.z) / 1.8);
        const rank = Math.random() + .43 * length + .24 * Math.min(1, depth) + .89 * novelty + (seek ? .22 : -.34) * turn - .115 * Math.abs(bend);
        if (rank > score) {
            best = {
                path: path,
                length: length
            };
            score = rank;
        }
    }
    // A short step into open space gets her out of a tight pocket.
    if (!best) {
        for (let i = 0; i < 24; ++i) {
            const path = candidate(s, here.yaw + i * pi / 12, .36, 0, 0);
            if (path)
                return {
                    path: path,
                    length: .36
                };
        }
    }
    return best;
}

function foot(p, side) {
    return place(p.x + side * stance * Math.cos(p.yaw), p.z - side * stance * Math.sin(p.yaw), p.yaw);
}

function still(s, seconds, kind, focus) {
    s.queue.push({
        kind: kind,
        a: s.here,
        b: s.here,
        duration: seconds,
        gaze: focus || 0
    });
}

// `to`, for a turn, is the heading she looks for while her body follows.
function steps(s, points, kind, rate, to) {
    let l = foot(s.here, 1), r = foot(s.here, -1);
    const count = points.length - 1;
    const swing = kind === "walk" && count > 12 && s.trips > 0 && s.age - s.lastWave > 22 && Math.random() < .22;
    const action = swing ? "WalkWave" : "WalkLook";
    const span = swing ? 6 : 10;
    let first = count > span + 2 ? 1 + Math.floor(Math.random() * (count - span - 2)) : -100;
    if (s.side * (first % 2 === 0 ? 1 : -1) > 0)
        first--;
    if (swing)
        s.lastWave = s.age;
    for (let i = 0; i < count; ++i) {
        const end = points[i + 1];
        // The leg touching down will be stationary through the NEXT step.
        const target = i + 2 <= count ? between(end, points[i + 2], .5) : end;
        const left = s.side === 1 ? foot(target, 1) : l;
        const right = s.side === -1 ? foot(target, -1) : r;
        const edge = Math.min(i, count - 1 - i);
        const slow = (edge === 0 ? 1.21 : edge === 1 ? 1.07 : 1);
        const turn = Math.abs(end.yaw - points[i].yaw);
        s.queue.push({
            kind: kind,
            a: points[i],
            b: end,
            l: l,
            r: r,
            left: left,
            right: right,
            side: s.side,
            start: i === 0,
            stop: i === count - 1,
            special: i >= first && i < first + span ? action : "",
            index: i - first,
            duration: rate * slow * (1 + turn * .4),
            to: to,
            gaze: 0
        });
        l = left;
        r = right;
        s.side = -s.side;
    }
    s.here = points[count];
}

function turnTo(s, yaw, focus) {
    const delta = wrap(yaw - s.here.yaw);
    if (Math.abs(delta) < .11)
        return;
    const n = Math.max(3, Math.ceil(Math.abs(delta) / .395) + 1);
    const path = [];
    for (let i = 0; i <= n; ++i) {
        const t = i === 0 ? 0 : i === n ? 1 : (i - .5) / (n - 1);
        path.push(place(s.here.x, s.here.z, s.here.yaw + delta * t));
    }
    steps(s, path, "turn", .242, focus === undefined ? yaw : focus);
}

function trip(s, eye) {
    const c = choose(s, eye);
    if (!c) {
        still(s, 1, "idle", 0);
        return;
    }
    s.recent.push(s.here);
    if (s.recent.length > 3)
        s.recent.shift();
    const start = c.path[0].yaw;
    const delta = wrap(start - s.here.yaw);
    if (Math.abs(delta) > .28) {
        still(s, .32 + Math.random() * .25, "notice", clamp(delta, -.57, .57));
        turnTo(s, start);
    }
    const points = [s.here];
    const n = 1 + Math.ceil(c.length / pace);
    for (let i = 1; i <= n; ++i) {
        const f = Math.min(1, (i - .5) / (n - 1)) * (c.path.length - 1);
        const j = Math.min(c.path.length - 2, Math.floor(f));
        const p = between(c.path[j], c.path[j + 1], f - j);
        p.yaw = near(points[i - 1].yaw, p.yaw);
        points.push(p);
    }
    steps(s, points, "walk", .34 + Math.random() * .091);
    const p = s.here;
    const facing = Math.atan2(8 * Math.sin(eye) - p.x, 8 * Math.cos(eye) - p.z);
    const visible = p.x * Math.sin(eye) + p.z * Math.cos(eye) > 0;
    const wave = visible && s.age - s.lastWave > 16 && (s.trips === 0 || Math.random() < .34);
    if (wave) {
        turnTo(s, facing);
        still(s, 3, "greet", 0);
        s.lastWave = s.age + 8;
    } else if (visible && Math.random() < .51) {
        // Look up at the nearest part of the car.
        const look = Math.atan2(clamp(p.x, -.89, .89) - p.x, clamp(p.z, -2.17, 2.17) - p.z);
        const diff = wrap(look - p.yaw);
        if (Math.abs(diff) > .65)
            turnTo(s, look - Math.sign(diff) * .38, look);
        still(s, 1.64 + Math.random() * 1.58, "inspect", wrap(look - s.here.yaw));
    } else {
        still(s, visible ? .93 + Math.random() * 2.9 : .42 + Math.random() * .76, "idle", 0);
    }
    s.trips++;
}

// Drops the walk under way, to go on from `here`.
function restart(s, here) {
    s.here = here;
    s.queue = [];
    s.next = 0;
    s.elapsed = 0;
}

function advance(s, dt, eye, freeRear) {
    // The rear closes for a charger, a cable or a lid: a walk that would go there ends. Caught
    // in it, she stands until she is taken elsewhere (WanderingPiglet's `astray`).
    if (s.freeRear && !freeRear && s.current
            && s.queue.slice(s.next).some(k => !allowed(k.b.x, k.b.z, false)))
        restart(s, s.current);
    s.freeRear = freeRear;
    s.elapsed += dt;
    s.age += dt;
    if (s.age > s.blink + .14)
        s.blink = s.age + 1.63 + Math.random() * 3.26;
    while (true) {
        if (s.next >= s.queue.length) {
            s.queue = [];
            s.next = 0;
            trip(s, eye);
        }
        const k = s.queue[s.next];
        if (s.elapsed < k.duration)
            break;
        s.elapsed -= k.duration;
        ++s.next;
    }
    const k = s.queue[s.next];
    const t = s.elapsed / k.duration;
    const moving = k.kind === "walk" || k.kind === "turn";
    const f = moving && k.start ? t * t : moving && k.stop ? 1 - (1 - t) * (1 - t) : t;
    const p = between(k.a, k.b, f);
    s.current = p;
    const lift = smooth((t - .03) / .94);
    const active = moving ? (k.start ? smooth(t) : k.stop ? smooth(1 - t) : 1) : 0;
    const lead = moving ? wrap((s.queue[s.next + 1] || k).b.yaw - p.yaw) : 0;
    // Turning, the head goes first and keeps to where she is turning, as the body catches up.
    const gaze = k.kind === "notice" ? 1 : smooth((1 - t) * 4);
    const target = k.kind === "turn" ? clamp(wrap(k.to - p.yaw), -.57, .57)
                                     : k.gaze * gaze + clamp(lead, -.52, .52) * active;
    // Never faster than a head turns, radians a second.
    const quickest = 2.4 * dt;
    s.look += clamp((target - s.look) * (1 - Math.exp(-dt * 9)), -quickest, quickest);
    return {
        x: p.x,
        z: p.z,
        yaw: p.yaw,
        active: active,
        k: k,
        t: t,
        age: s.age,
        blink: Math.abs(s.age - s.blink),
        look: s.look,
        left: moving ? between(k.l, k.left, lift) : foot(p, 1),
        right: moving ? between(k.r, k.right, lift) : foot(p, -1)
    };
}

// Quaternions in glTF order (x,y,z,w).
function product(a, b) {
    return [a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1], a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0], a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3], a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]];
}
function xrot(a) {
    return [Math.sin(a / 2), 0, 0, Math.cos(a / 2)];
}
function yrot(a) {
    return [0, Math.sin(a / 2), 0, Math.cos(a / 2)];
}
function zrot(a) {
    return [0, 0, Math.sin(a / 2), Math.cos(a / 2)];
}
function blend(a, b, t) {
    const sign = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3] < 0 ? -1 : 1;
    const x = mix(a[0], sign * b[0], t), y = mix(a[1], sign * b[1], t);
    const z = mix(a[2], sign * b[2], t), w = mix(a[3], sign * b[3], t);
    const length = Math.sqrt(x * x + y * y + z * z + w * w);
    return [x / length, y / length, z / length, w / length];
}
function sample(keys, frame) {
    const f = clamp(frame, 0, keys.length - 1);
    const k = Math.floor(f);
    return blend(keys[k], keys[Math.min(keys.length - 1, k + 1)], f - k);
}

// Solve the two equal leg segments to the planted ankle. Counter-rotate
// the foot to preserve its heading while the hips turn above it.
function leg(f, p, side, hx, hy) {
    const dx = p.x - f.x, dz = p.z - f.z;
    const x = (dx * Math.cos(f.yaw) - dz * Math.sin(f.yaw)) / size - side * hipOffset - hx;
    const z = (dx * Math.sin(f.yaw) + dz * Math.cos(f.yaw)) / size;
    const swing = f.k.side === side ? Math.pow(Math.sin(pi * f.t), 1.85) : 0;
    const y = hy - ankleHeight - swing * (f.k.kind === "walk" ? .025 : .013);
    const lean = Math.atan2(x, y);
    const pitch = pi - Math.atan2(z, Math.hypot(x, y));
    const bend = Math.acos(clamp(Math.sqrt(x * x + y * y + z * z) / legLength, 0, 1));
    const thigh = product(zrot(lean), xrot(pitch - bend));
    const shin = xrot(2 * bend);
    const toe = swing * .19 * Math.sin(2 * pi * f.t);
    const ankle = product(yrot(p.yaw - f.yaw), xrot(pi + Math.atan2(.325, .86) + toe));
    const bind = [-.44662 * side, .363408 * side, -.464843, .672596];
    const below = product(xrot(-pitch - bend), zrot(-lean));
    return [thigh, shin, product(below, product(ankle, bind))];
}

function animate(f, clips) {
    const k = f.k, t = f.t;
    const turn = k.kind === "turn";
    const gait = f.active * (turn ? .42 : 1);
    const phase = t + (k.side === 1 ? 1 : 0);
    const wave = k.kind === "greet";
    const clock = f.age;
    const upper = [];
    const breath = Math.sin(clock * 3.04);
    const peak = Math.sin(pi * t);
    const glance = k.kind === "inspect" ? smooth(t * 4) * smooth((1 - t) * 4) : 0;
    const look = f.look;
    const down = -.31 * glance - .046 * breath;
    const track = k.special ? clips[k.special] : clips.Walk;
    const at = k.special ? (k.index + t) * 12 : phase * 12;
    for (let i = 0; i < 10; ++i) {
        const idle = sample(clips.Idle[i], (clock * 30) % 120);
        if (wave) {
            upper.push(blend(idle, sample(clips.Wave[i], t * 90), smooth(t * 7) * smooth((1 - t) * 7)));
        } else {
            upper.push(gait > 0 ? blend(idle, sample(track[i], at), gait) : idle);
        }
    }
    upper[1] = product(yrot(look), product(xrot(down), upper[1]));
    const hipX = -.00765 * (k.side || 0) * peak;
    let hipY = .13085 + mix(.0012 * breath, .0013 - .008 * Math.pow(Math.cos(pi * t), 2), gait);
    // Settle a few millimetres lower for a wide step on the outside of a turn.
    if (k.side) {
        const plant = k.side === 1 ? f.right : f.left;
        const reach = foot(f, -k.side);
        const radius = Math.hypot(plant.x - reach.x, plant.z - reach.z) / size + Math.abs(hipX);
        hipY = Math.min(hipY, ankleHeight + Math.sqrt(Math.max(0, legLength * legLength - radius * radius)));
    }
    return {
        upper: upper,
        hipX: hipX,
        hipY: hipY,
        eye: .15 + .85 * smooth((f.blink - .024) / .078),
        left: leg(f, f.left, 1, hipX, hipY),
        right: leg(f, f.right, -1, hipX, hipY)
    };
}
