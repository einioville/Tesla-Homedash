/* How Nasu's body follows a frame of Wander.advance(): the turn of each bone and where her hips are.
 * Lengths are the plush skeleton's own, before its display scale; turns are quaternions in glTF
 * order (x, y, z, w), x to her left, y up and z ahead of her.
 */
.pragma library
.import "Wander.js" as Wander

var pi = Math.PI;
var standing = .13085;
// Seated, her bottom is on the floor and her hips behind her heels, which stay where she stood.
var seated = .0705;
var seatBehind = .085;
var shoulder = .28246;

// The upper body's bones in rig order, each with its turn at rest. A tip or paw is at rest in
// its ear's or arm's frame.
var rig = [
    { name: "chest" },
    { name: "head" },
    { name: "earL", rest: [-.0389165, -.140065, -.140065, .979413] },
    { name: "tipL", rest: [.000173503, -.0670936, -.0726978, .995095], on: 2 },
    { name: "earR", rest: [-.184245, .368565, .368565, .833291] },
    { name: "tipR", rest: [.105588, -.128133, -.0809619, .982791], on: 4 },
    { name: "armL", rest: [.922401, .269425, .269425, -.0632189] },
    { name: "pawL", rest: [-.141279, -.134542, .0657362, .978579], on: 6 },
    { name: "armR", rest: [.922401, -.269425, -.269425, -.0632189] },
    { name: "pawR", rest: [-.141279, .134542, -.0657362, .978579], on: 8 }
];

function product(a, b) {
    return [a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
            a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
            a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
            a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]];
}
function inverse(a) {
    return [-a[0], -a[1], -a[2], a[3]];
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
    const x = Wander.mix(a[0], sign * b[0], t), y = Wander.mix(a[1], sign * b[1], t);
    const z = Wander.mix(a[2], sign * b[2], t), w = Wander.mix(a[3], sign * b[3], t);
    const length = Math.sqrt(x * x + y * y + z * z + w * w);
    return [x / length, y / length, z / length, w / length];
}
function sample(keys, frame) {
    const f = Wander.clamp(frame, 0, keys.length - 1);
    const k = Math.floor(f);
    return blend(keys[k], keys[Math.min(keys.length - 1, k + 1)], f - k);
}

// A pose from degrees a bone, in her own directions whatever way the bone points: +x tips forward
// what points up and backward what hangs, +y turns to her left, +z tips to her right what points up.
function posed(degrees) {
    const spun = d => {
        const r = pi / 180;
        return product(yrot(d[1] * r), product(zrot(d[2] * r), xrot(d[0] * r)));
    };
    return rig.map(bone => {
        const d = degrees[bone.name];
        const q = d ? spun(d) : [0, 0, 0, 1];
        if (!bone.rest)
            return q;
        if (bone.on === undefined)
            return product(q, bone.rest);
        const parent = rig[bone.on].rest;
        return product(inverse(parent), product(q, product(parent, bone.rest)));
    });
}
// The pose `t` of the way from one to another, neither of them worked out where it does not show.
function toward(from, to, t) {
    if (t <= 0)
        return from();
    if (t >= 1)
        return to();
    const pose = to();
    return from().map((q, i) => blend(q, pose[i], t));
}

// Leaning forward, elbows bent, each arm against its own leg, the ears streaming behind.
function running(k, t) {
    const pump = -Math.cos(pi * t) * k.side;
    const bob = Math.cos(2 * pi * t);
    return posed({
        chest: [15 + 2 * bob, 7 * pump, 2.5 * pump],
        head: [-11 - 2.5 * bob, -5 * pump, -2 * pump],
        earL: [-34 + 9 * bob, 0, -5], tipL: [-24 + 15 * bob, 0, -4],
        earR: [-34 + 9 * bob, 0, 5], tipR: [-24 + 15 * bob, 0, 4],
        armL: [46 * pump - 12, 0, 17], pawL: [-46, 0, 0],
        armR: [-46 * pump - 12, 0, -17], pawR: [-46, 0, 0]
    });
}

// Against the car, her paws in her lap. `breath` is in and out, -1 to 1.
function seatedAwake(breath) {
    return posed({
        chest: [-8 + .8 * breath, 0, 0],
        head: [5 - .8 * breath, 0, 0],
        earL: [-2, 0, -2], earR: [-2, 0, 2],
        armL: [-26, 0, -3], pawL: [-14, 0, -12],
        armR: [-26, 0, 3], pawR: [-14, 0, 12]
    });
}

// Her chin on her chest and her ears down.
function asleep(breath) {
    return posed({
        chest: [-5 + 1.7 * breath, 0, 2],
        head: [25 - 1.2 * breath, 4, 9],
        earL: [6, 0, -24], tipL: [6, 0, -34],
        earR: [6, 0, 10], tipR: [6, 0, 30],
        armL: [-17, 0, 0], pawL: [-8, 0, -6],
        armR: [-17, 0, 0], pawR: [-8, 0, 6]
    });
}

// Making herself small behind the car, paws to her mouth, shaking with a giggle.
function hiding(clock) {
    const giggle = Math.sin(clock * 21) * Math.max(0, Math.sin(clock * 2.6));
    return posed({
        chest: [13 + 1.3 * giggle, 0, 0],
        head: [-3 + 1.6 * giggle, 0, 0],
        earL: [-16, 0, -9], tipL: [-14, 0, -12],
        earR: [-16, 0, 6], tipR: [-14, 0, 10],
        armL: [-112, -58, 0], pawL: [-30, -26, 0],
        armR: [-112, 58, 0], pawR: [-30, 26, 0]
    });
}

// Out past the corner, to her left for a `lean` of 1: the head stays nearly upright.
function leaning(lean) {
    return posed({
        chest: [7, 0, -36 * lean],
        head: [-4, 0, 22 * lean],
        earL: [4, 0, 9 * lean], tipL: [2, 0, 12 * lean],
        earR: [4, 0, 9 * lean], tipR: [2, 0, 12 * lean],
        armL: [lean > 0 ? -30 : -58, 0, lean > 0 ? 34 : -14], pawL: [-24, 0, 0],
        armR: [lean < 0 ? -30 : -58, 0, lean < 0 ? -34 : 14], pawR: [-24, 0, 0]
    });
}

// Down in the frunk, curled up with her ears back and her paws to her chin; for a `peep` of 1 she looks out,
// from where she sits. Her head turns by `look` about the upright, not about her bent back.
function ducking(peep, look) {
    const ears = Wander.mix(-128, -78, peep);
    const pose = posed({
        chest: [58, 0, 0],
        earL: [ears, 0, 10], tipL: [-20, 0, 0],
        earR: [ears, 0, -10], tipR: [-20, 0, 0],
        armL: [-104, -44, 0], pawL: [-30, -20, 0],
        armR: [-104, 44, 0], pawR: [-30, 20, 0]
    });
    pose[1] = product(inverse(pose[0]), product(yrot(look), xrot(Wander.mix(46, -6, peep) * pi / 180)));
    return pose;
}

// Up out of the frunk, pushing the lid.
function lifting() {
    return posed({
        chest: [-4, 0, 0],
        head: [-14, 0, 0],
        earL: [-10, 0, -4], tipL: [-8, 0, -4],
        earR: [-10, 0, 4], tipR: [-8, 0, 4],
        armL: [-162, 0, 14], pawL: [-6, 0, 0],
        armR: [-162, 0, -14], pawR: [-6, 0, 0]
    });
}

// Low before a hop and after it, her arms back.
function crouched() {
    return posed({
        chest: [27, 0, 0],
        head: [-20, 0, 0],
        earL: [-10, 0, -4], tipL: [-12, 0, -6],
        earR: [-10, 0, 4], tipR: [-12, 0, 6],
        armL: [42, 0, 14], pawL: [-16, 0, 0],
        armR: [42, 0, -14], pawR: [-16, 0, 0]
    });
}

// Through the air, `t` of the way: arms up, the ears down behind her as she rises and up as she falls.
function flying(t) {
    const stream = Wander.mix(-34, 16, Wander.smooth(t));
    return posed({
        chest: [6, 0, 0],
        head: [-8, 0, 0],
        earL: [stream, 0, -4], tipL: [1.3 * stream, 0, -4],
        earR: [stream, 0, 4], tipR: [1.3 * stream, 0, 4],
        armL: [-24, 0, 96], pawL: [-12, 0, 16],
        armR: [-24, 0, -96], pawR: [-12, 0, -16]
    });
}

// Up over the bonnet's edge, `t` of the way: her arms reach for it and hold on to it as she hangs there and
// pulls herself up, then push it down beside her.
function clambering(f, t) {
    const push = Wander.smooth((t - .68) / .14), strain = Math.sin(t * 40) * Wander.smooth((t - .3) * 8) * Wander.smooth((1 - t) * 5);
    const chest = Wander.mix(-6, 8, push);
    // From her shoulders to the edge ahead of her, from straight down and forward.
    const tipped = f.tilt + chest * pi / 180, high = shoulder * Wander.size;
    const ahead = f.z - high * Math.sin(tipped) - Wander.grip.z, below = f.y + high * Math.cos(tipped) - Wander.grip.y;
    const arms = Wander.mix(Wander.mix(-50, reachFor(ahead, below, tipped), Wander.smooth((t - .1) / .15)), -62, push);
    return posed({
        chest: [chest, 5 * strain, 4 * strain],
        head: [Wander.mix(-24, -38, push), -4 * strain, 0],
        earL: [-14, 0, -6], tipL: [-16, 0, -8],
        earR: [-14, 0, 6], tipR: [-16, 0, 8],
        armL: [arms, 0, Wander.mix(-6, 26, push)], pawL: [-12, 0, 0],
        armR: [arms, 0, Wander.mix(6, -26, push)], pawR: [-12, 0, 0]
    });
}

// How far her arms point forward of hanging, in degrees, for her paws to reach what is `ahead` of her shoulders
// and `below` them, with her back bent by `tipped`.
function reachFor(ahead, below, tipped) {
    return -(Math.atan2(ahead, below) + tipped) * 180 / pi;
}

// On the back seat with her paws on the window's edge; for an `over` of 1 she hangs from it by them, her head up
// over it, swaying a little, and for one of .5 she is on her toes.
function atWindow(f) {
    const chest = 6 * (1 - f.over), tipped = f.tilt + chest * pi / 180, high = shoulder * Wander.size;
    const ahead = Wander.cabin.edge[0] - Math.abs(f.x) - high * Math.sin(tipped);
    const below = f.y + high * Math.cos(tipped) - Wander.cabin.edge[1];
    const arms = Wander.mix(-50, reachFor(ahead, below, tipped), Wander.smooth(Math.max(f.ledge, f.over) * 3));
    const sway = 3.5 * f.over * Math.sin(f.age * 1.5), up = Wander.smooth(1.25 * f.over);
    return posed({
        chest: [chest, 0, sway],
        head: [-tipped * 150 / pi, 0, -1.4 * sway],
        // Back under the roof as she comes up.
        earL: [4 - 70 * up, 0, -3 - 9 * up], tipL: [2 - 18 * up, 0, -4],
        earR: [4 - 70 * up, 0, 3 + 9 * up], tipR: [2 - 18 * up, 0, 4],
        armL: [arms, 0, 10], pawL: [-14, 0, 0],
        armR: [arms, 0, -10], pawR: [-14, 0, 0]
    });
}

// At the charger's cable, her paws where grasp() puts them: looking up at the plug as she tugs, following it down
// on to her shoulder, and up at it again as she hangs from it; and up at its holder as she tosses it there.
function straining(f) {
    const catching = f.hold === "catch" ? Wander.smooth(f.t * 1.3) : 0;
    const flap = 60 * f.tilt;
    return posed({
        chest: [f.hold === "raise" || f.hold === "toss" ? -4 : 5, f.hold === "heave" ? -12 * f.squat : 0, 0],
        head: [f.hold === "seat" || f.hold === "heave" ? -20 : Wander.mix(-32, 2, catching), 0, 0],
        earL: [-14 + flap, 0, -6], tipL: [-14 + flap, 0, -6],
        earR: [-14 + flap, 0, 6], tipR: [-14 + flap, 0, 6],
        armL: [-120, 0, 10], pawL: [-16, 0, 0],
        armR: [-150, 0, -6]
    });
}

// The turn of a bone, brought the shortest way from `turn` to point along `to`.
function aim(turn, to) {
    const from = turned(turn, [0, 1, 0]);
    const x = from[1] * to[2] - from[2] * to[1], y = from[2] * to[0] - from[0] * to[2], z = from[0] * to[1] - from[1] * to[0];
    const w = 1 + from[0] * to[0] + from[1] * to[1] + from[2] * to[2], length = Math.hypot(x, y, z, w) || 1;
    return product([x / length, y / length, z / length, w / length], turn);
}

function turned(q, v) {
    return product(product(q, [v[0], v[1], v[2], 0]), inverse(q)).slice(0, 3);
}

// An arm, `side` 1 the left, bent at its elbow for the middle of its paw to be at a place by the car: the turns of
// its two bones. `back` is her chest's.
function grasp(f, hips, back, side, at) {
    const upper = .0710937, palm = .046;
    const root = product(yrot(f.yaw), xrot(f.tilt));
    const own = turned(inverse(root), [at[0] - f.x, at[1] - f.y, at[2] - f.z]).map(v => v / Wander.size);
    const joint = turned(back, [side * .08033, .09628, 0]);
    const to = turned(inverse(back), [own[0] - hips.x - joint[0], own[1] - hips.y - .0553303 - joint[1], own[2] - hips.z - joint[2]]);
    // Never quite straight, but slower and slower toward it: an elbow that straightens all the way snaps.
    const whole = upper + palm, soft = .2 * whole, length = Math.hypot(...to) || 1;
    const reach = length < whole - soft ? Math.max(.04, length) : whole - soft * Math.exp((whole - soft - length) / soft);
    const way = to.map(v => v / length);
    // Out to the side and down.
    const pole = [side * .6, -.8, 0], along = way[0] * pole[0] + way[1] * pole[1] + way[2] * pole[2];
    const out = pole.map((v, i) => v - along * way[i]), wide = Math.hypot(...out) || 1;
    const cos = (upper * upper + reach * reach - palm * palm) / (2 * upper * reach), sin = Math.sqrt(Math.max(0, 1 - cos * cos));
    const first = way.map((v, i) => v * cos + out[i] / wide * sin);
    const second = way.map((v, i) => (v * reach - first[i] * upper) / palm);
    const arm = rig[side > 0 ? 6 : 8].rest, paw = rig[side > 0 ? 7 : 9].rest;
    // From straight ahead of her, which nothing she holds is far from: the shortest way from where her arm hangs
    // flips as it goes up.
    const bone = aim(product(xrot(-pi / 2), arm), first);
    return [bone, product(inverse(bone), aim(product(bone, paw), second))];
}

// Both paws out to the door, to pull it shut.
function pulling() {
    return posed({
        chest: [12, 0, 0],
        head: [-16, 0, 0],
        earL: [-6, 0, -4], tipL: [-4, 0, -4],
        earR: [-6, 0, 4], tipR: [-4, 0, 4],
        armL: [-112, 0, 6], pawL: [-8, 0, 0],
        armR: [-112, 0, -6], pawR: [-8, 0, 0]
    });
}

// Down the car on her bottom, arms and ears flying.
function sliding(clock) {
    const flap = 7 * Math.sin(clock * 17);
    return posed({
        chest: [-15, 0, 0],
        head: [-4, 0, 0],
        earL: [-36 + flap, 0, -6], tipL: [-30 + 1.5 * flap, 0, -6],
        earR: [-36 - flap, 0, 6], tipR: [-30 - 1.5 * flap, 0, 6],
        armL: [-14, 0, 84 + flap], pawL: [0, 0, 12],
        armR: [-14, 0, -84 + flap], pawR: [0, 0, -12]
    });
}

// A paw up to the car, for the door to open.
function reaching(breath) {
    return posed({
        chest: [-4 + breath, 4, -3],
        head: [-13, 0, 3],
        earL: [-6, 0, -3], earR: [-6, 0, 3],
        armL: [-10, 0, 12],
        armR: [-134, 0, -8], pawR: [-8, 0, 0]
    });
}

// A tap makes her jump: ears up, arms out.
function startled() {
    return posed({
        chest: [-7, 0, 0],
        head: [-7, 0, 0],
        earL: [8, 0, 7], tipL: [6, 0, 6],
        earR: [8, 0, -27], tipR: [6, 0, -16],
        armL: [-18, 0, 58], pawL: [-10, 0, 10],
        armR: [-18, 0, -58], pawR: [-10, 0, -10]
    });
}

// Solve the two equal leg segments to the planted ankle. Counter-rotate
// the foot to preserve its heading while the hips turn above it.
function leg(f, p, side, hips, up) {
    const dx = p.x - f.x, dz = p.z - f.z;
    const x = (dx * Math.cos(f.yaw) - dz * Math.sin(f.yaw)) / Wander.size - side * Wander.hipOffset - hips.x;
    const z = (dx * Math.sin(f.yaw) + dz * Math.cos(f.yaw)) / Wander.size - hips.z + hips.kick * side;
    const run = f.k.kind === "run";
    const swing = p.air > 0 ? Math.pow(Math.sin(pi * p.air), run ? 1.2 : 1.85) : 0;
    const high = run ? .034 : f.k.kind === "walk" ? .025 : .013;
    // On her heels as she sits, which stand a little higher over the floor than her soles.
    // Never with the ankle over the hip, which would turn the leg right round.
    const y = Math.max(.02, hips.y - Wander.ankleHeight - swing * high - up - .013 * f.sit - (p.y - f.y) / Wander.size);
    const lean = Math.atan2(x, y);
    const pitch = pi - Math.atan2(z, Math.hypot(x, y));
    const bend = Math.acos(Wander.clamp(Math.sqrt(x * x + y * y + z * z) / Wander.legLength, 0, 1));
    const thigh = product(zrot(lean), xrot(pitch - bend));
    const shin = xrot(2 * bend);
    // Kicked up behind her in a run, the toes down.
    const toe = (run ? swing * .75 * Math.cos(pi * p.air) + .15 * swing : swing * .19 * Math.sin(2 * pi * p.air))
              - 1.06 * f.sit - f.slope * (1 - f.sit);
    const ankle = product(yrot(p.yaw - f.yaw), xrot(pi + Math.atan2(.325, .86) + toe));
    // The foot's turn at rest on its shin, from Plush.qml, where Qt writes w first.
    const bind = [.363408 * side, -.464843, .672596, -.44662 * side];
    const below = product(xrot(-pitch - bend), zrot(-lean));
    return [thigh, shin, product(below, product(ankle, bind))];
}

// The upper body as she stands, walks and waves: the five plush actions.
function acted(f, clips, gait) {
    const k = f.k, t = f.t;
    const phase = t + (k.side === 1 ? 1 : 0);
    const track = k.special ? clips[k.special] : clips.Walk;
    const at = k.special ? (k.index + t) * 12 : phase * 12;
    return rig.map((bone, i) => {
        const idle = sample(clips.Idle[i], (f.age * 30) % 120);
        return gait > 0 ? blend(idle, sample(track[i], at), gait) : idle;
    });
}

function animate(f, clips) {
    const k = f.k, t = f.t;
    const run = k.kind === "run";
    const gait = f.active * (k.kind === "turn" ? .42 : k.kind === "back" ? .55 : 1);
    const breath = Math.sin(f.age * 3.04);
    const glance = k.kind === "inspect" ? Wander.smooth(t * 4) * Wander.smooth((1 - t) * 4) : 0;
    // Quick to rise, but over two steps or three: in one, her arms would be up from nowhere.
    const jolt = f.jolt >= 0 ? f.headroom * Math.sin(pi * Math.pow(f.jolt, .8)) : 0;

    // The knees come up under her in the air.
    const aloft = Math.min(1, 1.6 * Math.sin(pi * f.flown));

    // Asleep she breathes slower, on a wave of its own: one wave slowing down would run through all the
    // breaths since she came as she falls asleep.
    const seatedPose = () => toward(() => seatedAwake(breath), () => asleep(Math.sin(f.age * 1.7)), f.sleep);
    const moving = () => toward(() => acted(f, clips, run ? 0 : gait), () => running(k, t), run ? f.active : 0);
    // At the window nothing of that shows, and it is not worked out.
    const held = Math.min(1, f.ledge * 3.4 + f.over * 8);
    let upper = held < 1 ? toward(moving, seatedPose, f.sit) : atWindow(f);
    upper = toward(() => upper, () => hiding(f.age), f.crouch);
    upper = toward(() => upper, () => leaning(Math.sign(f.lean)), Math.abs(f.lean));
    const at = k.kind === "greet" ? t : k.waved || 0;
    const wave = k.kind === "greet" || k.kind === "lower"
               ? Wander.smooth(at * 7) * Wander.smooth((1 - at) * 7) * (k.kind === "greet" ? 1 : 1 - Wander.smooth(t)) : 0;
    upper = toward(() => upper, () => atWindow(f), held < 1 ? held : 0);
    upper = toward(() => upper, pulling, f.pull);
    upper = toward(() => upper, () => straining(f), f.effort);
    if (wave) {
        // At the window with one paw, the other holding on, and only while it is up: on its way there it would
        // go through the door.
        const holding = upper, holds = f.ledge > 0 || f.over > 0, frame = holds ? 18 + 54 * at : 90 * at;
        upper = toward(() => upper, () => rig.map((bone, i) => holds && i < 8 ? holding[i] : sample(clips.Wave[i], frame)), wave);
    }
    if (k.kind === "clamber")
        upper = toward(() => upper, () => clambering(f, t), Wander.smooth(t * 6) * Wander.smooth((1 - t) * 6));
    if (k.kind === "slide" || (k.kind === "leap" && k.a.sit && k.top))
        upper = toward(() => upper, () => sliding(f.age), k.kind === "slide" ? Wander.smooth(t * 4) : 1 - Wander.smooth(t * 1.6));
    if (k.kind === "reach")
        upper = toward(() => upper, () => reaching(breath), Wander.smooth(t * 3) * Wander.smooth((1 - t) * 4));
    if (k.kind === "rise")
        upper = toward(() => upper, lifting, (k.a.duck || 0) * Wander.smooth((1 - t) * 2));
    upper = toward(() => upper, () => ducking(f.peep, f.look), f.duck);
    upper = toward(() => upper, crouched, f.squat);
    // With the plug in her paws they go up with it instead.
    upper = toward(() => upper, () => flying(f.flown), f.flown > 0 && f.flown < 1 && !f.hold ? aloft : 0);
    upper = toward(() => upper, startled, .8 * jolt);
    // Awake, she looks where Wander has her look.
    upper[1] = product(yrot(f.look * (1 - f.sleep) * (1 - f.duck)), product(xrot(-.31 * glance - .5 * f.wary - .046 * breath * (1 - f.sit)), upper[1]));
    // Bent over her knees on the way down and up, and into a slope she walks up.
    const stoop = Math.sin(pi * f.sit) * (k.kind === "leap" ? 0 : 1);
    upper[0] = product(xrot(.55 * stoop + .75 * f.slope * (1 - f.sit)), upper[0]);

    const peak = Math.sin(pi * t);
    const dip = Math.pow(Math.cos(pi * t), 2);
    const step = run ? .021 * dip - .0165 : .0013 - .008 * dip;
    const hips = {
        x: (k.side && !run ? -.00765 * k.side * peak : 0) + .034 * f.lean,
        y: Wander.mix(standing + Wander.mix(.0012 * breath, step, gait) - .021 * f.crouch - .042 * f.squat, seated, f.sit)
           - Wander.mix(.18, .11, f.peep) * f.duck,
        z: -seatBehind * f.sit - .135 * f.duck,
        // Her legs kick for a hold as she clambers up.
        kick: k.kind === "clamber" ? .05 * Math.sin(t * 38) * Wander.smooth((t - .2) * 8) * Wander.smooth((.92 - t) * 8) : 0
    };
    // Settle lower for a wide step: no foot on the floor is farther off than a leg is long. Ducked in the frunk
    // her feet are out of sight.
    for (const [p, side] of [[f.left, 1], [f.right, -1]]) {
        if (p.air > 0)
            continue;
        const dx = p.x - f.x, dz = p.z - f.z;
        const x = (dx * Math.cos(f.yaw) - dz * Math.sin(f.yaw)) / Wander.size - side * Wander.hipOffset - hips.x;
        const z = (dx * Math.sin(f.yaw) + dz * Math.cos(f.yaw)) / Wander.size - hips.z;
        hips.y = Math.min(hips.y, f.duck + Wander.ankleHeight + .013 * f.sit + (p.y - f.y) / Wander.size
                                  + Math.sqrt(Math.max(0, Wander.legLength * Wander.legLength - x * x - z * z)));
    }
    for (const [side, own] of [[1, 0], [-1, 1]]) {
        if (f.held[own] > 0 && f.grips) {
            const [arm, paw] = grasp(f, hips, upper[0], side, f.grips[own]), i = side > 0 ? 6 : 8;
            upper[i] = blend(upper[i], arm, f.held[own]);
            upper[i + 1] = blend(upper[i + 1], paw, f.held[own]);
        }
    }
    // The jump takes her feet along, unless she sits.
    const hop = .03 * jolt * (1 - f.sit);
    hips.y += hop + .012 * jolt * f.sit;
    return {
        upper: upper,
        hips: hips,
        eye: Math.min(.15 + .85 * Wander.smooth((f.blink - .024) / .078), 1 - .85 * Wander.smooth(f.sleep * 2)),
        left: leg(f, f.left, 1, hips, hop + .036 * aloft * (1 - f.sit)),
        right: leg(f, f.right, -1, hips, hop + .036 * aloft * (1 - f.sit))
    };
}
