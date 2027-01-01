/* Where Nasu goes and what she does: a queue of moves, of which only the next few are planned, a
 * walk, a rest or what a tap calls for (`after`, once the queue is empty). Positions are in metres from
 * the centre of the car, +Z forward. `here` is the end of the plan, `current` is where the last frame
 * put her. The eye, where the camera stands, can move between them.
 */
.pragma library

var pi = Math.PI;
var size = 1.08;
var pace = 0.08816 * size;
// Rest measurements from the plush skeleton, before the display scale.
var hipOffset = .057188;
var legLength = .106646;
var ankleHeight = .03219 - .00110029;
var stance = hipOffset * size;
var reactions = ["wave", "hide", "stow", "lounge"];
// Four steps, the two end ones half steps, fit between here and where she sits against a door.
var doorstep = 1.386;
var rearLimit = -1.29;
// The top of the car along its middle, from the edge of the bonnet to behind the roof's highest, as she
// climbs it: height over z. Across it falls off by `camber` times x squared.
var crown = [
    [-.6, 1.45], [-.3, 1.44], [-.1, 1.42], [.1, 1.39], [.3, 1.35], [.5, 1.28], [.7, 1.19], [.9, 1.09],
    [1.1, .98], [1.3, .93], [1.5, .89], [1.7, .85], [1.9, .79], [2.1, .72], [2.3, .62]
];
var camber = .11;
// Up over the front of the car, over the time it takes: z, height and how far she lies forward. She jumps
// for the edge, hangs from it by her paws, pulls herself up and goes over it on her belly.
var scramble = [
    [0, 2.64, 0, 0], [.14, 2.64, 0, .05], [.28, 2.47, .25, .2], [.46, 2.465, .22, .16], [.62, 2.41, .43, .3],
    [.72, 2.31, .66, .65], [.82, 2.2, .76, .85], [.92, 2.06, .775, .45], [1, 2, .755, 0]
];
// The same over the frunk's rim and down into its bin.
var tumble = [
    [0, 2.64, 0, 0], [.14, 2.64, 0, .05], [.28, 2.47, .25, .2], [.46, 2.465, .22, .16], [.62, 2.41, .43, .3],
    [.72, 2.31, .67, .65], [.82, 2.17, .71, .8], [.92, 2, .63, .35], [1, 1.9, .515, 0]
];
// What her paws hold on to.
var grip = { z: 2.3, y: .64 };
// Where she stands on the rim, how far to a side she keeps of the latch in its middle, and how far open,
// of 1, the lid is when she is down under it.
var rim = { z: 2.16, y: .64 };
var offLatch = .14;
var lidDown = .17;
// Before the car, clear of it, and where she sits on the roof's edge.
var foreground = 2.8;
var perch = .08;
// Half the car's height, where the camera looks.
var middle = .725;
// The side doors (front left, front right, rear left, rear right), as if on the left: the hinge and how
// far out the door swings about it. At the back doors, her way in and out: where she sits, the sill,
// where she lands beside it and a place clear of the door as it moves, each x, z and a height.
var front = { hinge: [.86, .91], reach: 1.15 };
var back = {
    hinge: [.88, -.23], reach: 1.02, seat: [.48, -.72, .54], sill: [.8, -.68, .37], ground: [1.28, -1.02, 0],
    clear: [1.76, -1.22, 0]
};
var doorways = [front, front, back, back];
// In the back of the car, as if on the left: where she stands on the seat at the window, x and height, and what
// her paws hold of the window's lower edge.
var cabin = { window: [.43, .57], edge: [.72, 1.07] };
// Up from there to hang from that edge by her paws with the window down, over the way: x, height and how far
// she tips. Halfway she is up on her toes, as much as her paw needs to clear the edge as she waves. Her body
// stays inside the door, which is solid from x .7 to .8, with only her head over it.
var hoist = [[0, .43, .57, 0], [.5, .47, .63, .1], [1, .5, .69, .33]];
// To the home charger's cable and back, as if on the car's left: from where the rear begins round the corner to
// before the cable.
var lane = [[1.76, -1.22], [1.68, -2.1], [1.3, -2.74], [.6, -2.87]];
// With the plug on her shoulder from there to before the car's port, round its corner, and back to where she tosses
// it up into its holder: off to a side, where the car does not hide her from its front quarter.
var haul = [[.95, -2.8], [1.52, -2.5]];
var haulBack = [[1.32, -2.6], [.62, -2.8]];
// To the cable as it hangs from the car: from the car's left, and on from the lane's end from its right.
var toPort = {left: [[1.62, -1.85]], right: [[.3, -2.74], [1.25, -2.72]]};
// Her shoulders over her feet; how high her paws take hold of the hanging cable, the left first, and how far
// before her it is then, against her belly, as her arms are short; how far under the end of the plug in the
// car and behind it she hangs.
var shoulders = .305;
var hands = [.355, .28], hug = .085;
var under = .1, behind = .04;
var radius = .42;
var corner = pi / 2 * radius;
var halfLap = 2 * (1.04 + corner + 2.36);
var roof = [
    [-2.36, .6], [-2.1, 1.07], [-1.7, 1.21], [-1.3, 1.34], [-.9, 1.41],
    [-.5, 1.44], [-.1, 1.41], [.3, 1.34], [.7, 1.17], [1.1, .96],
    [1.3, .92], [1.7, .84], [2.1, .71], [2.36, .45]
];

// The car's sides, measured off the model and a little inside it: a |x| + b y + c z <= d. The doors,
// the windows leaning in, the round corners of the nose and of the tail, the bumpers. A plain box would
// hide her behind corners the car does not have.
var planes = [
    [1, 0, 0, .88], [1, .56, 0, 1.384],
    [1, 0, .85, 2.515], [1, 0, 1.75, 4.4],
    [1, 0, -.467, 1.74], [1, 0, -1.45, 3.8],
    [0, 0, 1, 2.34], [0, 0, -1, 2.34]
];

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
// `y` is the height of what she stands on.
function place(x, z, yaw, y) {
    return {
        x: x,
        y: y || 0,
        z: z,
        yaw: yaw
    };
}
function between(a, b, t) {
    return place(mix(a.x, b.x, t), mix(a.z, b.z, t), mix(a.yaw, b.yaw, t), mix(a.y, b.y, t));
}

// Beside the driver's door, or where there is room if it stands open.
function start(s) {
    for (let i = 0; i < 60; ++i) {
        const p = i < 9 ? place(1.7 + Math.random() * .32, .06 + Math.random() * 1.08, .08)
                        : place(Math.random() * 5 - 2.5, Math.random() * 6 - 3, .08);
        if (allowed(s, p.x, p.z))
            return p;
    }
    return place(1.7, .6, .08);
}

function create() {
    const here = place(1.7 + Math.random() * .32, .06 + Math.random() * 1.08, .08);
    return {
        // In the car, or on her way to it.
        aboard: false,
        wanted: false,
        // The back door she got in by, or whose window she has gone to since.
        seat: 2,
        doors: [false, false, false, false],
        here: here,
        age: 0,
        queue: [],
        elapsed: 0,
        next: 0,
        side: 1,
        trips: 0,
        blink: 1.3,
        lastWave: -20,
        freeRear: true,
        current: here,
        after: null,
        reaction: "",
        lastReaction: "",
        joltAt: -1,
        restAfter: 20,
        climbAfter: 40,
        loungeAfter: 70,
        // How far up at the open window she pulls herself this time in there, along `hoist`: on her toes at .5,
        // hanging from its edge at 1. With 0 it stays shut.
        airing: 0,
        // How far along the seat she is in there.
        row: -.82,
        barred: false,
        lidOpen: 0,
        stranded: false,
        exposed: 0,
        recent: [],
        look: 0,
        // The home charger's cable (Cable.create()); whether she is to put its plug "in" the car or to take it
        // "out", and until when she may set about it; and whether the plug waits for her where it is.
        cable: null,
        errand: "",
        fetchBy: 0,
        waits: false,
        // Whether she is round the charger, on moves atCharger() tagged or between them.
        byCharger: false,
        // How far each paw has hold of the cable or the plug, the left first, how far the rest of her is at it, and
        // how far she leans back from it or swings under it.
        held: [0, 0],
        effort: 0,
        // How low she crouches.
        low: 0,
        sway: 0
    };
}

function clearance(x, z) {
    return Math.hypot(Math.max(0, Math.abs(x) - 1.04), Math.max(0, Math.abs(z) - 2.36));
}

// Whether a place is taken: the rear quarter by the home charger, its cable or a raised lid, and the
// floor an open door stands over or swings across.
function taken(s, x, z) {
    if (!s.freeRear && z <= rearLimit)
        return true;
    for (let i = 0; i < 4; ++i) {
        if (!s.doors[i])
            continue;
        const d = doorways[i];
        const dx = (i % 2 ? -x : x) - d.hinge[0], dz = z - d.hinge[1];
        if (dx > -.2 && dz < .25 && Math.hypot(dx, dz) < d.reach + .24)
            return true;
    }
    return false;
}

// Keep a margin for the outstretched paw. Keep clear of the card corners.
function room(s, x, z, margin) {
    return Math.abs(x) < 2.64 && x * x + z * z < 3.17 * 3.17 && clearance(x, z) > margin && !taken(s, x, z);
}

function allowed(s, x, z) {
    return room(s, x, z, .342);
}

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
        // The chord of a running pace can cut a centimetre off a corner
        // if a tap sends her running from this walk.
        if (!room(s, x, z, .356))
            return null;
        path.push(place(x, z, heading));
    }
    return path;
}

function facing(p, eye) {
    return Math.atan2(eye.x - p.x, eye.z - p.z);
}

function choose(s, eye) {
    const angle = Math.atan2(eye.x, eye.z);
    const towardX = Math.sin(angle), towardZ = Math.cos(angle);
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
        const depth = end.x * towardX + end.z * towardZ;
        const turn = Math.abs(start - here.yaw);
        // Prefer somewhere new to pacing back and forth along one door.
        let novelty = Math.min(1, Math.hypot(end.x - here.x, end.z - here.z));
        for (const p of s.recent)
            novelty = Math.min(novelty, Math.hypot(end.x - p.x, end.z - p.z) / 1.8);
        const rank = Math.random() + .43 * length + .24 * Math.min(1, depth) + .89 * novelty + (seek ? .22 : -.34) * turn - .115 * Math.abs(bend);
        if (rank > score) {
            best = path;
            score = rank;
        }
    }
    // A short step into open space gets her out of a tight pocket.
    if (!best) {
        for (let i = 0; i < 24; ++i) {
            const path = candidate(s, here.yaw + i * pi / 12, .36, 0, 0);
            if (path)
                return path;
        }
    }
    return best;
}

// Whether a stretch of the line dips under the roof. Both are straight between the roof's samples, so
// only the stretch's ends and the ridges between them can tell.
function underRoof(y, z, dy, dz, lo, hi) {
    if (lo > hi)
        return false;
    const a = z + dz * lo, b = z + dz * hi;
    const rear = Math.min(a, b), front = Math.max(a, b);
    for (let i = 1; i < roof.length; ++i) {
        const p = roof[i - 1], q = roof[i];
        if (p[0] > front)
            break;
        if (q[0] < rear)
            continue;
        const slope = (q[1] - p[1]) / (q[0] - p[0]);
        if (a >= p[0] && a <= q[0] && y + dy * lo <= p[1] + slope * (a - p[0]))
            return true;
        if (b >= p[0] && b <= q[0] && y + dy * hi <= p[1] + slope * (b - p[0]))
            return true;
        if (dz && q[0] <= front && y + dy * ((q[0] - z) / dz) <= q[1])
            return true;
    }
    return false;
}

// Whether the eye sees a point past the car: the line between them, cut to what lies between the
// car's planes, is under the roof nowhere.
function seen(x, y, z, eye) {
    const dx = eye.x - x, dy = eye.y - y, dz = eye.z - z;
    let lo = 0, hi = 1;
    // Counted loops, as a search for a hiding place comes here a thousand times over.
    for (let i = 0; i < planes.length; ++i) {
        const plane = planes[i];
        const level = plane[3] - plane[1] * y - plane[2] * z, climb = plane[1] * dy + plane[2] * dz;
        for (let side = -1; side <= 1; side += 2) {
            const gap = level - side * plane[0] * x, speed = climb + side * plane[0] * dx;
            if (speed > 0)
                hi = Math.min(hi, gap / speed);
            else if (speed < 0)
                lo = Math.max(lo, gap / speed);
            else if (gap < 0)
                return true;
            if (lo > hi)
                return true;
        }
    }
    return !underRoof(y, z, dy, dz, lo, hi);
}

// Whether a point is on the card, `margin` metres clear of its edge: the camera looks at the car's
// middle, and near by the floor beside the car is outside its picture.
function inView(x, y, z, margin, eye) {
    const away = Math.hypot(eye.x, eye.z), drop = eye.y - middle;
    const far = Math.hypot(away, drop);
    const across = (x * eye.z - z * eye.x) / away;
    const toward = (x * eye.x + z * eye.z) / away;
    const depth = far - (toward * away + (y - middle) * drop) / far;
    const up = ((y - middle) * away - toward * drop) / far;
    return Math.abs(across) + margin < eye.wide * depth && Math.abs(up) + margin < eye.tall * depth;
}

function covered(x, y, z, eye) {
    return !seen(x, y, z, eye);
}

function top(x, z) {
    if (z < crown[0][0] || z > crown[crown.length - 1][0])
        return 0;
    let i = 1;
    while (z > crown[i][0])
        ++i;
    const a = crown[i - 1], b = crown[i];
    return mix(a[1], b[1], (z - a[0]) / (b[0] - a[0])) - camber * x * x;
}

// Whether she stands on top of the car, and how steeply it rises the way she faces.
function onTop(p) {
    return p.y > 0 && Math.abs(p.y - top(p.x, p.z)) < .03;
}
function rise(p) {
    const dx = .06 * Math.sin(p.yaw), dz = .06 * Math.cos(p.yaw);
    const ahead = top(p.x + dx, p.z + dz), behind = top(p.x - dx, p.z - dz);
    return onTop(p) && ahead && behind ? Math.atan((ahead - behind) / .12) : 0;
}

function foot(p, side) {
    const x = p.x + side * stance * Math.cos(p.yaw), z = p.z - side * stance * Math.sin(p.yaw);
    const f = place(x, z, p.yaw, onTop(p) && top(x, z) || p.y);
    f.air = 0;
    return f;
}

function still(s, seconds, kind, focus, pose) {
    const end = pose ? place(s.here.x, s.here.z, s.here.yaw, s.here.y) : s.here;
    if (pose) {
        end.sit = pose.sit || 0;
        end.sleep = pose.sleep || 0;
        end.crouch = pose.crouch || 0;
        end.duck = pose.duck || 0;
        end.peep = pose.peep || 0;
        end.ledge = pose.ledge || 0;
        end.over = pose.over || 0;
        end.pull = pose.pull || 0;
    }
    const k = {
        kind: kind,
        a: s.here,
        b: end,
        duration: seconds,
        gaze: focus || 0
    };
    s.queue.push(k);
    s.here = end;
    return k;
}

// The swing in step i joins the supports of i-1 and i+1. In flight it
// extends into both neighbours, so the two feet can be up at the same time.
function swing(q, i, t) {
    const k = q[i];
    const before = k.start ? 0 : q[i - 1].flight;
    const after = k.stop ? 0 : q[i + 1].flight;
    const air = (t + before) / (1 + before + after);
    const lift = k.kind === "run" ? smooth(air) : smooth((air - .03) / .94);
    const p = between(k.from, k.land, lift);
    p.air = air;
    return p;
}

function steps(s, points, kind, rate, to) {
    const count = points.length - 1;
    const run = kind === "run";
    let from = foot(points[0], s.side), plant = foot(points[0], -s.side);
    for (let i = 0; i < count; ++i) {
        const end = points[i + 1];
        // Both ankles must reach the finish. The last support is there
        // for the whole closing half-step.
        const target = i + 2 >= count ? points[count] : between(end, points[i + 2], .5);
        const land = foot(target, s.side);
        const edge = Math.min(i, count - 1 - i);
        const turn = Math.abs(end.yaw - points[i].yaw);
        const slow = edge === 0 ? 1.21 : edge === 1 ? 1.07 : 1;
        s.queue.push({
            kind: kind,
            a: points[i],
            b: end,
            from: from,
            land: land,
            plant: plant,
            side: s.side,
            start: i === 0,
            stop: i === count - 1,
            flight: run ? .2 * Math.min(1, edge / 2) : 0,
            duration: rate * slow * (1 + turn * .4),
            to: to,
            gaze: 0
        });
        from = plant;
        plant = land;
        s.side = -s.side;
    }
    s.here = points[count];
}

function turnTo(s, yaw, focus, hurry) {
    const delta = wrap(yaw - s.here.yaw);
    if (Math.abs(delta) < .001)
        return;
    const n = Math.max(2, Math.ceil(Math.abs(delta) / (hurry ? .56 : .395)) + 1);
    const path = [];
    for (let i = 0; i <= n; ++i) {
        const t = i === 0 ? 0 : i === n ? 1 : (i - .5) / (n - 1);
        path.push(place(s.here.x, s.here.z, s.here.yaw + delta * t, s.here.y));
    }
    steps(s, path, "turn", hurry ? .16 : .242, focus === undefined ? yaw : focus);
}

// She stops at the end of the step after this one; a run slows down over two more, whose feet are on
// their way already.
function closeStep(s, k) {
    const end = s.next + (k.kind === "run" ? 3 : 1);
    let i = s.next;
    while (i < end && !s.queue[i].stop)
        ++i;
    s.queue.length = i + 1;
    const last = s.queue[i];
    if (!last.stop) {
        // The landing belongs halfway through the next step. Bring the hips that
        // far too, leaving that ankle exactly where the swing puts it.
        last.b = between(last.a, last.b, .5);
        last.land = foot(last.b, last.side);
        last.stop = true;
        last.flight = 0;
        s.queue[i - 1].flight = Math.min(s.queue[i - 1].flight, .1);
    }
    s.here = last.b;
    s.side = -last.side;
}

// Signed metres from the centre of the front bumper along the rounded outline.
// The cut at the back keeps the two flanks apart when the rear is closed.
function along(p) {
    const x = Math.abs(p.x), z = Math.abs(p.z);
    const d = x <= 1.04 ? x : z <= 2.36 ? 1.04 + corner + 2.36 - z
              : 1.04 + radius * Math.atan2(x - 1.04, z - 2.36);
    return (p.x < 0 ? -1 : 1) * (p.z < 0 ? halfLap - d : d);
}

function outline(d, r) {
    if (d > halfLap)
        d -= 2 * halfLap;
    if (d < -halfLap)
        d += 2 * halfLap;
    const side = d < 0 ? -1 : 1;
    const end = Math.abs(d) > halfLap / 2 ? -1 : 1;
    const u = end > 0 ? Math.abs(d) : halfLap - Math.abs(d);
    if (u < 1.04)
        return place(side * u, end * (2.36 + r), 0);
    if (u > 1.04 + corner)
        return place(side * (1.04 + r), end * (2.36 + 1.04 + corner - u), 0);
    const a = (u - 1.04) / radius;
    return place(side * (1.04 + r * Math.sin(a)), end * (2.36 + r * Math.cos(a)), 0);
}

// The way along the car to a place, the shorter way round or else the other; with an open door across
// both, straight there if nothing is in between.
function route(s, goal) {
    let distance = along(goal) - along(s.here);
    if (s.freeRear && Math.abs(distance) > halfLap)
        distance -= Math.sign(distance) * 2 * halfLap;
    return way(s, goal, distance)
        || (s.freeRear && way(s, goal, distance - (Math.sign(distance) || 1) * 2 * halfLap))
        || direct(s, goal);
}

// A path round the corners of a line through some places, each x and z.
function curve(places) {
    let points = places;
    for (let n = 0; n < 3; ++n) {
        const cut = [points[0]];
        for (let i = 1; i < points.length; ++i) {
            const a = points[i - 1], b = points[i];
            if (i > 1)
                cut.push([mix(a[0], b[0], .25), mix(a[1], b[1], .25)]);
            if (i < points.length - 1)
                cut.push([mix(a[0], b[0], .75), mix(a[1], b[1], .75)]);
        }
        cut.push(points[points.length - 1]);
        points = cut;
    }
    const path = [];
    for (let i = 1; i < points.length; ++i) {
        const a = points[i - 1], b = points[i];
        const n = Math.ceil(Math.hypot(b[0] - a[0], b[1] - a[1]) / .045);
        for (let j = i > 1 ? 1 : 0; j <= n; ++j)
            path.push(place(mix(a[0], b[0], j / n), mix(a[1], b[1], j / n), 0));
    }
    head(path);
    return path;
}

// Turns each place of a path the way it runs there.
function head(path) {
    const n = path.length - 1;
    for (let i = 0; i <= n; ++i) {
        const a = path[Math.max(0, i - 2)], b = path[Math.min(n, i + 2)];
        path[i].yaw = Math.atan2(b.x - a.x, b.z - a.z);
    }
}

function line(a, b) {
    const yaw = Math.atan2(b.x - a.x, b.z - a.z);
    const n = Math.max(1, Math.ceil(Math.hypot(b.x - a.x, b.z - a.z) / .045));
    const path = [];
    for (let i = 0; i <= n; ++i)
        path.push(place(mix(a.x, b.x, i / n), mix(a.z, b.z, i / n), yaw));
    // On the car, over its top.
    if (a.y)
        path.forEach(p => p.y = top(p.x, p.z));
    return path;
}

function direct(s, goal) {
    const path = line(s.here, goal);
    return path.every(p => allowed(s, p.x, p.z)) ? path : null;
}

function way(s, goal, distance) {
    const start = along(s.here), r = clearance(s.here.x, s.here.z);
    const finish = clearance(goal.x, goal.z);
    const n = Math.max(1, Math.ceil((Math.abs(distance) + Math.abs(r - finish)) / .045));
    const path = [place(s.here.x, s.here.z, 0)];
    const ease = Math.max(1, Math.abs(distance) / 1.2);
    for (let i = 1; i <= n; ++i) {
        const t = i / n;
        const offset = radius + (r - radius) * smooth(1 - ease * t)
                     + (finish - radius) * smooth(1 - ease * (1 - t));
        const p = outline(start + distance * t, offset);
        // A wide start can brush the edge of the card on the first corner.
        const scale = Math.max(1, Math.hypot(p.x, p.z) / 3.169);
        p.x /= scale;
        p.z /= scale;
        if (!allowed(s, p.x, p.z))
            return null;
        path.push(p);
    }
    head(path);
    return path;
}

// `rate` is its seconds a step.
function travel(s, path, kind, rate) {
    const run = kind === "run";
    const delta = wrap(path[0].yaw - s.here.yaw);
    if (kind === "walk" && Math.abs(delta) > .28)
        still(s, .32 + Math.random() * .25, "notice", clamp(delta, -.57, .57));
    if (Math.abs(delta) > .11)
        turnTo(s, path[0].yaw, undefined, run);

    // Count paces on the outside of a bend too. The ankle stays planted
    // for a whole walking pace, against only three fifths of a running one.
    path[0] = s.here;
    const at = [0];
    let length = 0;
    for (let i = 1; i < path.length; ++i) {
        const a = path[i - 1], b = path[i];
        b.yaw = near(a.yaw, b.yaw);
        const turn = Math.abs(b.yaw - a.yaw);
        const d = Math.hypot(b.x - a.x, b.z - a.z);
        length += Math.max(d / (run ? .17 : pace), (d + stance * turn) / (run ? .19 : .1), turn / .44);
        at.push(length);
    }
    if (!length)
        return;

    // A walk opens and closes with half steps. A run builds up through
    // .3 and .8 of a pace before reaching full stride, and ends in reverse.
    const n = Math.ceil(length + (run ? 1.8 : 1));
    const points = [s.here];
    let j = 0;
    for (let i = 1; i < n; ++i) {
        let part = (i - .5) / (n - 1);
        if (run && n > 2) {
            const d = i === 1 ? .3 : i === n - 1 ? n - 2.1 : i - .9;
            part = d / (n - 1.8);
        }
        const d = part * length;
        while (at[j + 1] <= d)
            ++j;
        points.push(between(path[j], path[j + 1], (d - at[j]) / (at[j + 1] - at[j])));
    }
    points.push(path[path.length - 1]);
    const begin = s.queue.length;
    steps(s, points, kind, rate || (run ? .2 : .34 + Math.random() * .091));
    return begin;
}

function stroll(s, path) {
    let i = travel(s, path, "walk");
    const count = s.queue.length - i;
    const wave = count > 12 && s.trips > 0 && s.age - s.lastWave > 22 && Math.random() < .22;
    const span = wave ? 6 : 10;
    if (count <= span + 2)
        return;
    i += 1 + Math.floor(Math.random() * (count - span - 2));
    if (s.queue[i].side > 0)
        --i;
    for (let j = 0; j < span; ++j) {
        s.queue[i + j].special = wave ? "WalkWave" : "WalkLook";
        s.queue[i + j].index = j;
    }
    if (wave)
        s.lastWave = s.age;
}

// The only way through the paw clearance is square to a door, facing out.
function straight(s, x, kind) {
    const a = s.here, b = place(Math.sign(a.x) * x, a.z, a.yaw);
    const n = 1 + Math.ceil(Math.abs(b.x - a.x) / .103);
    if (n === 1)
        return;
    const points = [a];
    for (let i = 1; i <= n; ++i)
        points.push(between(a, b, Math.min(1, (i - .5) / (n - 1))));
    steps(s, points, kind, .37);
}

function getUp(s) {
    still(s, .9, "sit", 0, {});
    straight(s, doorstep, "walk");
}

function nap(s) {
    still(s, 2.5, "sleep", 0, {sit: 1, sleep: 1});
    still(s, 12 + 18 * Math.random(), "sleep");
    still(s, .7, "sleep", 0, {sit: 1});
    still(s, 1 + Math.random(), "sit");
    getUp(s);
}

function rest(s, eye) {
    if (s.age < s.restAfter || Math.abs(eye.x) < doorstep || Math.random() >= 1 / 3)
        return false;
    const side = Math.sign(eye.x);
    const z = -1 + Math.random() * 2;
    const p = place(side * doorstep, z > .3 ? z + .6 : z, side * pi / 2);
    const path = route(s, p);
    if (!path)
        return false;
    travel(s, path, "walk");
    turnTo(s, p.yaw);
    s.after = sitDown;
    return true;
}

function sitDown(s, eye) {
    // The camera can turn to the other side during the walk to the door.
    if (eye.x * Math.sign(s.here.x) < doorstep)
        return;
    straight(s, 1.08, "back");
    still(s, .9, "sit", 0, {sit: 1});
    still(s, 2 + 2 * Math.random(), "sit");
    nap(s);
}

function greet(s, eye) {
    if (!s.here.sit && !s.here.ledge && !s.here.over)
        turnTo(s, facing(s.here, eye));
    still(s, 3, "greet");
    s.lastWave = s.age;
}

function trip(s, eye) {
    if (rest(s, eye) || mount(s) || lounge(s, eye)) {
        ++s.trips;
        return;
    }
    const path = choose(s, eye);
    if (!path) {
        still(s, 1, "idle");
        return;
    }
    s.recent.push(s.here);
    if (s.recent.length > 3)
        s.recent.shift();
    stroll(s, path);
    const p = s.here;
    const visible = seen(p.x, .3, p.z, eye);
    const wave = visible && s.age - s.lastWave > 16 && (s.trips === 0 || Math.random() < .34);
    if (wave) {
        greet(s, eye);
        s.lastWave += 8;
    } else if (visible && Math.random() < .51) {
        const look = Math.atan2(clamp(p.x, -.89, .89) - p.x, clamp(p.z, -2.17, 2.17) - p.z);
        const diff = wrap(look - p.yaw);
        if (Math.abs(diff) > .65)
            turnTo(s, look - Math.sign(diff) * .38, look);
        still(s, 1.64 + Math.random() * 1.58, "inspect", wrap(look - s.here.yaw));
    } else {
        still(s, visible ? .93 + Math.random() * 2.9 : .42 + Math.random() * .76, "idle");
    }
    ++s.trips;
}

function visibleAt(p, y, offset, eye) {
    return seen(p.x + offset * Math.cos(p.yaw), y, p.z - offset * Math.sin(p.yaw), eye);
}

// Whether her head, `y` metres up, is out in sight as she leans to a side.
function headOut(p, y, side, eye) {
    return visibleAt(p, y, .2 * side, eye)
        && inView(p.x + .2 * side * Math.cos(p.yaw), y, p.z - .2 * side * Math.sin(p.yaw), .15, eye);
}

// Whether all of her can be seen where she stands.
function inSight(p, eye) {
    return seen(p.x, p.y + .3, p.z, eye) && seen(p.x, p.y + .5, p.z, eye) && inView(p.x, p.y + .35, p.z, .3, eye);
}

function bodySeen(p, eye) {
    return seen(p.x, .3, p.z, eye) || visibleAt(p, .3, -.15, eye) || visibleAt(p, .3, .15, eye);
}

// How well a place hides her: 0, she shows as she stands; 1, only her ears come out as she leans; 2,
// her face does. The place is given the way she faces there and the side to lean to.
function hidingPlace(p, eye) {
    if (seen(p.x, .5, p.z, eye))
        return 0;
    const yaw = facing(p, eye);
    let best = 0;
    for (const turn of [0, .52, -.52]) {
        p.yaw = yaw + turn;
        const side = headOut(p, .5, 1, eye) ? 1 : headOut(p, .5, -1, eye) ? -1 : 0;
        if (!side || bodySeen(p, eye) || visibleAt(p, .5, -.11 * side, eye) || visibleAt(p, .5, .11 * side, eye)
                || visibleAt(p, 0, -stance, eye) || visibleAt(p, 0, stance, eye))
            continue;
        const shows = headOut(p, .4, side, eye) ? 2 : 1;
        if (shows > best) {
            best = shows;
            p.lean = side;
            p.turn = turn;
        }
        if (best === 2)
            break;
    }
    p.yaw = yaw + (p.turn || 0);
    return best;
}

// The nearest place along the car that `fits`, with the way there: one it gives 2, else one it gives 1.
function destination(s, spacing, nearest, fits) {
    const start = along(s.here);
    const end = halfLap / 2 - rearLimit;
    const limit = s.freeRear ? halfLap : end + Math.abs(start);
    let second = null;
    for (let d = nearest; d <= limit; d += spacing) {
        for (let way = -1; way <= 1; way += 2) {
            const u = start + way * d;
            if (!s.freeRear && Math.abs(u) >= end)
                continue;
            const p = outline(u, radius);
            const fit = fits(p);
            if (!fit || (fit === 1 && second))
                continue;
            const path = route(s, p);
            if (path && fit === 2)
                return {path: path, goal: p};
            if (path)
                second = {path: path, goal: p};
        }
    }
    return second;
}

// Waves where she can be seen: the car may stand before her, and may be turned as she runs or turns,
// so she looks again after each.
function answer(s, eye) {
    s.reaction = "wave";
    const out = inSight(s.here, eye) ? null : destination(s, .12, .12, p => inSight(p, eye) ? 2 : 0);
    if (out) {
        travel(s, out.path, "run");
    } else if (Math.abs(wrap(facing(s.here, eye) - s.here.yaw)) > .3) {
        turnTo(s, facing(s.here, eye));
    } else {
        greet(s, eye);
        return;
    }
    s.after = answer;
}

function hide(s, eye) {
    const spot = destination(s, .035, 0, p => hidingPlace(p, eye));
    if (!spot) {
        s.lastReaction = "wave";
        answer(s, eye);
        return;
    }
    s.reaction = "hide";
    const p = spot.goal;
    travel(s, spot.path, "run");
    turnTo(s, p.yaw, undefined, true);
    still(s, .4, "hide", 0, {crouch: 1});
    still(s, 1.2, "hide");
    still(s, 1.4, "peek").lean = p.lean;
    still(s, .8, "hide");
    still(s, 2.1, "peek").lean = p.lean;
    still(s, .4, "notice", 0, {});
    s.exposed = 0;
    s.after = answer;
}

// A hop to a place higher or lower: she crouches, flies and lands. From a seat she only slips off. `peak` is
// how far over the straight way it takes her, more where she has the car's nose to clear.
function leap(s, to, peak) {
    const crouch = s.here.sit || s.here.hang ? .05 : .24, flight = .44, land = .22;
    const seconds = crouch + flight + land;
    to.yaw = near(s.here.yaw, to.yaw);
    s.queue.push({
        kind: "leap",
        a: s.here,
        b: to,
        duration: seconds,
        off: crouch / seconds,
        down: (crouch + flight) / seconds,
        peak: peak || (to.y > s.here.y ? .2 : .09),
        tilt: s.here.hang ? undefined : s.here.sit ? -rise(s.here) : 0,
        gaze: 0
    });
    s.here = to;
    return s.queue[s.queue.length - 1];
}

// A place of a back door's, facing out of the car or into it.
function doorPlace(door, name, out) {
    const p = doorways[door][name], side = door % 2 ? -1 : 1;
    return place(side * p[0], p[1], (out ? side : -side) * pi / 2, p[2]);
}

// The moves `act` plans need this door open: the frame asks for it, and she may be in its way.
function through(s, door, act) {
    const from = s.queue.length;
    act();
    for (let i = from; i < s.queue.length; ++i)
        s.queue[i].door = door;
}

// Out of the car, where she rode along unseen.
function alight(s, door) {
    s.aboard = false;
    clearPlan(s, doorPlace(door, "seat", true));
    s.current = s.here;
    s.elapsed = 0;
    s.look = 0;
    getOut(s, door);
}

// On to the sill, a look round, down and clear of the door, and hello.
function getOut(s, door) {
    through(s, door, () => {
        still(s, s.doors[door] ? .15 : 1.05, "idle");
        leap(s, doorPlace(door, "sill", true));
        still(s, 1.1, "look");
        const ground = doorPlace(door, "ground", true), clear = doorPlace(door, "clear", true);
        ground.yaw = Math.atan2(clear.x - ground.x, clear.z - ground.z);
        leap(s, ground);
        travel(s, line(ground, clear), "run");
    });
    s.after = hello;
}

function hello(s, eye) {
    if (inSight(s.here, eye))
        greet(s, eye);
    else
        trip(s, eye);
}

// Into the back of the car, by the nearer door. With no way to either she waits for one.
function board(s, eye) {
    let door = -1, path = null;
    for (let i = 2; i < 4; ++i) {
        const found = route(s, doorPlace(i, "clear"));
        if (found && (!path || found.length < path.length)) {
            path = found;
            door = i;
        }
    }
    s.after = board;
    if (!path) {
        still(s, .5, "idle");
        return;
    }
    // Quicker than when she plays: the car may set off ten seconds after its driver sat down.
    travel(s, path, "run", .165);
    s.row = rowFor(eye);
    getIn(s, door, windowPlace(s, door));
    s.after = ride;
}

// From clear of a back door on to the seat, where she turns round on her feet to the door and pulls it shut.
function getIn(s, door, seat) {
    const ground = doorPlace(door, "ground");
    turnTo(s, Math.atan2(ground.x - s.here.x, ground.z - s.here.z), undefined, true);
    through(s, door, () => {
        // It opens for her raised paw.
        if (!s.doors[door])
            still(s, .95, "reach");
        travel(s, line(s.here, ground), "run");
        leap(s, doorPlace(door, "sill"));
        leap(s, place(seat.x, seat.z, s.here.yaw, seat.y));
        turnTo(s, seat.yaw, undefined, true);
        still(s, .5, "pull", 0, {pull: 1});
    });
    // As long as it takes to swing.
    still(s, 1.2, "pull", 0, {});
    s.seat = door;
}

// The back door on the side the card shows, or -1 where it stands open or she would be hard to see at its window:
// from ahead or behind, or with the window off the card.
function loungeDoor(s, eye) {
    if (Math.abs(eye.x) < .4 * Math.hypot(eye.x, eye.z)
            || !inView(Math.sign(eye.x) * cabin.edge[0], cabin.edge[1], -.78, .2, eye))
        return -1;
    const door = eye.x > 0 ? 2 : 3;
    return s.doors[door] ? -1 : door;
}

// Now and then she spends a while in the back of the car: a look out of the window and a wave.
function lounge(s, eye) {
    return !s.barred && s.age >= s.loungeAfter && Math.random() < 1 / 3 && visit(s, eye, "walk");
}

// Tapped, she runs to it.
function hopIn(s, eye) {
    if (s.barred || !visit(s, eye, "run")) {
        s.lastReaction = "wave";
        answer(s, eye);
        return;
    }
    s.reaction = "lounge";
}

function visit(s, eye, kind) {
    const door = loungeDoor(s, eye), path = door < 0 ? null : route(s, doorPlace(door, "clear"));
    if (!path)
        return false;
    s.loungeAfter = s.age + 240;
    // An answer to a tap is given at the open window: through the glass her wave is hard to see.
    s.airing = Math.random() < .5 ? 1 : s.reaction ? .5 : 0;
    travel(s, path, kind);
    s.after = (s, eye) => {
        // The car was turned on her way: her answer would be at a window nobody sees.
        if (s.reaction && loungeDoor(s, eye) !== door) {
            s.lastReaction = "wave";
            answer(s, eye);
            return;
        }
        if (s.doors[door]) {
            trip(s, eye);
            return;
        }
        // With her waving paw clear of the pillar too, which leaning out as she hangs brings past it.
        s.row = s.airing === .5 && eye.z >= 0 ? -.93 : rowFor(eye);
        getIn(s, door, windowPlace(s, door));
        s.after = lookOut;
    };
    return true;
}

// Where along the back seat she is clear of the pillar that stands before the window from where the camera is.
function rowFor(eye) {
    return eye.z < 0 ? -.73 : -.82;
}

// On the back seat at a door's window, facing out of it.
function windowPlace(s, door) {
    const side = door % 2 ? -1 : 1;
    return place(side * cabin.window[0], s.row, side * pi / 2, cabin.window[1]);
}

// The moves `act` plans are on the back seat, with the door shut.
function inside(s, act) {
    const from = s.queue.length;
    act();
    for (let i = from; i < s.queue.length; ++i)
        s.queue[i].inside = true;
}

function lookOut(s) {
    // Opened from outside before she was at it.
    if (s.doors[s.seat]) {
        s.reaction = "";
        getOut(s, s.seat);
        return;
    }
    inside(s, () => {
        if (s.airing) {
            still(s, 1, "window");
            // Not before the glass is out of her way.
            pullUp(s, s.airing, .6 + 1.2 * s.airing).pane = true;
        } else {
            still(s, .8, "window", 0, {ledge: .3});
        }
        // Tapped, she has an answer to give first.
        still(s, s.reaction ? .4 : 2.5 + 2 * Math.random(), "window");
        greet(s);
        still(s, 6 + 6 * Math.random(), "window");
        if (s.airing) {
            pullUp(s, 0, .6 + s.airing);
            s.queue.forEach(k => k.window = true);
        } else {
            still(s, .6, "window", 0, {});
        }
    });
    s.after = s => getOut(s, s.seat);
}

// Up by her paws on the window's edge, as far along `hoist` as `over`, or down from it.
function pullUp(s, over, seconds) {
    const p = hoist.find(at => at[0] === over), side = s.seat % 2 ? -1 : 1;
    const to = place(side * p[1], s.row, s.here.yaw, p[2]);
    to.over = over;
    const k = {kind: "hoist", a: s.here, b: to, duration: seconds, gaze: 0};
    s.queue.push(k);
    s.here = to;
    return k;
}

// In from the window's edge at once, whatever she is at there. Never without a move planned: with none, a tap or the
// bonnet would find her up there and take her to be on the car.
function comeIn(s) {
    const k = s.queue[s.next], waved = k && k.kind === "greet" ? s.elapsed / k.duration : 0;
    clearPlan(s, s.current);
    s.elapsed = 0;
    inside(s, () => {
        if (waved)
            Object.assign(still(s, .25, "lower"), {waved: waved, window: k.window});
        if (s.here.over)
            pullUp(s, 0, 1.2).window = true;
        else
            still(s, .1, "window");
    });
}
// And back from it on her feet.
function standBack(s) {
    inside(s, () => {
        if (s.here.ledge)
            still(s, .6, "window", 0, {});
    });
}

// In the car until it has been driven, for alight(), or until hopOut(): at the window on the side the card shows.
function ride(s, eye) {
    s.aboard = true;
    s.wanted = false;
    const door = loungeDoor(s, eye);
    if (door >= 0 && door !== s.seat) {
        s.row = rowFor(eye);
        changeSides(s, door);
    }
    inside(s, () => {
        if (s.here.ledge !== .3)
            still(s, .8, "window", 0, {ledge: .3});
        still(s, 3 + 3 * Math.random(), "window");
    });
}

// Put in the car at once, for the caller while she is out of sight.
function putIn(s, eye) {
    s.row = rowFor(eye);
    s.seat = Math.max(2, loungeDoor(s, eye));
    restart(s, windowPlace(s, s.seat));
    s.aboard = true;
}

// Over the back seat to its other window, which is hers from her first step on.
function changeSides(s, door) {
    standBack(s);
    inside(s, () => {
        const from = s.queue.length;
        const to = windowPlace(s, door), path = line(place(s.here.x, s.here.z), to);
        path.forEach(p => p.y = to.y);
        // Quicker than on the floor: the car may leave before she is there.
        turnTo(s, path[0].yaw, undefined, true);
        travel(s, path, "walk", .24);
        turnTo(s, to.yaw, undefined, true);
        for (let i = from; i < s.queue.length; ++i)
            s.queue[i].seat = door;
    });
}

// The car stays where it is, or her door was opened from outside: out again, by the door whose window she is at, or is
// on her way to over the seat.
function hopOut(s) {
    s.aboard = false;
    s.reaction = "";
    const k = s.queue[s.next];
    if (k && k.side) {
        let end = s.next + 1;
        while (s.queue[end] && s.queue[end].side)
            ++end;
        s.queue.length = end;
        s.here = s.queue[end - 1].b;
    } else {
        comeIn(s);
    }
    standBack(s);
    s.after = s => getOut(s, s.seat);
}

// Whether a move is one through a doorway, where the rules of the floor do not hold.
function inDoorway(k) {
    return k.door !== undefined || (k.a.y > 0 && !k.top && !inFrunk(k) && !k.inside && !k.charger);
}

// Whether a move is in the frunk, or right before it with the lid open for her.
function inFrunk(k) {
    return k.lid !== undefined;
}

// Now and then she climbs the car: to its front, up over the bonnet and the windscreen to the edge of the
// roof, where she sits a while, and down again on her bottom.
function mount(s) {
    if (s.barred || s.age < s.climbAfter || Math.random() >= 1 / 3)
        return false;
    const path = route(s, place(Math.random() * .5 - .25, foreground, 0));
    if (!path)
        return false;
    travel(s, path, "walk");
    turnTo(s, pi);
    s.after = climb;
    return true;
}

// The moves `act` plans are on the car, or right before it.
function onCar(s, act) {
    const from = s.queue.length;
    act();
    for (let i = from; i < s.queue.length; ++i)
        s.queue[i].top = true;
}

// Up over an edge of the car by one of the tables above, to the place it ends at.
function clamber(s, way, to) {
    s.queue.push({kind: "clamber", way: way, a: s.here, b: to, duration: 2.3, gaze: 0});
    s.here = to;
}

function climb(s) {
    if (s.barred)
        return;
    s.climbAfter = s.age + 150;
    onCar(s, () => {
        travel(s, line(s.here, place(s.here.x, scramble[0][1])), "walk");
        const x = s.here.x, z = scramble[scramble.length - 1][1];
        clamber(s, scramble, place(x, z, s.here.yaw, top(x, z)));
    });
    s.after = ascend;
}

function ascend(s) {
    onCar(s, () => {
        if (s.here.z > 1.3)
            travel(s, line(s.here, place(s.here.x, 1.15)), "run");
        // Not again when a tap stopped her there.
        if (s.here.z > perch + .01)
            travel(s, line(s.here, place(s.here.x, perch)), "walk");
    });
    s.after = settle;
}

function settle(s, eye) {
    onCar(s, () => {
        turnTo(s, 0);
        still(s, .9, "sit", 0, {sit: 1});
        still(s, 2.5 + 2 * Math.random(), "look");
        if (inSight(s.here, eye))
            greet(s, eye);
        still(s, 3 + 5 * Math.random(), "look");
    });
    s.after = slideDown;
}

// Tapped up there: she waves from where she is, and goes on.
function salute(s, eye) {
    const seated = s.here.sit;
    onCar(s, () => {
        greet(s, eye);
        if (seated)
            still(s, 2 + 2 * Math.random(), "look");
    });
    s.after = seated ? slideDown : ascend;
}

function slideDown(s) {
    onCar(s, () => {
        if (!s.here.sit) {
            turnTo(s, 0);
            still(s, .6, "sit", 0, {sit: 1});
        }
        const x = s.here.x, edge = place(x, 2.14, s.here.yaw, top(x, 2.14));
        edge.sit = 1;
        s.queue.push({
            kind: "slide",
            a: s.here,
            b: edge,
            duration: .5 + Math.sqrt(Math.max(0, edge.z - s.here.z)),
            gaze: 0
        });
        s.here = edge;
        leap(s, place(x, foreground, 0), .24);
    });
    s.after = s.wanted ? board : replyTo(s) || hello;
}

// Whether she would be seen as she peeps out of the frunk: from ahead, with the car's nose on the card.
function frunkInSight(eye) {
    return Math.abs(Math.atan2(eye.x, eye.z)) < 1.1 && inView(0, .8, rim.z, .3, eye);
}

// How far open the lid is as she peeps out under it: so far that the line from the camera to her face, `depth`
// behind its front edge, just passes under that.
function peepLid(eye) {
    const depth = .29, face = .88, away = Math.hypot(eye.x, eye.z);
    const edge = face + depth * away / Math.max(.4 * away, eye.z) * (eye.y - face) / away;
    // The edge's height was measured at some openings; between them it is as good as straight.
    return clamp(.3 + (edge - .91) / 1.7, .3, .46);
}

// To the front of the car and into the frunk, to peep out from under its lid.
function stow(s, eye) {
    const path = !s.barred && frunkInSight(eye)
        && route(s, place(eye.x < 0 ? -offLatch : offLatch, foreground, 0));
    if (!path) {
        s.lastReaction = "wave";
        answer(s, eye);
        return;
    }
    s.reaction = "stow";
    travel(s, path, "run");
    turnTo(s, pi, undefined, true);
    s.after = climbIn;
}

// The moves `act` plans are in the frunk, or right before it, with its lid this far open: the frame asks
// for it. The first of them waits until it is as far open as `room`: where the car is slow to draw, its
// animation falls behind her.
function underLid(s, lid, room, act) {
    const from = s.queue.length;
    act();
    for (let i = from; i < s.queue.length; ++i)
        s.queue[i].lid = lid;
    if (s.queue.length > from)
        s.queue[from].room = room;
}

function climbIn(s, eye) {
    if (s.barred) {
        answer(s, eye);
        return;
    }
    const ajar = peepLid(eye);
    // It opens for her raised paw.
    underLid(s, 1, 0, () => still(s, .95, "reach"));
    underLid(s, 1, .4, () => {
        travel(s, line(s.here, place(s.here.x, tumble[0][1])), "walk");
        const end = tumble[tumble.length - 1];
        clamber(s, tumble, place(s.here.x, end[1], s.here.yaw, end[2]));
        turnTo(s, 0, undefined, true);
    });
    underLid(s, lidDown, 0, () => {
        // She watches it come, and goes down with it as it reaches her.
        const k = still(s, 3.2, "duck", 0, {duck: 1});
        takeLid(k, 1, 0, 1);
        k.pressed = true;
        still(s, .9, "duck");
    });
    peepOut(s, ajar, 2.2);
    underLid(s, lidDown, 0, () => {
        // It comes down after her.
        takeLid(still(s, 1.3, "duck", 0, {duck: 1}), ajar, .3, 1);
        still(s, .8, "duck");
    });
    peepOut(s, ajar, 3.2);
    s.after = popUp;
}

// Up from under the lid, which goes up before her, and a look round.
function peepOut(s, ajar, seconds) {
    underLid(s, ajar, 0, () => {
        takeLid(still(s, 1.3, "peep", 0, {duck: 1, peep: 1}), lidDown, 0, .65);
        still(s, seconds, "peep");
    });
}

// A move that takes the lid along from `ajar` to its `lid`, from one part of its time to another.
function takeLid(k, ajar, begin, end) {
    k.ajar = ajar;
    k.begin = begin;
    k.end = end;
}
// How far open a move wants the lid, `t` of the way through it.
function lidAt(k, t) {
    if (k.ajar === undefined)
        return k.lid || 0;
    return mix(k.ajar, k.lid, smooth((t - k.begin) / (k.end - k.begin)));
}

// Up with the lid, and hello.
function popUp(s, eye) {
    underLid(s, 1, .5, () => {
        still(s, 1, "rise", 0, {peep: s.here.peep});
        if (inSight(s.here, eye))
            greet(s, eye);
    });
    s.after = climbOut;
}

function climbOut(s) {
    underLid(s, 1, .5, () => {
        if (s.here.duck)
            still(s, 1, "rise", 0, {peep: s.here.peep});
        turnTo(s, 0);
        leap(s, place(s.here.x, rim.z, 0, rim.y));
        leap(s, place(s.here.x, foreground, 0), .17);
    });
    // Its lid has to come down before she goes up there.
    s.climbAfter = Math.max(s.climbAfter, s.age + 60);
    s.after = s.wanted ? board : s.reaction ? answer : null;
}

// Where the charger's cable hangs at a height as she comes to it.
function cableAt(cable, y) {
    const joints = cable.begin.joints;
    let i = joints.length - 1;
    while (i > joints.length / 2 && y < joints[i - 1][1])
        --i;
    const a = joints[i - 1], b = joints[i], t = clamp((y - a[1]) / (b[1] - a[1]), 0, 1);
    return {x: mix(a[0], b[0], t), z: mix(a[2], b[2], t)};
}

// Where she hangs by her paws from the plug in the car, swung forward by `tilt`.
function hanging(cable, tilt) {
    const joints = cable.end.joints, end = joints[joints.length - 1], tip = cable.end.plug.place;
    const yaw = Math.atan2(tip[0] - end[0], tip[2] - end[2]), out = behind + shoulders * Math.sin(tilt);
    const p = place(end[0] - out * Math.sin(yaw), end[2] - out * Math.cos(yaw), yaw,
                    end[1] - under - shoulders * Math.cos(tilt));
    p.hang = 1;
    return p;
}

// Whether she is coming out of the car, which she finishes before she goes to the charger.
function leavingCar(s) {
    const k = s.queue[s.next];
    return !!k && inDoorway(k) && s.after === hello;
}

// Whether she would go to the charger now: if she is at something she does not leave for it, its plug goes by itself.
function fetches(s) {
    const k = s.queue[s.next];
    const busy = s.current.y || (k && (inDoorway(k) || k.charger || k.inside || k.top || inFrunk(k)));
    return !(s.aboard || s.wanted || s.errand || astray(s) || (busy && !leavingCar(s)));
}

// The cable was plugged into the real car, or came out of it: she goes to do the same on the screen, `errand` "in" or
// "out", where the plug waits for her. Only while she `fetches()`.
function fetch(s, cable, errand) {
    s.cable = cable;
    s.errand = errand;
    s.waits = true;
    s.fetchBy = s.age + 25;
    s.reaction = "";
    if (!leavingCar(s))
        leaveOff(s);
    s.after = goFetch;
}

// Whether she is done with the charger's cable: no errand, and no paw still on its way from it.
function emptyHanded(s) {
    return !s.errand && !s.held[0] && !s.held[1] && !s.effort && !s.queue[s.next].hold;
}

// The moves `act` plans are round the charger, where the rear is closed to her otherwise.
function atCharger(s, act) {
    const from = s.queue.length;
    act();
    for (let i = from; i < s.queue.length; ++i)
        s.queue[i].charger = true;
}

// The moves `act` plans are with something in her paws (Cable.js, `hold`).
function holding(s, what, act) {
    const from = s.queue.length;
    act();
    for (let i = from; i < s.queue.length; ++i)
        s.queue[i].hold = what;
}

// To where the rear begins, on the side that is nearer to the cable from where she is.
function goFetch(s) {
    const out = s.errand === "out";
    let best = null, side = 0, length = Infinity;
    for (const way of [1, -1]) {
        const path = route(s, place(way * lane[0][0], lane[0][1]));
        // From the right the way round the corner is the longer.
        const far = path ? path.length * .045 + (way < 0 ? out ? 2.4 : .9 : 0) : Infinity;
        if (far < length) {
            best = path;
            side = way;
            length = far;
        }
    }
    if (!best) {
        // Tried again until her time is up: a door may shut.
        still(s, .5, "idle");
        s.after = goFetch;
        return;
    }
    travel(s, best, "run", .18);
    s.after = s => {
        atCharger(s, () => {
            // Facing the charger, or the port in the car's flank.
            const at = cableAt(s.cable, hands[0]), yaw = out ? hanging(s.cable, 0).yaw : pi;
            const foot = [at.x - hug * Math.sin(yaw), at.z - hug * Math.cos(yaw)];
            const round = lane.slice(1).map(p => [side * p[0], p[1]]);
            const corner = !out ? round : side > 0 ? toPort.left : round.slice(0, 2).concat(toPort.right);
            travel(s, curve([[s.here.x, s.here.z]].concat(corner, [foot])), "run", .18);
            turnTo(s, yaw, undefined, true);
        });
        s.after = out ? takeOut : plugIn;
    };
}

// She tugs at the cable until the plug comes out of its holder and down on her shoulder, and takes it to the
// car: up to the port with it, in, a shove as she hangs there, and down.
function plugIn(s) {
    atCharger(s, () => {
        const up = hanging(s.cable, 0), below = away(up);
        tugOut(s, .95);
        carry(s, haul.concat([[below.x, below.z]]), up.yaw);
        // As high as she gets, so that the plug goes in level.
        holding(s, "raise", () => leap(s, up, up.y / 4));
        holding(s, "seat", () => still(s, 1.1, "shove"));
        letGo(s);
        // Up at it, whether it sits.
        still(s, 1, "inspect");
    });
    s.after = leaveCharger;
}

// The other way: she tugs it out of the car, takes it to the charger and tosses it up into its holder, which is
// twice as high as she is.
function takeOut(s) {
    atCharger(s, () => {
        const [x, z] = haulBack[haulBack.length - 1], holder = s.cable.rest.plug.place;
        // It has less far to fall than from the charger.
        tugOut(s, .8);
        carry(s, haulBack, Math.atan2(holder[0] - x, holder[2] - z));
        holding(s, "heave", () => still(s, 1.3, "heave"));
        holding(s, "toss", () => still(s, .6, "toss"));
        still(s, 1, "inspect");
    });
    s.after = leaveCharger;
}

function tugOut(s, seconds) {
    holding(s, "cable", () => {
        still(s, .5, "grasp");
        still(s, 1.7, "tug");
    });
    holding(s, "catch", () => still(s, seconds, "catch"));
}

function carry(s, way, yaw) {
    holding(s, "carry", () => {
        const path = curve([[s.here.x, s.here.z]].concat(way));
        turnTo(s, path[0].yaw, undefined, true);
        travel(s, path, "walk", .23);
        turnTo(s, yaw, undefined, true);
    });
}

// On the floor below a place where she hangs, off from what she hangs on and clear of the car.
function away(p) {
    const x = p.x - .34 * Math.sin(p.yaw), z = p.z - .34 * Math.cos(p.yaw);
    return place(x, Math.abs(x) < 1.1 ? Math.min(z, -2.68) : z, p.yaw);
}
function letGo(s) {
    leap(s, away(s.here));
}

// Out of the rear again, by the side she is on.
function leaveCharger(s) {
    const side = s.here.x < -.5 ? -1 : 1, x = side * s.here.x, z = s.here.z;
    atCharger(s, () => {
        // From behind the car round its corner, from beside it straight on.
        const ahead = lane.filter((p, i) => i === 0 || (p[0] > x + .25 && p[1] > z + (x < 1 ? -.1 : .05)));
        travel(s, curve([[s.here.x, z]].concat(ahead.reverse().map(p => [side * p[0], p[1]]))), "run");
    });
    s.after = s.wanted ? board : hello;
}

// The plug need not wait for her any more: the real cable went the other way again, someone sits down to drive, or
// she does not get there. She lets go, and leaves the rear.
function callOff(s) {
    const k = s.queue[s.next];
    s.errand = "";
    s.waits = false;
    if (k && k.charger) {
        if (k.kind === "leap" && !k.hold) {
            s.queue.length = s.next + 1;
            s.here = k.b;
        } else if (k.side) {
            closeStep(s, k);
        } else {
            // Crouched for a hop or a toss she straightens first.
            const low = s.low;
            clearPlan(s, s.current);
            s.elapsed = 0;
            atCharger(s, () => {
                if (s.here.y) {
                    s.here.hang = 1;
                    letGo(s);
                } else if (low) {
                    still(s, .3, "straighten").low = low;
                }
            });
        }
        for (let i = s.next; i < s.queue.length; ++i)
            s.queue[i].hold = "";
        s.after = leaveCharger;
        return;
    }
    if (k && inDoorway(k)) {
        s.after = s.wanted ? board : hello;
        return;
    }
    leaveOff(s);
    s.after = s.wanted ? board : null;
}

// Down from where she is on the car.
function wayDown(s) {
    return onTop(s.here) ? slideDown : climbOut;
}

// What a tap has her do, by `reaction`.
function replyTo(s) {
    return {wave: answer, hide: hide, stow: stow, lounge: hopIn}[s.reaction];
}

function clearPlan(s, here) {
    s.here = here;
    s.queue = [];
    s.next = 0;
    s.after = null;
}

function restart(s, here) {
    clearPlan(s, here);
    s.current = here;
    s.elapsed = 0;
    s.joltAt = -1;
    s.reaction = "";
    s.stranded = false;
    s.errand = "";
    s.waits = false;
    s.byCharger = false;
    s.held = [0, 0];
    s.effort = 0;
    s.sway = 0;
}

// Her way is closed ahead: she stops at the end of her step, and does what she was at another way.
function turnBack(s) {
    leaveOff(s);
    s.after = s.errand ? goFetch : replyTo(s) || null;
}

// The bonnet opened under her: she stops as she is, in the middle of a move, until she is put elsewhere.
function strand(s) {
    s.stranded = true;
    if (s.next >= s.queue.length)
        still(s, 1, "idle");
}

function astray(s) {
    const k = s.queue[s.next];
    return s.stranded || !s.aboard && !s.byCharger && !s.current.y && !(k && inDoorway(k)) && taken(s, s.current.x, s.current.z);
}

function calm(s) {
    const k = s.queue[s.next];
    return !!k && k.kind === "sleep" && k.a.sleep === 1 && k.b.sleep === 1;
}

function found(s) {
    clearPlan(s, s.current);
    s.elapsed = 0;
    s.joltAt = s.age;
    still(s, .4, "notice", 0, {});
    s.after = answer;
}

function foundInFrunk(s) {
    clearPlan(s, s.current);
    s.elapsed = 0;
    s.joltAt = s.age;
    s.after = popUp;
}

function call(s, eye) {
    const k = s.queue[s.next];
    if (s.wanted || s.errand || astray(s) || (k && (k.charger || inDoorway(k) || comingDown(k) || (inFrunk(k) && !s.reaction))))
        return;
    if (k && k.inside) {
        // At the window she waves; anywhere else in there she is on her way to it.
        if (k.kind === "window" && (s.current.ledge > .25 || s.current.over > .3) && !s.reaction) {
            s.reaction = "wave";
            s.joltAt = s.age;
            const rest = s.queue.slice(s.next + 1).filter(k => k.kind !== "greet"), end = s.here, then = s.after;
            clearPlan(s, s.current);
            s.elapsed = 0;
            // From wherever she hangs just then.
            inside(s, () => s.here.over ? still(s, 3, "greet", 0, {over: s.airing}) : greet(s));
            s.queue[0].window = k.window;
            // She was about to let go of the window's edge, but for where she waits for the car to leave.
            if (rest.length === 0 && !s.aboard)
                inside(s, () => still(s, .6, "window", 0, {}));
            s.queue.push(...rest);
            s.here = end;
            s.after = then;
        }
        return;
    }
    if (s.reaction) {
        if (k && (k.kind === "hide" || k.kind === "peek"))
            found(s);
        else if (k && (k.kind === "duck" || k.kind === "peep"))
            foundInFrunk(s);
        return;
    }
    const choices = reactions.filter(r => r !== s.lastReaction && (r !== "stow" || (!s.barred && frunkInSight(eye)))
                                          && (r !== "lounge" || (!s.barred && loungeDoor(s, eye) >= 0)));
    s.reaction = choices[Math.floor(Math.random() * choices.length)];
    s.lastReaction = s.reaction;
    s.joltAt = s.age;
    // Waving of her own accord already, she waves it out, which is the answer or comes before it.
    if (k && k.kind === "greet") {
        if (s.reaction !== "wave") {
            // The end of a wave takes a tap as answered.
            const asked = s.reaction;
            s.queue.length = s.next + 1;
            s.here = k.b;
            s.after = (s, eye) => {
                s.reaction = asked;
                (k.top ? slideDown : replyTo(s))(s, eye);
            };
        }
        return;
    }
    if (k && k.top && (s.current.y || k.kind === "clamber")) {
        leaveOff(s);
        s.after = s.reaction === "wave" ? salute : slideDown;
        return;
    }
    if (k && (k.kind === "sit" || k.kind === "sleep") && s.reaction === "wave") {
        clearPlan(s, s.current);
        s.elapsed = 0;
        still(s, Math.max(.32, .9 * (1 - s.here.sit)), "sit", 0, {sit: 1});
        greet(s, eye);
        s.after = nap;
        return;
    }
    leaveOff(s);
    // The view and the way round the rear can both change while she gets up.
    s.after = replyTo(s);
}

function comingDown(k) {
    return (k.top || inFrunk(k)) && (k.kind === "slide" || k.kind === "leap");
}

// She stops what she is at, and ends up standing, clear of the car, or where she is on top of it. A clamber,
// a paw raised to the car and sitting down up there she finishes.
function leaveOff(s) {
    const k = s.queue[s.next];
    if (k && (k.kind === "clamber" || k.kind === "reach" || (k.top && k.kind === "sit"))) {
        s.queue.length = s.next + 1;
        s.here = k.b;
    } else if (k && k.side) {
        closeStep(s, k);
    } else {
        const waved = k && k.kind === "greet" ? s.elapsed / k.duration : 0;
        clearPlan(s, s.current);
        s.elapsed = 0;
        // Her paw comes down from where the wave had it.
        if (waved)
            still(s, .25, "lower").waved = waved;
        if (s.here.sit && !s.here.y) {
            if (s.here.sleep)
                still(s, .32, "sit", 0, {sit: 1});
            getUp(s);
            return;
        }
        if (s.here.crouch || s.here.lean)
            still(s, .4, "notice", 0, {});
    }
    if (s.here.y) {
        for (let i = s.next; i < s.queue.length; ++i)
            Object.assign(s.queue[i], k.top ? {top: true} : {lid: 1});
    } else if (clearance(s.here.x, s.here.z) <= .342) {
        if (s.here.z > 2.36)
            travel(s, line(s.here, place(s.here.x, foreground)), "walk");
        else
            straight(s, doorstep, "walk");
    }
}

// The driver left again: she need not come, unless she is in the doorway already.
function relent(s) {
    const k = s.queue[s.next];
    // She was getting out as they sat down: then that is all she does.
    if (s.after === board && k && inDoorway(k)) {
        s.wanted = false;
        s.after = hello;
        return;
    }
    if (!s.wanted || (k && (inDoorway(k) || k.inside)))
        return;
    s.wanted = false;
    if (k && (k.top || inFrunk(k) || k.charger)) {
        if (s.after === board)
            s.after = null;
        return;
    }
    if (!astray(s))
        leaveOff(s);
    s.after = null;
}

// Someone sat down to drive: she comes along, whatever she is at.
function want(s) {
    if (s.wanted || s.aboard)
        return;
    s.wanted = true;
    s.reaction = "";
    const k = s.queue[s.next];
    if (s.errand) {
        callOff(s);
        return;
    }
    if (k && k.charger) {
        // On her way out from there already, or about to be.
        if (s.after !== leaveCharger)
            s.after = board;
        return;
    }
    if (k && k.inside) {
        // Over the seat she goes on.
        if (!k.side)
            comeIn(s);
        s.after = ride;
        return;
    }
    // On her way in she stays in.
    if (k && inDoorway(k) && s.after === lookOut) {
        s.after = ride;
        return;
    }
    if (!astray(s) && !(k && (inDoorway(k) || comingDown(k))))
        leaveOff(s);
    s.after = s.here.y && !(k && inDoorway(k)) ? wayDown(s) : board;
}

// Where her feet are as she hangs from the plug, kicking a little.
function dangle(s, p, left, right) {
    [left, right].forEach((foot, i) => {
        const ahead = .02 + .03 * Math.sin(s.age * 9 + pi * i);
        foot.x += ahead * Math.sin(p.yaw);
        foot.z += ahead * Math.cos(p.yaw);
        foot.y = p.y + .012 + .02 * Math.max(0, Math.cos(s.age * 9 + pi * i));
    });
}

function lookAt(s, k, eye, p, active, t) {
    if (k.hold && k.hold !== "carry")
        return 0;
    if (k.kind === "greet" || k.kind === "peek" || k.kind === "hide"
            || s.age - s.joltAt < .6 || s.reaction === "wave")
        return clamp(wrap(facing(p, eye) - p.yaw), -.85, .85);
    if (k.kind === "window")
        return clamp(.7 * wrap(facing(p, eye) - p.yaw), -.6, .6) + .3 * Math.sin(s.age * 1.3);
    // Round her first, then at whoever watches.
    if (k.kind === "peep")
        return clamp(wrap(facing(p, eye) - p.yaw) + .6 * Math.sin(s.age * 1.7) * (1 - t * t), -.85, .85);
    if (k.kind === "sit" || k.kind === "look")
        return .43 * Math.sin(s.age * 2.3);
    if (k.kind === "turn")
        return clamp(wrap(k.to - p.yaw), -.57, .57);
    const lead = active ? wrap((s.queue[s.next + 1] || k).b.yaw - p.yaw) : 0;
    const gaze = k.kind === "notice" ? 1 : smooth((1 - t) * 4);
    return k.gaze * gaze + clamp(lead, -.52, .52) * active;
}

function watch(s, k, eye, dt) {
    s.exposed = bodySeen(k.a, eye) ? s.exposed + dt : 0;
    if (s.exposed > .5) {
        found(s);
    } else if (k.lean && !headOut(k.a, .5, k.lean, eye)) {
        // A turn of the camera can put even the farthest lean behind the car, or out of its picture.
        // Change sides before she sets off, or come out if she is already leaning.
        if (s.elapsed <= dt && headOut(k.a, .5, -k.lean, eye)) {
            k.lean = -k.lean;
        } else {
            clearPlan(s, s.current);
            s.elapsed = 0;
            still(s, .4, "notice", 0, {});
            s.after = answer;
        }
    }
}

// `doors` tells which side doors of the real car stand open, `barred` whether its top is
// closed to her, `lidOpen` how far the frunk's lid is up on the screen, `paneDown` how far the window
// she asked for is down, `real` where the home charger's cable really is, "in" the car or "out" of it, "" away from
// the charger.
function advance(s, dt, eye, freeRear, doors, barred, lidOpen, paneDown, real) {
    s.lidOpen = lidOpen;
    const at = s.queue[s.next];
    if (s.errand ? s.errand !== real || (s.age > s.fetchBy && !(at && at.charger)) : at && at.hold === "seat" && real !== "in")
        callOff(s);
    if (barred !== s.barred) {
        s.barred = barred;
        const k = s.queue[s.next];
        // A tap or the driver may have cleared the queue since the last step.
        if (barred && !s.aboard && (k ? k.top || inFrunk(k) : s.current.y > 0)) {
            if (s.current.y || (k && k.kind === "clamber"))
                strand(s);
            else
                turnBack(s);
        }
    }
    if (s.stranded)
        return frame(s, 0, eye);
    if (freeRear !== s.freeRear || doors.some((open, i) => open !== s.doors[i])) {
        s.freeRear = freeRear;
        s.doors = doors.slice();
        const k = s.queue[s.next];
        if (k && k.inside && !s.aboard && !s.wanted && doors[s.seat]) {
            // The window she is at went with it.
            hopOut(s);
        } else if (k && !s.aboard && !inDoorway(k) && !k.charger) {
            if (taken(s, s.current.x, s.current.z))
                restart(s, s.current);
            else if (s.queue.slice(s.next).some(k => !inDoorway(k) && !k.charger && taken(s, k.b.x, k.b.z)))
                turnBack(s);
        }
    }
    s.elapsed += dt;
    s.age += dt;
    if (s.age > s.blink + .14)
        s.blink = s.age + 1.63 + Math.random() * 3.26;
    while (true) {
        if (s.next >= s.queue.length) {
            const plan = s.aboard ? ride : s.after || (s.here.y ? wayDown(s) : s.wanted ? board : trip);
            clearPlan(s, s.here);
            if (astray(s))
                still(s, 1, "idle", 0, {});
            else
                plan(s, eye);
            continue;
        }
        const item = s.queue[s.next];
        if (item.room > lidOpen || (item.pane && paneDown < .95))
            s.elapsed = 0;
        else
            item.room = 0;
        // One that takes the lid along waits for it to be where the last step asked for it, and not where
        // this one would, which it cannot know: that would be a wait for ever.
        const asked = Math.max(0, s.elapsed - dt);
        if (item.ajar !== undefined && Math.abs(lidOpen - lidAt(item, asked / item.duration)) > .025)
            s.elapsed = asked;
        if (s.elapsed < item.duration)
            break;
        if (item.kind === "greet")
            s.reaction = "";
        s.elapsed -= item.duration;
        ++s.next;
    }
    const item = s.queue[s.next];
    if (item.kind === "hide" || item.kind === "peek")
        watch(s, item, eye, dt);
    s.byCharger = !!item.charger;
    if (item.seat)
        s.seat = item.seat;
    // The plug sits, in the car or in its holder; and once it is out of the car it waits there no more.
    if (item.hold === "seat" || (s.errand === "out" && item.kind === "inspect"))
        s.errand = "";
    if (!s.errand || (s.errand === "out" && item.hold === "carry"))
        s.waits = false;
    return frame(s, dt, eye);
}

// How far she leans back from the cable as she tugs at it, twice, the plug coming out at the second; and swings
// under the plug as she gives it a shove.
function leaning(k, t) {
    if (k.kind === "tug")
        return t < .45 ? -.17 * Math.sin(pi * t / .45) : -.36 * smooth((t - .5) / .4);
    if (k.kind === "shove")
        return t < .38 ? -.18 : t < .7 ? .13 : 0;
    if (k.kind === "heave")
        return t < .3 ? 0 : t < .8 ? -.1 : .12;
    return 0;
}

// How low she crouches: before a hop and after it, under the plug as it lands on her shoulder, and before she tosses
// it, once a little and once all the way.
function crouching(k, t, flown) {
    if (k.low)
        return k.low * (1 - smooth(t));
    if (k.kind === "clamber")
        return Math.sin(pi * Math.min(1, t / .16));
    if (k.kind === "catch")
        return .5 * Math.sin(pi * clamp((t - .66) / .34, 0, 1));
    if (k.kind === "heave")
        return t < .28 ? .4 * Math.sin(pi * t / .28) : t < .8 ? smooth((t - .28) / .3) : 1 - smooth((t - .8) / .2);
    if (k.kind !== "leap" || (k.b.hang && t > k.down))
        return 0;
    if (t > k.down)
        return Math.sin(pi * (t - k.down) / (1 - k.down));
    return k.a.sit || k.a.hang ? 0 : t < k.off ? smooth(t / k.off) : 1 - smooth(flown * (k.hold ? 2 : 5));
}

// How far each paw has hold, eased, and the rest of her.
function hold(s, k, t, dt) {
    if (!k.hold && !s.held[0] && !s.held[1] && !s.effort)
        return;
    const wants = {cable: [1, 1], catch: [t < .15 ? 1 : 0, 1], carry: [0, 1], raise: [t > .45 ? 1 : 0, 1], seat: [1, 1],
                   heave: [0, 1]}[k.hold] || [0, 0];
    const toward = (v, to) => clamp(v + clamp(to - v, -dt / .35, dt / .3), 0, 1);
    s.held = s.held.map((v, i) => toward(v, wants[i]));
    s.effort = toward(s.effort, k.hold && k.hold !== "carry" ? 1 : 0);
}

function frame(s, dt, eye) {
    const k = s.queue[s.next];
    const t = s.elapsed / k.duration;
    // Off from where she hangs just then, which swings.
    if (k.kind === "leap" && k.a.hang && k.tilt === undefined) {
        k.a = s.current;
        k.b.yaw = near(k.a.yaw, k.b.yaw);
        k.tilt = s.sway;
        s.sway = 0;
    }
    if (k.hold)
        s.sway += (leaning(k, t) - s.sway) * (1 - Math.exp(-dt * 11));
    else if (!k.a.hang)
        s.sway *= Math.exp(-dt * 8);
    const flown = k.kind === "leap" ? clamp((t - k.off) / (k.down - k.off), 0, 1) : 0;
    const f = k.kind === "leap" ? flown : k.kind === "slide" ? Math.pow(t, 1.8) : k.start ? t * t : k.stop ? 1 - (1 - t) * (1 - t) : t;
    const p = k.hold === "seat" ? hanging(s.cable, s.sway) : between(k.a, k.b, f);
    let tilt = s.sway;
    if (flown)
        p.y += 4 * k.peak * flown * (1 - flown);
    if (k.kind === "clamber") {
        let i = 1;
        while (t > k.way[i][0])
            ++i;
        const from = k.way[i - 1], to = k.way[i], part = smooth((t - from[0]) / (to[0] - from[0]));
        p.z = mix(from[1], to[1], part);
        p.y = mix(from[2], to[2], part);
        tilt = mix(from[3], to[3], part);
    } else if (k.kind === "leap") {
        tilt = k.tilt * (1 - smooth(flown * 2));
    } else if (k.top && p.y) {
        p.y = top(p.x, p.z);
    }
    const eased = smooth(t);
    const active = k.side ? (k.start ? eased : k.stop ? 1 - eased : 1) : 0;
    p.sit = mix(k.a.sit || 0, k.b.sit || 0, eased);
    const slope = k.top && k.kind !== "clamber" ? rise(p) : 0;
    const surface = k.top ? top(p.x, p.z) : inFrunk(k) && p.z < rim.z - .1 ? tumble[tumble.length - 1][2] : 0;
    if (slope && !flown)
        tilt = -slope * p.sit;
    p.sleep = mix(k.a.sleep || 0, k.b.sleep || 0, eased);
    p.lean = k.lean ? k.lean * smooth(s.elapsed / .4) * smooth((k.duration - s.elapsed) / .4)
                    : (k.a.lean || 0) * (1 - eased);
    p.crouch = mix(k.a.crouch || 0, k.b.crouch || 0, eased) * (k.lean ? 1 - Math.abs(p.lean) : 1);
    // Under a lid on its way down she is as low as it has her.
    p.duck = k.pressed ? clamp((.56 - s.lidOpen) / .36, 0, 1) : mix(k.a.duck || 0, k.b.duck || 0, eased);
    p.peep = mix(k.a.peep || 0, k.b.peep || 0, eased);
    p.pull = mix(k.a.pull || 0, k.b.pull || 0, eased);
    tilt += .22 * p.pull;
    p.over = mix(k.a.over || 0, k.b.over || 0, eased);
    // Up there she sinks a little on her arms now and then and pulls herself up again: no farther than they
    // reach with her paws on the edge.
    if (p.over && k.kind === "window")
        p.over -= .16 * p.over * Math.pow(Math.max(0, Math.sin(s.elapsed * 1.25 - .6)), 2) * smooth((k.duration - s.elapsed) * 2);
    if (p.over) {
        let i = 1;
        while (i < hoist.length - 1 && p.over > hoist[i][0])
            ++i;
        const from = hoist[i - 1], to = hoist[i], part = (p.over - from[0]) / (to[0] - from[0]);
        p.x = Math.sign(k.b.x) * mix(from[1], to[1], part);
        p.y = mix(from[2], to[2], part);
        tilt = mix(from[3], to[3], part);
    }
    p.ledge = mix(k.a.ledge || 0, k.b.ledge || 0, eased);
    tilt += .5 * p.ledge;
    if (k.kind === "sit" && !s.current.sit && k.b.sit)
        s.restAfter = s.age + 90;
    hold(s, k, t, dt);
    s.low = crouching(k, t, flown);
    s.current = p;
    const target = lookAt(s, k, eye, p, active, t);
    const quickest = 2.4 * dt;
    s.look += clamp((target - s.look) * (1 - Math.exp(-dt * 9)), -quickest, quickest);
    let left, right;
    if (k.side) {
        const moving = swing(s.queue, s.next, t);
        const other = t < k.flight ? swing(s.queue, s.next - 1, t + 1)
                    : t > 1 - k.flight ? swing(s.queue, s.next + 1, t - 1) : k.plant;
        left = k.side === 1 ? moving : other;
        right = k.side === 1 ? other : moving;
    } else {
        left = foot(p, 1);
        right = foot(p, -1);
        // In the air they are where she is, not on what she passes over.
        if (flown)
            left.y = right.y = p.y;
        if (p.hang)
            dangle(s, p, left, right);
    }
    const jolt = (s.age - s.joltAt) / .45;
    return {
        x: p.x,
        y: p.y,
        z: p.z,
        yaw: p.yaw,
        // How high what lies under her is, for her shadow; how steeply it rises ahead, and how far she
        // is tipped forward over her feet, in radians.
        ground: p.y >= surface - .05 ? surface : 0,
        slope: slope,
        tilt: tilt,
        // The door she needs open, -1 for none.
        door: k.door === undefined ? -1 : k.door,
        // How far she needs the frunk's lid open.
        lid: lidAt(k, t),
        // Whether she is on the back seat with the doors shut, how far she leans on the window's edge and how
        // far she is up on it by her paws, and whether she wants the window down.
        inside: !!k.inside,
        ledge: p.ledge,
        over: p.over,
        // How far out she reaches for the door.
        pull: p.pull,
        // What she has hold of at the charger: the cable, the plug as she catches, carries or raises it, or its
        // end in the car; how far each paw has, how far the rest of her is at it, and how high up the cable they are.
        hold: k.hold || "",
        held: s.held.map(smooth),
        effort: smooth(s.effort),
        hands: hands,
        window: !!k.window,
        // How far she looks up at it as it comes down on her.
        wary: k.pressed ? smooth((1 - s.lidOpen) * 5) * (1 - smooth(p.duck * 2.5)) : 0,
        // How much of a start she has room for: hardly any under the lid.
        headroom: inFrunk(k) ? Math.max(.1, smooth((s.lidOpen - .5) * 5)) : 1,
        // How far through the air of a hop she is, and how low she crouches for it and after it.
        flown: flown,
        squat: s.low,
        sit: p.sit,
        sleep: p.sleep,
        crouch: p.crouch,
        lean: p.lean,
        // How far she is down under the frunk's lid, and how far her face is up to its gap.
        duck: p.duck,
        peep: p.peep,
        jolt: jolt <= 1 ? jolt : -1,
        active: active,
        k: k,
        t: t,
        age: s.age,
        blink: Math.abs(s.age - s.blink),
        look: s.look,
        left: left,
        right: right
    };
}
