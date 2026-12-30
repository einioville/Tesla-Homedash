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
var reactions = ["wave", "hide"];
// Four steps, the two end ones half steps, fit between here and the seat.
var door = 1.386;
var rearLimit = -1.29;
// Half the car's height, where the camera looks.
var middle = .725;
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

function start() {
    return place(1.70 + Math.random() * .32, .06 + Math.random() * 1.08, .08);
}

function create() {
    const here = start();
    return {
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
        exposed: 0,
        recent: [],
        look: 0
    };
}

function clearance(x, z) {
    return Math.hypot(Math.max(0, Math.abs(x) - 1.04), Math.max(0, Math.abs(z) - 2.36));
}

// Keep a margin for the outstretched paw. Leave the rear quarter free for
// the home charger, its cable or a raised lid. Keep clear of the card corners.
function room(x, z, freeRear, margin) {
    return (freeRear || z > rearLimit) && Math.abs(x) < 2.64
        && x * x + z * z < 3.17 * 3.17 && clearance(x, z) > margin;
}

function allowed(x, z, freeRear) {
    return room(x, z, freeRear, .342);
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
        if (!room(x, z, s.freeRear, .356))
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

function foot(p, side) {
    const f = place(p.x + side * stance * Math.cos(p.yaw), p.z - side * stance * Math.sin(p.yaw), p.yaw);
    f.air = 0;
    return f;
}

function still(s, seconds, kind, focus, pose) {
    const end = pose ? place(s.here.x, s.here.z, s.here.yaw) : s.here;
    if (pose) {
        end.sit = pose.sit || 0;
        end.sleep = pose.sleep || 0;
        end.crouch = pose.crouch || 0;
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
        path.push(place(s.here.x, s.here.z, s.here.yaw + delta * t));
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

function route(s, goal) {
    const start = along(s.here), r = clearance(s.here.x, s.here.z);
    const finish = clearance(goal.x, goal.z);
    let distance = along(goal) - start;
    if (s.freeRear && Math.abs(distance) > halfLap)
        distance -= Math.sign(distance) * 2 * halfLap;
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
        if (!allowed(p.x, p.z, s.freeRear))
            return null;
        path.push(p);
    }
    for (let i = 0; i <= n; ++i) {
        const a = path[Math.max(0, i - 2)], b = path[Math.min(n, i + 2)];
        path[i].yaw = Math.atan2(b.x - a.x, b.z - a.z);
    }
    return path;
}

function travel(s, path, kind) {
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
    steps(s, points, kind, run ? .2 : .34 + Math.random() * .091);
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

function rise(s) {
    still(s, .9, "sit", 0, {});
    straight(s, door, "walk");
}

function nap(s) {
    still(s, 2.5, "sleep", 0, {sit: 1, sleep: 1});
    still(s, 12 + 18 * Math.random(), "sleep");
    still(s, .7, "sleep", 0, {sit: 1});
    still(s, 1 + Math.random(), "sit");
    rise(s);
}

function rest(s, eye) {
    if (s.age < s.restAfter || Math.abs(eye.x) < door || Math.random() >= 1 / 3)
        return false;
    const side = Math.sign(eye.x);
    const z = -1 + Math.random() * 2;
    const p = place(side * door, z > .3 ? z + .6 : z, side * pi / 2);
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
    if (eye.x * Math.sign(s.here.x) < door)
        return;
    straight(s, 1.08, "back");
    still(s, .9, "sit", 0, {sit: 1});
    still(s, 2 + 2 * Math.random(), "sit");
    nap(s);
}

function greet(s, eye) {
    if (!s.here.sit)
        turnTo(s, facing(s.here, eye));
    still(s, 3, "greet");
    s.lastWave = s.age;
}

function trip(s, eye) {
    if (rest(s, eye)) {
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
    return seen(p.x, .3, p.z, eye) && seen(p.x, .5, p.z, eye) && inView(p.x, .35, p.z, .3, eye);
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
}

// Her way is closed ahead: she stops at the end of her step, and does what she was at another way.
function turnBack(s) {
    const k = s.queue[s.next];
    if (k.side) {
        closeStep(s, k);
    } else {
        clearPlan(s, s.current);
        s.elapsed = 0;
        still(s, .4, "notice", 0, {});
    }
    s.after = s.reaction === "hide" ? hide : s.reaction ? answer : null;
}

function astray(s) {
    return !s.freeRear && s.current.z <= rearLimit;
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

function call(s, eye) {
    if (astray(s))
        return;
    const k = s.queue[s.next];
    if (s.reaction) {
        if (k && (k.kind === "hide" || k.kind === "peek"))
            found(s);
        return;
    }
    const choices = reactions.filter(r => r !== s.lastReaction);
    s.reaction = choices[Math.floor(Math.random() * choices.length)];
    s.lastReaction = s.reaction;
    s.joltAt = s.age;
    // Waving of her own accord already, she waves it out, which is the answer or comes before it.
    if (k && k.kind === "greet") {
        if (s.reaction === "hide")
            s.after = hide;
        return;
    }
    if (k && k.side) {
        closeStep(s, k);
    } else {
        clearPlan(s, s.current);
        s.elapsed = 0;
    }
    if (k && (k.kind === "sit" || k.kind === "sleep")) {
        if (s.reaction === "wave") {
            still(s, Math.max(.32, .9 * (1 - s.here.sit)), "sit", 0, {sit: 1});
            greet(s, eye);
            s.after = nap;
            return;
        }
        if (s.here.sleep)
            still(s, .32, "sit", 0, {sit: 1});
        rise(s);
    } else if (!allowed(s.here.x, s.here.z, s.freeRear)) {
        straight(s, door, "walk");
    }
    // The view and the way round the rear can both change while she gets up.
    s.after = s.reaction === "hide" ? hide : answer;
}

function lookAt(s, k, eye, p, active, t) {
    if (k.kind === "greet" || k.kind === "peek" || k.kind === "hide"
            || s.age - s.joltAt < .6 || s.reaction === "wave")
        return clamp(wrap(facing(p, eye) - p.yaw), -.85, .85);
    if (k.kind === "sit")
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

function advance(s, dt, eye, freeRear) {
    if (s.freeRear && !freeRear) {
        if (s.current.z <= rearLimit)
            restart(s, s.current);
        else if (s.queue.slice(s.next).some(k => k.b.z <= rearLimit))
            turnBack(s);
    }
    s.freeRear = freeRear;
    s.elapsed += dt;
    s.age += dt;
    if (s.age > s.blink + .14)
        s.blink = s.age + 1.63 + Math.random() * 3.26;
    while (true) {
        if (s.next >= s.queue.length) {
            const plan = s.after || trip;
            clearPlan(s, s.here);
            if (astray(s))
                still(s, 1, "idle", 0, {});
            else
                plan(s, eye);
            continue;
        }
        const item = s.queue[s.next];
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
    return frame(s, dt, eye);
}

function frame(s, dt, eye) {
    const k = s.queue[s.next];
    const t = s.elapsed / k.duration;
    const f = k.start ? t * t : k.stop ? 1 - (1 - t) * (1 - t) : t;
    const p = between(k.a, k.b, f);
    const eased = smooth(t);
    const active = k.side ? (k.start ? eased : k.stop ? 1 - eased : 1) : 0;
    p.sit = mix(k.a.sit || 0, k.b.sit || 0, eased);
    p.sleep = mix(k.a.sleep || 0, k.b.sleep || 0, eased);
    p.lean = k.lean ? k.lean * smooth(s.elapsed / .4) * smooth((k.duration - s.elapsed) / .4)
                    : (k.a.lean || 0) * (1 - eased);
    p.crouch = mix(k.a.crouch || 0, k.b.crouch || 0, eased) * (k.lean ? 1 - Math.abs(p.lean) : 1);
    if (k.kind === "sit" && !s.current.sit && k.b.sit)
        s.restAfter = s.age + 90;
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
    }
    const jolt = (s.age - s.joltAt) / .45;
    return {
        x: p.x,
        z: p.z,
        yaw: p.yaw,
        sit: p.sit,
        sleep: p.sleep,
        crouch: p.crouch,
        lean: p.lean,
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
