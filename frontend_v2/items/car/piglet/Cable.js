/* The home charger's cable while Nasu has it: where its plug is, what her paws hold and how the cable
 * hangs from it and drags over the floor after her, as the model's own clip carries the plug through the
 * air. Places are in metres from the centre of the car, up from the floor and +Z forward; turns are
 * quaternions (x, y, z, w), as in Body.js.
 */
.pragma library
.import "Wander.js" as Wander
.import "Body.js" as Body

var links = 30;
var step = 1 / 60;
var floor = .01;
// Over her right shoulder, pointing ahead of her: the plug's mouth from her feet, and where on the plug her
// paw holds it, from its mouth.
var shouldered = [-.135, .44, .2];
var held = [.015, -.07, .12];
// How far each paw is to its side of what both hold.
var aside = .022;
// Seconds to come to rest in the model's own pose, once the plug sits or as it goes on by itself.
var settling = 1.2;

function plus(a, b, t) {
    return [a[0] + b[0] * t, a[1] + b[1] * t, a[2] + b[2] * t];
}
function between(a, b, t) {
    return [Wander.mix(a[0], b[0], t), Wander.mix(a[1], b[1], t), Wander.mix(a[2], b[2], t)];
}
function gap(a, b) {
    return Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
}

// The cable from two poses of the model, its plug in the holder and in the car: `joints`, the place of each
// joint from the charger to the plug, `turns`, theirs, and the plug's `place` and `turn`. `begin` is the one of
// them she comes to.
function create(rest, end, begin) {
    const along = [0];
    for (let i = 1; i < rest.joints.length; ++i)
        along.push(along[i - 1] + gap(rest.joints[i - 1], rest.joints[i]));
    const whole = along[along.length - 1];
    const last = rest.joints[rest.joints.length - 1];
    const cable = {
        rest: rest,
        end: end,
        begin: begin,
        // Where each joint is among the links.
        at: along.map(d => d / whole * links),
        // The links' places, each axis a list of its own, and where they were a step ago: moved in place, as
        // Qt's engine took five times as long with a new place for a link at every pull (reach()).
        x: [],
        y: [],
        z: [],
        beforeX: [],
        beforeY: [],
        beforeZ: [],
        lengths: [],
        // The cable's end and the way it leaves there, from the plug's mouth.
        tail: Body.turned(Body.inverse(rest.plug.turn), plus(last, rest.plug.place, -1)),
        leaves: Body.turned(Body.inverse(rest.plug.turn), plus(rest.joints[rest.joints.length - 4], last, -1)),
        // The plug's place and turn by her as she hangs from it in the car.
        above: null,
        owed: 0,
        // Whether she has had it, whether the plug is out of its holder, and where it was as she let go.
        taken: false,
        out: false,
        goal: null,
        done: false,
        // Where the plug was at the last step before she tossed it, and whether she has.
        thrown: null,
        tossed: false,
        // What her paws hold, by the car and by her, and how they last had the cable.
        grips: null,
        near: null,
        had: null,
        plug: begin.plug,
        from: begin.plug,
        gone: 0,
        joints: begin.joints,
        turns: begin.turns
    };
    link(cable);
    for (let i = 1; i <= links; ++i)
        cable.lengths.push(Math.hypot(cable.x[i] - cable.x[i - 1], cable.y[i] - cable.y[i - 1], cable.z[i] - cable.z[i - 1]));
    const up = Wander.hanging(cable, 0), back = Body.yrot(-up.yaw);
    cable.above = {
        place: Body.turned(back, plus(end.plug.place, [up.x, up.y, up.z], -1)),
        turn: Body.product(back, end.plug.turn)
    };
    // How each joint's frame has turned along the cable at rest, which every other pose is told from.
    cable.base = frames(rest.joints).map((q, i) => Body.product(Body.inverse(q), rest.turns[i]));
    return cable;
}

// Puts the links where the cable is shown, at a standstill.
function link(cable) {
    let j = 1;
    for (let i = 0; i <= links; ++i) {
        while (j < cable.at.length - 1 && cable.at[j] < i)
            ++j;
        const t = (i - cable.at[j - 1]) / (cable.at[j] - cable.at[j - 1]);
        const p = between(cable.joints[j - 1], cable.joints[j], t);
        cable.x[i] = cable.beforeX[i] = p[0];
        cable.y[i] = cable.beforeY[i] = p[1];
        cable.z[i] = cable.beforeZ[i] = p[2];
    }
}

// A frame carried along a line of places without twisting about it.
function frames(places) {
    const n = places.length - 1, found = [];
    let x = 0, y = -1, z = 0, q = [0, 0, 0, 1];
    for (let i = 0; i <= n; ++i) {
        const a = places[Math.max(0, i - 1)], b = places[Math.min(n, i + 1)], long = gap(a, b) || 1;
        const u = (b[0] - a[0]) / long, v = (b[1] - a[1]) / long, w = (b[2] - a[2]) / long;
        const cx = y * w - z * v, cy = z * u - x * w, cz = x * v - y * u, cw = 1 + x * u + y * v + z * w;
        const length = Math.hypot(cx, cy, cz, cw);
        if (length > 1e-6)
            q = Body.product([cx / length, cy / length, cz / length, cw / length], q);
        x = u;
        y = v;
        z = w;
        found.push(q);
    }
    return found;
}

// The plug on her shoulder, or on its way up from there to where she hangs from it.
function carried(cable, f) {
    const root = Body.product(Body.yrot(f.yaw), Body.xrot(f.tilt)), ahead = Body.yrot(Math.PI);
    // Down with her as she catches it, and with each step.
    const low = .036 * f.squat + .008 * f.active * Math.pow(Math.cos(Math.PI * f.t), 2);
    const up = f.hold === "raise" ? Wander.smooth(f.flown / .75) : 0;
    return {
        place: plus([f.x, f.y - low, f.z], Body.turned(root, between(shouldered, cable.above.place, up)), 1),
        turn: Body.product(root, Body.blend(ahead, cable.above.turn, up))
    };
}

// Where the plug is at a moment of hers, by what she has hold of (Wander's `hold`).
function plugOf(cable, f) {
    if (f.hold === "cable")
        return cable.begin.plug;
    const own = carried(cable, f);
    if (f.hold === "carry" || f.hold === "raise")
        return own;
    if (f.hold === "catch") {
        // Out of its holder or the car, the way its end points, and down, ever faster, on to her shoulder.
        const from = cable.begin.plug, t = Wander.clamp((f.t - .1) / .62, 0, 1), over = Wander.smooth(t);
        const p = between(from.place, own.place, over);
        p[1] = Wander.mix(from.place[1], own.place[1], t * t);
        const back = Body.turned(from.turn, [0, 0, .18 * Math.sin(Math.PI * Math.min(1, t * 1.2)) * (1 - t)]);
        return {place: plus(p, [back[0], 0, back[2]], 1), turn: Body.blend(from.turn, own.turn, over)};
    }
    if (f.hold === "heave") {
        // Up with her arm as she springs.
        const up = Wander.smooth((f.t - .8) / .2);
        return {place: plus(own.place, Body.turned(Body.yrot(f.yaw), [0, .05, .03]), up), turn: own.turn};
    }
    if (f.hold === "toss") {
        // As high as it gets by the holder, so that it goes in level, and before it by then.
        const from = cable.thrown, to = cable.rest.plug, t = Wander.clamp(f.t / .8, 0, 1);
        return {
            place: [Wander.mix(from.place[0], to.place[0], Wander.smooth(t / .85)),
                    Wander.mix(from.place[1], to.place[1], 1 - (1 - t) * (1 - t)),
                    Wander.mix(from.place[2], to.place[2], t * t)],
            turn: Body.blend(from.turn, to.turn, Wander.smooth(t))
        };
    }
    return cable.end.plug;
}

// What each of her paws holds, the left first.
function gripsOf(cable, f) {
    const left = [Math.cos(f.yaw), 0, -Math.sin(f.yaw)];
    const both = at => [plus(at, left, aside), plus(at, left, -aside)];
    if (f.hold === "cable") {
        // Drawn toward her as she leans back.
        const pull = -Wander.shoulders * Math.sin(f.tilt);
        const at = f.hands.map(y => {
            const c = Wander.cableAt(cable, y);
            return [c.x - pull * Math.sin(f.yaw), y - .25 * pull, c.z - pull * Math.cos(f.yaw)];
        });
        return [plus(at[0], left, aside), plus(at[1], left, -aside)];
    }
    const plug = cable.plug, on = place => plus(plug.place, Body.turned(plug.turn, place), 1);
    if (f.hold === "raise") {
        const over = Wander.smooth(f.flown / .75), ends = both(on(cable.tail));
        return [ends[0], between(on(held), ends[1], over)];
    }
    if (f.hold === "seat")
        return both(on(cable.tail));
    const own = carried(cable, f), waits = plus(own.place, Body.turned(own.turn, held), 1);
    if (f.hold === "heave" || f.hold === "toss")
        return f.hold === "toss" ? cable.grips : [waits, on(held)];
    if (f.hold !== "catch")
        return [waits, waits];
    // From where they had the cable by her, her left paw lets go and her right goes to wait by her shoulder for
    // the plug, round before her.
    const over = Wander.smooth(f.t * 2.2), root = Body.product(Body.yrot(f.yaw), Body.xrot(f.tilt));
    const from = cable.had.map(p => plus([f.x, f.y, f.z], Body.turned(root, p), 1));
    const ahead = Body.turned(root, [0, 0, .06 * Math.sin(Math.PI * over)]);
    return [from[0], plus(between(from[1], waits, over), ahead, 1)];
}

// A step of `seconds` with her at frame `f`, which is given what her paws hold; `cableIn` tells whether the
// real cable is in the car. Returns whether the cable is hers, and not the model's.
function advance(cable, seconds, f, cableIn) {
    const root = Body.product(Body.yrot(f.yaw), Body.xrot(f.tilt));
    if (f.hold) {
        cable.plug = plugOf(cable, f);
        cable.tossed = f.hold === "toss";
        if (!cable.tossed)
            cable.thrown = cable.plug;
        cable.out = cable.out || f.hold !== "cable";
        cable.grips = gripsOf(cable, f);
        const back = Body.inverse(root);
        cable.near = cable.grips.map(p => Body.turned(back, plus(p, [f.x, f.y, f.z], -1)));
        if (f.hold === "cable")
            cable.had = cable.near;
    } else if (cable.near) {
        // Letting go, her paws leave it from where they are by her.
        cable.grips = cable.near.map(p => plus([f.x, f.y, f.z], Body.turned(root, p), 1));
    }
    f.grips = cable.grips;
    if (cable.done || (!cable.taken && !f.hold))
        return false;
    cable.taken = true;
    if (f.hold === "cable") {
        draw(cable, f);
        return true;
    }
    // Once the plug sits, or she let go of it, it goes on to where the real one is.
    if (!f.hold || f.hold === "seat") {
        const goal = !cable.out ? cable.begin : cableIn ? cable.end : cable.rest;
        if (goal !== cable.goal)
            release(cable, goal);
        cable.gone = Math.min(1, cable.gone + seconds / settling);
        const t = Wander.smooth(cable.gone), to = goal.plug, far = gap(cable.from.place, to.place);
        cable.plug = {place: between(cable.from.place, to.place, t), turn: Body.blend(cable.from.turn, to.turn, t)};
        // Round the car's corner.
        cable.plug.place[0] += .3 * Math.min(1, far) * Math.sin(Math.PI * t);
    }
    // As many steps of its own as fit, so it hangs alike on a slow machine and a quick one.
    cable.owed = Math.min(cable.owed + seconds, 6 * step);
    for (; cable.owed >= step; cable.owed -= step)
        swing(cable);
    shape(cable);
    cable.done = cable.gone === 1;
    return !cable.done;
}

// On from where the plug and the cable are to one of the model's two poses.
function release(cable, goal) {
    // Turned round on its way, from the cable as it is shown.
    if (cable.goal)
        link(cable);
    cable.goal = goal;
    cable.from = cable.plug;
    cable.gone = 0;
}

// The hanging cable with her paws on it, bent toward her as she pulls. Its links keep its shape until the plug
// comes loose: the real one is stiff, and stands in curves that they would sink out of.
function draw(cable, f) {
    const at = Wander.cableAt(cable, f.hands[0]), paw = cable.grips[0];
    const x = paw[0] - aside * Math.cos(f.yaw) - at.x, z = paw[2] + aside * Math.sin(f.yaw) - at.z;
    const top = cable.begin.joints[cable.begin.joints.length - 1][1];
    cable.joints = cable.begin.joints.map((p, i) => {
        if (i < cable.at.length / 2)
            return p;
        const share = Wander.smooth(Math.min(p[1] / f.hands[0], (top - p[1]) / (top - f.hands[0])));
        return [p[0] + x * share, p[1], p[2] + z * share];
    });
    turn(cable);
    link(cable);
}

// One step of the cable's fall, its two ends held.
function swing(cable) {
    const {x, y, z, beforeX, beforeY, beforeZ, lengths} = cable, n = links;
    // On the floor it drags; and thrown up after the plug it would whip about, as it weighs nothing here.
    const air = cable.tossed ? .88 : .985, fall = 9.8 * step * step;
    for (let i = 2; i < n - 1; ++i) {
        const px = x[i], py = y[i], pz = z[i], keep = py <= floor + .004 ? .55 : air;
        x[i] = px + (px - beforeX[i]) * keep;
        y[i] = Math.max(floor, py + (py - beforeY[i]) * air - fall);
        z[i] = pz + (pz - beforeZ[i]) * keep;
        beforeX[i] = px;
        beforeY[i] = py;
        beforeZ[i] = pz;
    }
    const tail = plus(cable.plug.place, Body.turned(cable.plug.turn, cable.tail), 1);
    const off = Body.turned(cable.plug.turn, cable.leaves);
    const before = plus(tail, off, lengths[n - 1] / (Math.hypot(off[0], off[1], off[2]) || 1));
    [x[n], y[n], z[n]] = tail;
    [x[n - 1], y[n - 1], z[n - 1]] = before;
    for (let round = 0; round < 12; ++round) {
        reach(cable, 1, 1, 1);
        // It is stiff, and does not fold.
        reach(cable, 2, .86, .3);
    }
}

// Brings each two links `span` apart to the length of the cable between them, or for a `span` of 2 only as far from
// each other as `part` of it: by `share` of the way, the two links at either end staying put.
function reach(cable, span, part, share) {
    // Names of its own for what every link asks for: Qt's engine looks up those outside anew each time.
    const x = cable.x, y = cable.y, z = cable.z, lengths = cable.lengths, last = links - 1, low = floor;
    for (let i = 1; i <= last - span; ++i) {
        const j = i + span, length = span === 1 ? lengths[i] : part * (lengths[i] + lengths[i + 1]);
        const dx = x[j] - x[i], dy = y[j] - y[i], dz = z[j] - z[i], far = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1e-6;
        if (span === 2 && far >= length)
            continue;
        const free = i > 1, loose = j < last, by = share * (far - length) / far / (free && loose ? 2 : 1);
        if (free) {
            const up = y[i] + dy * by;
            x[i] += dx * by;
            y[i] = up > low ? up : low;
            z[i] += dz * by;
        }
        if (loose) {
            const up = y[j] - dy * by;
            x[j] -= dx * by;
            y[j] = up > low ? up : low;
            z[j] -= dz * by;
        }
    }
}

// The model's joints along the links, and into one of its own poses as it comes to rest.
function shape(cable) {
    const {x, y, z} = cable, rests = Wander.smooth(cable.gone);
    cable.joints = cable.at.map((at, i) => {
        const j = Math.min(links - 1, Math.floor(at)), h = Math.max(0, j - 1), k = j + 1, l = Math.min(links, j + 2);
        // A smooth line through the links (Catmull-Rom): how much of each of the four round the joint.
        const t = at - j, t2 = t * t, t3 = t2 * t;
        const a = t2 - .5 * (t + t3), b = 1 - 2.5 * t2 + 1.5 * t3, c = .5 * t + 2 * t2 - 1.5 * t3, d = .5 * (t3 - t2);
        const p = [a * x[h] + b * x[j] + c * x[k] + d * x[l], a * y[h] + b * y[j] + c * y[k] + d * y[l],
                   a * z[h] + b * z[j] + c * z[k] + d * z[l]];
        return cable.goal ? between(p, cable.goal.joints[i], rests) : p;
    });
    turn(cable);
}

function turn(cable) {
    cable.turns = frames(cable.joints).map((q, i) => Body.product(q, cable.base[i]));
}
