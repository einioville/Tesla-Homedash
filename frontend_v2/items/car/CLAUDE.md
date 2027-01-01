# `items/car/` — the car in 3D on the dashboard

`CarCard.qml` is the dashboard's card (the right of the top row, where the map ends) holding the
car, turned under the finger: its gestures and timings are in its header. It is the first page of a
`PagedCard` (`../util/CLAUDE.md`, *PagedCard*), the grid's phases the second: the height of the
bottom stats (`footerHeight`) is the card's swipe strip, and the car's handlers stop above it. `CarView.qml` is the
scene: the car and its studio, the framing, the turntable, the floor's reflection, the road it
drives on, the weather round it (`CarWeather.qml`, `WeatherEffects.qml`) and, at home, the
charger beside it (*The home charger*). `CarCallouts.qml` is
the controls over it, each a `CarCallout.qml`. `BatteryBar.qml` is the bar at the top of the card.

## Nasu on the floor

The plush that wanders round the car while it is parked (`piglet/`). Only her mesh and maps are
bundled; the car and the charger stay outside git.

- **She has a scene of her own (`visitorStage`), in two views of her own**: herself, and her
  reflection, which `carreflection.frag` lays with the car's, the nearer over the farther. Every view
  that imports a scene is redrawn whenever anything in it changes, so in the car's `stage` each of
  her steps drew the car and its reflection again: 400 draw calls and 880 000 vertices
  a step, against 4 and 48 000. On the software renderer (`llvmpipe`, 4 threads) a step took 79 ms,
  against 15.
- **She steps 30 times a second**, the user's choice over the 20 of the dashboard's other stepped motion, and
  what runs with her on the shared clock goes at her pace (`MotionTimer`). Measured on the Pi, the whole
  dashboard with fed telemetry: walking she takes 27 % of the GPU and 45 % of a core in the render thread (17 %
  and 28 % at 20), in rain with the mask up 32 % and 61 %, at 30 pictures a second in both, the longest wait 124 ms. What draws the car at
  each step gets fewer: the charger errand 22 to 24 a second in rain.
- **Her views are only as large as she needs** (`VisitorView`, `visitorPart()`): a square of whole
  pixels cut out of the whole view's picture, moved with her, by a `FrustumCamera` that sees that part of
  what the car's camera does, so every pixel is the one a view of the whole card would have. As such a
  view, with its antialiasing, she filled and copied 4 samples for each of the card's 288 000 pixels at
  each step, hers or the car's turn's: as many as the car, for a plush 40 to 80 px tall. The square's
  side is for her nearest to the camera, in steps of 32 px, as a new size makes the textures anew.
- **Her view goes over the car's or under it** (`visitorInFront`), as no depth is shared: over it where
  she is beyond one of the car's sides and the camera is beyond the same one. That holds as
  `Wander.js` keeps her clear of the car.
- **In a doorway or the frunk, on top of the car, or with a side door open, a mask lets it hide part of
  her** (`maskFrame`, `visitorMasked`): the car again in her own scene, unseen, writing only its depth and a transparent
  nothing (`resources/car/mask.frag`), so what is nearer than she is cuts her off, in the floor's
  reflection too. Her view then lies over the car's. Its windows only dim her (`maskglass.frag`), as the
  smoked glass does the seats. The doors of both swing on the same animations.
  - **It is a model of its own, `mask/CarMask.qml` in the car's folder**, one mesh for each part that
    moves, made by the import (`scripts/make-car-mask.py`). The car's own meshes would take some ninety
    draw calls a view, as its body has a subset for every material. Drawn only while something can stand
    before her, which is a fifth of the time the car is parked: she climbs it or sits in it that often.
    Hidden, it does not follow the doors and lids, as each step of one would draw her views again.
  - **It is drawn whole, its levels of detail off** (`levelOfDetailBias: 0`): a `FrustumCamera`, as her
    views have, takes every model at its coarsest level, whatever the bias. The lid was then a few large
    polygons, and she showed past its real edge. That makes up to 97 000 triangles a view while it shows,
    which adds about half to the GPU's binning, and the Pi still holds her 30 steps.
  - **Behind shut glass she has no reflection** (`visitorBehindGlass`), which is where she waits longest: it does
    not show, and without it the mask is drawn in one view.
  - Without it, or if it does not load, she keeps to the floor and fades out while a side door is open.
- **The floor's pool and snow are a view of their own under both**, or they would be drawn over her behind
  the car. It has no studio (`Scenery`), as nothing in it is lit: the studio turns with the car, and would
  have it drawn again at every step of a turn.
- **She fades in and out** (`visitorShown`): in once parked and out on leaving Park, which then unloads
  her. When the floor closes round her, the rear for the charger, a cable or the trunk (`freeRear`), or
  where a side door opens and swings, she is `astray`: she fades out and comes back beside the car.
- **She rides along** (`visitorRides`), if there is a mask, always in the back, the user's choice: one that
  got out of the driver's seat and in behind it looked wrong. As someone sits down in the driver's seat she
  runs to the nearer back door and climbs in, and is seen at a window until the car leaves Park
  (`Wander.ride()`): the one on the side the card shows, over the seat to it if she got in on the other or the car
  is turned (`changeSides()`). A tap there has her wave. Out again (`hopOut()`) 3 s after the driver leaves without
  driving, or after she got in if they were gone by then, or once she has waited 90 s (`visitorPatience`), as for
  someone who only sits there. She is aboard once the car is driven, unseen from then on, and gets out after it has
  parked, as the first side door opens or after 20 s with none, by the door she was last at (`visitorSeat`), or by
  the other back door if that is the one that opened. Getting in takes her about 13 s, and a car seldom sets off
  within 10 of its driver sitting down; if it does, she fades out and has come along.
  - **A door that opens for her opens only on this screen** (`visitorDoor`): it asks the car for nothing.
    One the car reports open stays open, and one it reports shut waits the few seconds until she is
    through.
  - Off screen nothing is played: she is in or out at once, also from the middle of a scene. With the app
    started on a parked car she is out.
- The parked camera stands 13 % farther off for her (`floorMargin`), which `backedOff` counts, so the
  nearest zoom and the paint's level of detail are for the same distance as without her.

**`piglet/Wander.js` decides where she goes and what she does, `piglet/Body.js` how her body follows.**
The first is a queue of moves in metres around the centred 4.7 m car: a new curved walk after each
pause, a rest, or what a tap calls for. Each step it gives a frame, her place, her two feet and how far
she sits, sleeps, crouches, leans, hops or starts, and `Body.animate()` turns that into bone turns for
`Plush.qml`'s skin. The two leg joints reach for each foot, so no foot slides, turning on the spot
included, and sitting down is the hips going back and down behind feet that stay. Her head turns first
and her body follows it. The upper body plays the five plush actions in `Motion.js`, sampled at 30 Hz in
rig order (chest, head, both ears and tips, both arms and paws), and poses written in degrees in
`Body.js` for the rest: running, resting, hiding, leaning, hopping, clambering, sliding, ducking in the
frunk and the start a tap gives her.

- **A tap on her calls her** (`CarView.visitorAt()`, `callVisitor()`; a finger's 48 px at the least, on
  her head alone where the car covers the rest): she starts, stops at the end of her step and waves, runs
  behind the car and peeks round it, climbs into the frunk or hops into the back of the car, never the same twice
  in a row. It is answered at once rather than after the wait that would tell a double tap, so a second tap there, on her or where she has just ducked, does not turn
  the car home. A control's label and the charger's warning triangle go before her.
- **She waves where she is seen** (`Wander.answer()`): behind the car, or outside the picture of a camera
  brought near, she first runs to where she is.
- **Where she hides is worked out for the camera as it stands**, by a line of sight past the car
  (`Wander.seen()`): a few planes for its sides and round corners and a height over its length, measured
  off the model. The nearest place that hides her standing and shows her face as she leans, else one
  behind the bonnet, where only her ears come up over it, both in the camera's picture; with neither, as
  from straight ahead at home, where the charger closes the rear, she waves instead. Turn the car until
  she shows, or tap her there, and she is found. The search takes 3 to 10 ms on the dev box, once a tap.
- **In the frunk** (`Wander.stow()`) she opens its lid, tumbles in over the rim, watches it come down and
  goes down with it, peeps out under it twice, then comes up with it, waves and hops out; tapped in there, or once someone sits
  down to drive, she comes up at once. Only while the camera sees the car's nose from ahead
  (`frunkInSight()`), the real bonnet is shut and there is a mask.
  - **The lid opens for her only on this screen** (`visitorLid`, as `visitorDoor` a side door), as far as the
    move she is at asks for (`lid`). The frunk's control is out of sight until it is shut again
    (`frunkLent`), as it says what the car reports. The real bonnet opening wins.
  - **She goes by where the lid is, not by the clock** (`lidOpen`): an animation steps with the frames, so the
    lid falls behind where the car is slow to draw, and she would come up through it. It presses her down
    (`pressed`), a move that needs it out of her way waits (`room`), and one that takes it along (`takeLid()`)
    waits until it is where the last step asked for it. Where this step asks for it, it can never be yet:
    waiting for that, she stood still for good.
  - The bin is 42 cm deep, so she curls up in it sitting, and peeps out from where she sits, the user's
    choice over leaning out on to its rim; folded forward, her head was in its front wall.
  - The bin, the rim and the lid's heights are measured off the model. She keeps 14 cm to a side, as the latch
    hangs down in the middle, and the lid opens as far as the line from the camera to her face needs
    (`peepLid()`), 0.3 to 0.46 of its way: farther the steeper the camera looks down.
- **Now and then she spends a while in the car** (`Wander.lounge()`), or as the answer to a tap, which she runs to
  (`hopIn()`), if there is a mask: in by the back door on the side the card shows, a look out of the window and a
  wave, and out again. Not where that window is hard to see (`loungeDoor()`); if the car is turned away while she
  runs there for a tap, she waves where she is seen instead. By chance she looks through the shut window, dimmed by
  its glass, or rolls it down and hangs from its edge by her paws, her head up over it (`airing`). Tapped, she always
  rolls it down, as her wave is hard to see through the glass, and by chance hangs from it or stands at it on her
  toes: flat on her feet she is too short for her paw to show over the edge. A tap in there has her wave; someone
  sitting down to drive has her come in from the window's edge and stay for the ride. Her door opened from outside
  takes the window with it: she lets go and gets out by it, and does not go in by one that stands open.
  - **She turns round on her feet and pulls the door shut facing it** (`getIn()`), here and when she rides along.
    The user's choices: no turning in a hop, no door shutting behind her back, no jumping about in there.
  - **The window comes down for her only on this screen** (`visitorWindow`), as the doors open; one the car
    reports down stays down. She goes over its edge once the glass is down (`paneDown`), not after a time.
  - **She hangs inside, her body behind the door** (`hoist`), the user's choice over lying on the edge or
    dangling outside. The door is solid from x 0.70 to 0.80 up to 1.03 m: any farther out, her body is in it and
    shows through its outside. Her arms reach 15 cm, so she sinks and pulls herself up again by only a little.
  - Where along the seat she is (`row`) is chosen for the camera, clear of the pillar before the window, and
    near enough its middle for her ears to clear both. The
    glass, the lining, the door and its frame are measured off the model, and her ears just clear them.
- **At home she puts the charger's plug in, and takes it out** (`Wander.fetch()`): as the car reports a
  cable, she runs round the rear corner, tugs at the hanging cable until the plug comes out of its holder and
  down on her shoulder, walks it to the car, the cable dragging after her, hops up to the port with it,
  shoves it as she hangs there and drops off. Mostly 14 to 20 s from the cable to the plug sitting, 27 at the
  most simulated. **Her feet stay on the floor but for that hop**, the user's choice: carried through the air by
  the plug on the model's own clip, she looked to be flying.
  - **Out again she tugs it from the port the same way** (`takeOut()`), takes it to the charger and tosses it up
    into its holder, twice as high as she is: some 16 to 27 s. She does so off to a side, where the car does
    not hide her from its front quarter.
  - **The plug waits for her where it is** (`plugWaits`, `errand`). If she is in the car, on it, in the frunk or
    off screen, or finds no way in 25 s, it goes by itself, and from wherever it is if she has to let go: the
    real cable gone the other way again, or someone sitting down to drive. A tap on the way is not taken.
  - **While she has it the cable is `piglet/Cable.js`'s, not the clip's** (`cableLoose`, `visitorCable`),
    whose plug never comes near the floor: 30 links that fall, lie on the floor and drag, held at the charger
    and at the plug, from which the model's 64 joints are placed and turned (`homeFrame.showCable()`).
    0.6 ms a step in Qt's engine on the dev box (node is several times quicker, and no guide). Each step draws
    the car again, 550 draw calls with its copies. It ends in the clip's own pose, and is the clip's again
    (`showClip()`).
  - **It keeps the model's shape while she only tugs at it**: the real one is stiff and stands in curves, which
    the links would sink out of. Thrown up after the plug it is slowed more, or it whips about over the car.
  - **The two poses it starts from and ends in are read off the loaded charger** (`homeFrame.cablePoses()`) once
    a cable goes in, so a new export needs nothing here but its names, `Lead_00` to `Lead_63` and `Zappi_Plug`.
    All its joints have one and the same turn at rest: each other turn is how far the cable's own direction
    has come from there, carried along it without a twist (`frames()`), or it pinches.
  - **The rear is closed to her at home** (`freeRear`) but for these moves (`byCharger`, `atCharger()`).
  - **The charger, its plug and its cable hide her there as the car does** (`chargerMask`): its own meshes in her
    scene, loaded only for the errand. As they first showed on the Pi the whole dashboard stood still for 6 s, in the
    graphics driver (the swap), and not again after the next start: it looks to be building its shaders, which it
    then keeps on disk (`~/.cache/mesa_shader_cache`). Not tried with that cache emptied.
  - **Her paws are put where they hold** (`Body.grasp()`), a two-bone reach that slows toward a straight arm
    (an elbow that straightens snaps). They reach 13 cm.
  - The cable's control is out of sight until the plug is in, or back in its holder, as the frunk's is while its
    lid is hers.
- **A run has both feet off the floor between steps**, a walk never: a step's `flight` is how much of it
  its foot is still up at either end.
- **Now and then she climbs the car** (`Wander.mount()`), if there is a mask and the bonnet is shut: over
  its front edge, up the bonnet and the windscreen, a sit on the edge of the roof, and down again on her
  bottom. She goes by the car's height along its middle (`crown`), measured off the model, and each foot by
  the height where it stands. Tapped up there she waves, or slides down to hide; someone sitting down to
  drive brings her down at once. The bonnet opening under her stops her as she is (`strand()`), and she
  fades out and in beside the car.
- **Now and then she sits down against a door or a wheel and sleeps.** Only the straight steps to and
  from the car go inside the margin she keeps elsewhere. Asleep she steps 10 times a second, not 30,
  counted out by `CarView`, as the shared clock runs at the pace of the quickest on it.

She stands 40 to 80 px tall, so her mesh carries two levels of detail, 16 000 and 8 000 triangles of
its 29 000, and her maps are 512 × 768. At 2 000 triangles an eye and the eyebrows went. Her own
views nearly always take the lesser (`FrustumCamera`, above). The levels
join vertices only where position and UV agree, or the shirt's pink would run into the skin.

## The stats round the car

As in the car: the speed top left, the lock top right (Dazzle's `lock-alt` / `unlock-alt`, amber
when unlocked), the battery bar top middle with the range and the charge under it, this month's
driving bottom left and the odometer bottom right, each a `../tesla/Stat.qml` where it is a value.
**They lie under the car**, declared before the `CarView`, whose background is clear: the car
covers them where they meet, by choice. They read `Tesla` straight; its numbers are 0, not
missing, until the backend's snapshot arrives.

**The battery bar** follows the Tesla app: light grey, amber under 20 %, red under 10 %, green
while charging, the charge limit (`ChargeLimitSoc`) a tick — none at 100 %, where it would only
mark the end, and none while the limit is unknown (0). The car is charging when
`DetailedChargeState` contains "charging", the backend's test (`charging_loader._is_charging`):
Complete, Stopped and Starting do not. While it charges, the way still to go to the limit is a
faint band with chevrons running toward the limit, drawn once as one `Shape` and slid on a
`MotionTimer` (`Theme.carChargeStepMs`, 50 ms) only while the dashboard is current: 20 redraws a second for as
long as the charge, where an `Animation` would be 60. The band is a rounded `Rectangle` and the
chevrons are clipped short of its curve: `clip` cuts square, so clipped to the band's whole width
they ran past it. Masked to the curve with `RoundedImage`'s `MultiEffect` recipe instead, they
stood still, moving only while the car was turned (`../../CLAUDE.md`, *Motion that keeps
running*).

**While the car charges, a line opens under the bar**: the charging power on the left
(`ACChargingPower`, which the car reports in kW whatever `config.json`'s unit says, and only for AC:
a DC charge shows "—") and the time left to the charge limit on the right (`TimeToFullCharge`, in
hours, set as `Format.durationParts`), then a divider over the range and the charge, which show at
all times. Both read 0 until the car reports them, shown "—". The line opens and closes with the
charge over `Theme.carChargeStatsDuration`, animated only while the dashboard is current; with no
charge the column is the bar, 9 px, and the range and charge.

**A red warning triangle stands left of the bar while the home charger reports a fault**
(`Charging.fault`), wherever the car is. A press opens `../charging/ChargerFaultPopup.qml`, which the
dashboard hosts, with the fault in words (`../charging/ChargerFault.js`): the user's pick over a bubble
from the triangle and lines opening in the card. Unlike the stats it lies over the car, and it moves
nothing, so it costs no redraws.

## The controls over the car

After the Tesla app's: *Avaa* / *Sulje* for the frunk, the trunk and the charge port, and the lock
over the roof, each on a thin upright line from its point on the model (*The points*). With a cable
in, the charge port's is **Vapauta** / **Latauskaapeli**, the user's words.

- **They show only in park with the view standing still**, by the user's choice: `CarCard.parked`
  (the gear's P, a sleeping car's too) and not `CarCard.turning` (a drag, a pinch, the wheel, a
  spin, the way back). Their lines stay on the points as they fade.
- **A control is one piece and rides its lid**: label, line and point move together as the lid
  swings, on a line of at most 112 px, so a label is never far from its panel. Both the user's
  choices, over labels that kept their height or moved before the lid. Only the last of a lid's way
  up under the card's stats (`ceiling`) is taken out of the line.
- **One line length and one side for as long as the view stands still**, worked out once as the
  controls come up (`arrange()`): what is clear of the others, of the card's stats and, where there
  is room, of the car, with each lid shut *and* open, so opening one moves no other. That needs
  where an open lid takes its point before it is open (`CarPoint.openAt`). As the car sets off turning
  the points are followed until the controls have faded, and while it stands nothing is.
- **The trunk's and the charge port's are placed as a pair**: their points stand so close that the best
  place of one can leave the other none, at home above all. With no room for both the trunk's stays, but
  at home the cable's.
- **One with no place is not shown.** Seen straight from the front the trunk's line falls on the
  lock's, and from straight behind, with the lids open, the frunk's. Nor is the charge port's on the
  far side of the car (`CarPoint.facing`).
- **They keep off the home charger where they can** (`chargerBox`, `CarView.chargerRect()`): its box
  and the zappi, not the pole or the lamp, which a label may cross. One with no room beside it goes
  over it rather than out — the user wanted the charge port's shown at home.
- **The cable is released with the port's own command** (`charge_port_door_open`, which the car takes
  as releasing a cable that is in, as Home Assistant's Teslemetry cable lock does; Tesla's docs say
  only that it opens the door). A cable is in while `DetailedChargeState` is set and not
  `DetailedChargeStateDisconnected` (charging, stopped, complete alike). The control waits
  (*Vapautetaan…*) until the car reports the latch open (`ChargePortLatch`
  `ChargePortLatchDisengaged`), then says **Vapautettu** and takes no holds until the car latches the
  cable again or it comes out. The user's choice over saying so at the car's acceptance.
- **A control acts only once held `Theme.carCalloutHoldMs` (0.6 s)**, so a stray touch commands no
  car, as the user asked, in the look and time they chose. As it is held a
  see-through grey (`carCalloutHoldFill`) fills behind the label from the line's side, behind the
  lock as a circle from its middle, slow at first and speeding up into the end; let go sooner and
  the fill goes at once, the action's line saying *Pidä painettuna* for `carCalloutHintMs`. The
  fill reads `TapHandler.timeHeld` only while pressed: on release Qt sets it back without telling,
  which left the fill standing. A finger that moves gives the hold up, and the car turns.
- **A hold commands the real car** (`Tesla.commandCar`, `backend/src/tesla_service/CLAUDE.md`), and
  the model follows the car's telemetry, never the hold. Until then the control waits (*Avataan…*,
  the lock dimmed) and takes no more holds; `Tesla.carCommandFailed` or
  `Theme.carCommandTimeoutMs` ends the wait, the former with a notification. **The frunk has no
  motor**: *Sulje* there only says that it is closed by hand.
- **They lie over the card's input item**, not in it; a drag that starts on a label still turns the
  car, checked with mouse and touch.

## The home charger

**Parked at home, the user's own charger stands behind the car**, as at the user's home: the
myenergi zappi in its weather cover on a timber pole on the car's centreline, 1.30 m behind the rear
bumper and facing the car, with a lamp above and a 6.5 m tethered cable, which goes round the left
rear corner into the car while a cable is in. Modelled by the user for this car
(`P:\Tesla Model 3 work pt.2\Home_Zappi_Behind`, its `Dashboard_handoff.md` and
`ZappiControls.json`), and kept like the car, out of git and the binary. The cable's path is the
model's, so moving the charger takes a new export, not a change here.

- **Where it lives:** `<GenericConfigLocation>/Tesla-Homedash/charger`, beside the car's folder: the
  handoff's `Zappi_Quick3D.zip` unpacked as it comes (`ZappiStation.qml`, `meshes/`, `maps/`,
  `animations/`), then `scripts/annotate-car-model.py Home_Zappi.glb ZappiStation.qml` by hand for
  its box. `CarModel.chargerSource` finds it at startup; without it the card shows no charger. The
  Pi needs the folder copied as the car's is.
- **It is placed by the model, never fitted**: `ZappiStation.qml`'s root lies in the car's own
  coordinates (`Home_Zappi`'s transform puts the socket at the car's upper inlet), so it is loaded
  beside the car's `Loader3D`, under the node that scales and centres the car, and nothing measures,
  scales or moves it. `finish()` never sees it: its clear-coated plastics would become the car's paint.
- **Shown while the car is parked** (`CarCard.parked`) **within `Theme.carHomeRadiusM` (150 m) of
  the home** set in the Options view (`Settings.valueOf("home")`); driving, away or with no home set,
  the card is as it was. `CarView.home` eases 0–1 over `Theme.carDriveDuration` as it comes and goes,
  the charger fading with it.
- **The camera takes it in with the car still in the middle** (the user's choice over turning about
  both): at `home` 1 it stands as near as the charger's whole box, the pole's top with it, is in the
  card while the car rests (`homeFitted`), 1.3 times as far off as without it. It keeps that distance as
  the car is turned, the user's choice over backing off as each angle needs: the car keeps its size, and
  the pole runs off the card's side for about a fifth of the way round. The charger's box is the one
  written into its QML (`boxMin`, `boxMax`): its meshes load only once shown.
- **Plugging in plays as the car does it**: the port opens (`ChargePort_Open`, 1.1 s), then the plug
  moves over (`connectionProgress` 0 to 1, linearly over the clip's own 3 s, which bends the cable
  with it), or Nasu comes and puts it in or takes it out (*Nasu on the floor*). Unplugging is the reverse, the port
  shutting only once the plug is back in its holder, or out in Nasu's paws; a door the car reports open stays so. Away from the charger the plug is where it would be, at
  once. **The first cable state heard is set, not played** (`cable.settled`, half a second after the
  car is measured and the charge state heard from this connection to the backend, `CarCard.chargeStateHeard`), so a
  car already plugged in at startup, or a cable that went in while the backend was away, comes up seated. Each move renders only while it plays.
- **While the car charges, a green pulse runs along the cable into the car** every
  `Theme.carPulseIntervalMs` (3 s): a tenth of the cable long, in the battery bar's charging green,
  starting slow at the zappi and speeding up (t²) over `carPulseTravelMs` (1.2 s), the user's pick
  of four. Only while the plug is in, the charger fully shown and the card live (`pulsing`); stepped
  every `carPulseStepMs`, so 36 redraws of the window a pulse and none for it between.
  - **The glow is a view of its own under the car's (`pulseStage`), seen through the cable.** In the
    car's scene each step drew the car, the charger and their reflection again, 460 draw calls.
    `fitTether()` gives the moving lead `tetherMaterial` (`tether.frag`): the model's colour and
    roughness, but while `pulsing` written with alpha 0, so what lies under the car's view shows
    through the cable and nowhere else. The car's own depth thus decides where the glow is hidden.
    Under it a second copy of the charger, only its cable shown, is black but for the pulse at
    `head`, along the lead's u (`pulse.frag`; 0 at the zappi, 1 at the plug). A second copy, as the
    model's skin and the shared scene would tie it to the car's. The reflection has its own.
  - On `llvmpipe` (4 threads) a redraw while charging averaged 39 ms and 16 a second, and takes
    16 ms at the full 24. The Pi's cost is not measured.
  - An export whose lead shares the coils' material keeps its cable plain (`tetherOf()`).
- **The lamp is on between sunset and sunrise at the home** (`WeatherUtil.dayness`, the Weather
  view's sun times, looked at once a minute while at home): its lens glows, and so does the
  car's glass under it, warm on the roof: the user asked for the light on the car's top, not the floor glow
  first tried. **The glass works it out by itself** (`glass.frag`, `lampGlow`, from where the lamp hangs,
  `lampX`…), fitted to what a `SpotLight` gave, which showed on the glass and next to nothing else.
  **No light of Qt's in the car's scene**: with a single one Qt 6.12 hands every draw call its table of
  sixteen, value by value on OpenGL ES, and on the Pi turning the car by night fell from 28 pictures a second to
  10, with the user's own dashboard round it. The four-light table is Qt's to choose, for weak drivers only.
- **Its front light shows what the real zappi's does** (`chargerLight`, from `Charging.light` through
  `Theme.carChargerLights`; how the backend knows is in `backend/src/myenergi_service/CLAUDE.md`): the
  bolt, and a pool of the same colour on the floor round the pole's foot, since the bolt is a pixel or two
  at rest. The user's pick over the bolt alone, a glow behind the charger and an icon over it. Dark with no
  car connected, and while the state is not known. While the car charges the pool brightens as each
  pulse leaves along the cable (`chargerBeat`), in the pulse's own steps, so it draws no frame of its own.
  It lies in the floor's view, so a step does not draw the car again; the bolt is in the car's scene and
  keeps still. The snow and the studio's pool are drawn before it (`depthBias`): sorted by distance
  alone, the snow lay over it and all but hid it.

## The zoom

**Two fingers, or the mouse wheel, bring the camera nearer** to the parked car (`CarView.zoom`, how
many times nearer than the rest distance), never farther than the rest view, which already holds the
whole car. **It goes as near at home as anywhere** (`CarCard.maxZoom`), to a 2.5th of the distance the
car alone rests at: 2.5 away, 3.3 at home, where the camera rests farther off (`CarView.backedOff`).
There it stays outside the car at every turn and tilt, checked on the dashboard's card; a card of another
shape needs checking again. The way home and the idle return take it back to 1 with the pose, as does
setting off. It moves the camera *and* its pivot (`pivotZ`, `distanceScale`), so the picture grows
about the car, not about the point the camera looks at. The roads' `reachScale` and the weather's
`reach` divide by it too, which keeps their fades and box where they are on screen while it eases
back. The weather's box never shrinks below the parked one, which must hold the car.

## Driving: the road under the car

**In D or R the card becomes the car's own driving view.** `CarCard.driving` follows `Tesla.gear`
(`ShiftStateD`, `ShiftStateR`; P, N and a sleeping car's empty gear are parked). On the change
`settle()` swings the car over `Theme.carDriveDuration` to `CarView.driveYaw` (straight from
behind), `drivePitch` and `drive` 1, and back to the front three-quarter view when it ends — the
yaw the short way round, and a jump when the dashboard is not current (`restYaw()`, `restPitch()` —
functions, not bindings: why is beside them). `drive` has an animation of its own (`driveSwing`), so
a finger that takes the car on the way back stops the turn but not the camera's way in from the road.

**Driving, no hand turns or zooms the car** (`CarCard.handled`), by the user's choice: on the Pi it
lagged and at times froze the whole dashboard. A drag cut short by the car setting off leaves nothing
behind. The wheels lean on the camera staying behind the car (*The wheels*), and the plain road's quad
on it never drawing farther back.

- **The camera looks down from above and behind, pulled well back** (`driveZoom`, 3.4 times the
  turntable's distance, about ±13 m either side of the car in view) and aimed `driveAhead` in
  front of the car, so the car sits two thirds down the card, in the right-hand lane, clear of
  the stats in the bottom corners. The pivot moves with `drive`, and `screenFraction()` takes it
  into account for the reflection's floor line.
- **The camera trails the car as in a driving game** (`RoadGeometry`, `core/CLAUDE.md`): through
  a bend the car turns ahead of it and the camera swings round after, at most 30° behind, and
  the car pulls a metre or two ahead as it speeds up. The roads are drawn in the camera's
  frame; the car and its shadow sit in a node of their own at `carX`, `carZ`, turned by
  `carTurn`. On the plain road, and parked, there is no trailing: both are scaled by `drive` and
  `mapRoad.shown`.
- **The road is in a view of its own under the car's**, so a step of it draws one flat model and not
  the car: every view draws its whole scene again when anything in it changes, and the car is some
  two hundred draw calls with MSAA. **The car's view draws only as the car moves in the picture**,
  which `RoadGeometry` lets it do in steps of a quarter of a pixel (`kCarStepM`, `kCarStepDeg`):
  replayed over 15 s of town driving, in 97 of 865 frames. So nothing else in the car's scene (`stage`)
  may change per frame while driving, the wheels (*The wheels*) and the controls' points (*The points*)
  among it. The road's view has no MSAA: its shaders smooth their own lines.
- **The roads are lines only, as Tesla draws them**, white at 60 %: edges and dashed lane lines,
  3 m of line to 9 m of gap as Finnish roads are marked, in unshaded `CustomMaterial`s — the map's
  as ribbons whose middles `resources/car/maproad.frag` draws, the plain road as one flat quad
  whose lines `road.frag` works out per pixel, the quad only as wide and as long as its lines can
  show (a fourteenth of the 40 × 160 m it would take to fill the view), since every pixel it covers
  runs the shader. Both fade out before the battery bar ahead and the
  bottom stats behind, at distances fitted to this camera at `fadeZoom` (2.1) and scaled by the
  zoom (`reachScale`): from farther away, looking farther ahead in step, the picture is the same
  one larger. A change to `drivePitch`, or to `driveAhead` out of step with the zoom, needs them
  fitted again in both. They fade out to the sides too, for the swing, in which the car's sides face
  the camera.
- **The roads are the map's**: OpenStreetMap's, round where the car is, its own and every other
  in sight, with junctions, bends and side roads — `RoadGeometry` over the `Roads` singleton
  (`core/CLAUDE.md`). Their corners are rounded into curves and a junction's kerbs into arcs:
  OSM draws a bend as a few points, which showed as angles in the lines.
- **The car drives along its lane on them, its path predicted and never its speed**
  (`core/map/roadfollower.hh`): as far as the map's car has gone, at the moment it shows —
  `CarTrack`'s, 1.5 s behind the car — at the speed the car reported, but on the road's path,
  through its bends and onto the road the newest fix lies along, rather than on the straight
  lines between fixes. Nothing shown runs ahead of the data, so nothing is pulled back. Replayed
  over two logged drives, the car shown sped up or braked harder than 4 m/s² in 1–2.5 % of tenths
  of a second, where put on the nearest road each frame it did in 14–23 %, and kept within 8 cm
  of its lane's middle nine times in ten. The card's
  `CarMotion` is live while the drive view shows; off the roads (a yard, a car park) and
  reversing, the car is where the map's car is.
  - **The edges are every road's outline taken together**, so a junction is an opening in them,
    and lane lines stop short of a crossing road (`core/map/roadmesh.hh`). Roads at different levels
    cross without opening into each other, but a bridge or a tunnel and the road up to it run on as
    one. Tunnels show only from inside one. Where the width changes the road tapers.
  - **Widths and lanes are guessed from the road's class**: the data carries no lane counts. A
    main road of two lanes each way, drawn one carriageway per direction in OSM, comes out a
    two-lane carriageway with a dashed line; one-way secondary and smaller streets one unmarked
    lane; minor two-way streets 5.5 m with no centre line. A gravel road gets its edges and no
    lane line.
- **The plain road stands in until the map's roads are there** — the first drive into an area
  whose tiles have not come, or off any mapped road: a straight two-lane road whose markings run
  past at the car's speed (`roadSpeed`, from `VehicleSpeed`, backwards in R) on a
  `FrameAnimation`, eased toward each report over about a second, and to a stop once the car's
  telemetry stops coming (`CarMotion.fresh`). The two cross over in 600 ms.
- **Cost**: a mesh of the roads within 300 m, built on a worker every 120 m of driving — in three
  Finnish towns 8 ms at the median and 31 ms at the densest on a cloud machine, some 20 000 vertices —
  and between builds only two of the material's uniforms change. Nothing is built or placed
  while the card is not live (`RoadGeometry.active`); back on the dashboard mid-drive, the plain
  road stands in for the one build. A car standing at a light renders nothing, as parked —
  the car shown stops with the speed reported, and with a feed that stops coming
  (`core/CLAUDE.md`, `reportedSpeed`). Moving, the road's
  view draws every frame; the Pi is not measured. On a
  real drive the dashboard's map car keeps the window redrawing every frame anyway
  (`frontend_v2/CLAUDE.md`, *Motion that keeps running*), so the cost is the 3D view's own draw.
- **The floor's pool and reflection fade out as the road fades in**, and at `drive` 1 the mirror
  is hidden, so it costs nothing while driving.
- **Unshaded output is not tonemapped** and the view's texture is premultiplied: the road shaders
  write premultiplied colour, blended One / OneMinusSrcAlpha.

## The weather round the car

**It rains, snows and blows round the car as FMI reports it at the home** — `CarWeather.qml`
reads the Weather view's document (`Weather.view.now`: observed where a station says, the
forecast's hour otherwise, `backend/src/weather_service/CLAUDE.md`) and gives the card rain and
snow 0–1, the wind and its gusts against the car's heading, thunder, fog, a wet floor and snow
lying. **Only while the car is within `nearKm` (5 km) of the place the document is for**
(`meta.lat`/`lon`, the home or the weather place): it is that place's weather, not the car's, so
away the card stays clear. What falls is the station's 10-minute rate, else the last hour's, else
the forecast's; its kind is the present-weather code's, else the forecast's (sleet is both at
0.6). Thunder is a station's 90s code or the symbol's thunder; fog its 30s code (mist, 10, half),
else the symbol's.

- **Rain** falls as streaks from 6 m up at 8 m/s and ripples the floor within 4.5 m of the car;
  **snow** drifts down at 1.1 m/s, fluttering, a wind past 2 m/s smearing each flake along its way
  as a camera would; **a dry wind of 4 m/s or more** shows as faint streaks of air (not while
  driving, where the road already moves). The wind swings between its mean and its gusts over tens
  of seconds; driving, what falls passes the car at its speed, and the box it fills grows with the
  camera's distance. The floor is wetter (`mirror`'s reflection stronger and longer), white under
  snow (a disc over the pool, the reflection almost gone), and fog is Qt's `Fog` on the car — its
  far side fades — carried past it by a haze over the card's edges. Lightning flashes now and then:
  a glow from the top of the card and the studio's exposure up for a moment.
- **Every particle is placed and moved in the vertex shader** (`resources/car/weather.vert`) from
  its instance's index and the clock alone: one instanced quad per kind (`RandomInstancing`, only
  for its count), so a step changes a few uniforms and the CPU does nothing per particle. Only the
  share shown is drawn (`instanceCountOverride`, which Qt applies without making or uploading the
  table again): light rain parked draws a few hundred of the 6 000 rather than all of them with
  most dropped in the shader, and both views draw each. Each pass
  falls somewhere new, and the box round the car is wrapped as the wind carries things across it,
  faded toward its edges so nothing pops in sight. Not `QtQuick3D.Particles3D`, which simulates
  every particle on the GUI thread and draws a second frame after each step for its own update.
  - **`RandomInstancing` needs a `position` range**, even unused: without one Qt 6.12 finds "no
    free cell" and truncates the table to nothing, with only a warning.
- **The weather is in two views of its own, under and over the car's** (`WeatherView` in
  `CarView`), never in the car's scene: **every view that imports a scene redraws when anything in
  either changes**, so in the car's view each step would draw the car and its reflection again.
  On its own, a step is one frame of two small views. What the car might hide goes under the car's
  views and the rest over them: in the shader, whether the line from the camera to the particle
  (to the whole of a ripple) passes through the car's box (`behindCar`). Under the car it is hidden
  only where the car is drawn, so a doubtful case goes there. What falls into the box is gone, as if
  it struck the car.
- **Stepped every `Theme.carWeatherStepMs` (50 ms) on a `MotionTimer` while `live` and something shows or
  fades**, as the battery's chevrons are: 20 frames a second while it rains, snows or blows; none in fog alone, with snow lying, or when clear — nor in a dry wind while driving,
  whose streaks of air are not shown. Every weather value as shown — what falls and blows, the
  wet floor, the snow lying, the fog — is a `Fade` stepped on those steps, from where it was to
  what is wanted over `Theme.carWeatherFadeDuration`: a fade of what falls adds no frames to the
  steps, the floor's or the fog's alone steps 20 times a second for its 3 s where an animation
  would draw 60, and what stops falling fades out still moving; while the card is not live, each
  is set at once. The clock wraps every two hours, so the shader's
  sines keep their precision.
  - **20 steps a second, as the backdrop's**, since each redraws the whole window: at 30
    rain alone made half as many redraws again. While Nasu walks it goes at her 30. A streak is about as long as it falls in a step
    (0.35–0.65 m against 0.4), so it still reads as unbroken.
  - What is the same for every particle at a step, the wind and its gusts' integral, is worked out
    once in `WeatherEffects.qml` rather than at each vertex.
  - Drawn at half size the streaks break into dots.
- **The weather's frame is handed to the shader**, as the car's turn and place (`carTurn`, `carX`,
  `carZ`): for an instanced model Qt gives `MODEL_MATRIX` only the model's own local turn, and any turn
  and place above it go to the instances; read from it, the box round the car and the wind would stay
  put while the car turns.
- **Everything handed over at each step is a number, the wind of the moment too** (`windX`, `windZ`):
  read as a vector or a matrix by the eight layers, each leaves a listener behind that every later step
  has to tell (`../../CLAUDE.md`, *QML ↔ C++ traps*).
- **Inside an inline `View3D` component, `camera` is the view's own property**, not the scene's
  `camera` id: `WeatherView`'s camera reads `view.camera`. As `camera.z` it binds to itself and
  stands at the car's middle, where nothing shows.

## The model comes from outside git — never commit it

**The car model is bought and under copyright.** It is not in this repository, must never be added
to it, and must not end up in anything built from it: a commit, the binary (no `qt_add_resources`,
no `qt_add_qml_module` file) or a release bundle (#56 publishes releases from this public repo).
Each display gets it from the maintainer's own copy, outside git. `.gitignore`
refuses the 3D formats (`*.blend`, `*.fbx`, `*.dae`, `*.glb`, `*.gltf`, `*.obj`, `*.mtl`, `*.stl`,
`*.mesh`) so a copy dropped into the tree cannot be staged by accident; do not narrow those rules.
The model is a prototype the maintainer will go on editing in Blender.

- **Where it lives:** a fixed folder, `<GenericConfigLocation>/Tesla-Homedash/car`
  (`~/.config/Tesla-Homedash/car`), beside `frontend_config.json`. It holds balsam's output:
  `Car.qml`, `meshes/` and `maps/`. The `CarModel` singleton (`core/carmodel.{hh,cpp}`) looks for
  `Car.qml` once at startup: QML caches a loaded component by its URL and Quick 3D its meshes by
  path, so a new import shows at the next start. Without one the card says where the model goes.
- **The newest car is the root `tesla.glb`** of the maintainer's model folder
  (`P:\Tesla Model 3 work pt.2`); each revision's own folder beside it is a versioned copy.
- **Importing:** `scripts/import-car-model.sh <model> [<textures folder>…]` converts with the Qt
  kit's `balsam` and replaces the folder whole (its header has the options). The display does no
  conversion. The Pi has no Qt SDK and so no `balsam`: convert on the dev box with the **same Qt
  version** the Pi runs (the mesh format follows it), then
  `rsync -a --delete ~/.config/Tesla-Homedash/car/ <pi>:.config/Tesla-Homedash/car/`. On Windows,
  run the kit's `balsam.exe` with the script's flags on a copy of the model named `car.<ext>`, into
  `%LOCALAPPDATA%\Tesla-Homedash\car`, then for a `.glb` the second script below on its `Car.qml`.
- **`--optimizeGraph` loses two things the app needs, which the import puts back**
  (`scripts/annotate-car-model.py`, for a `.glb`): the named points (*The points*), nodes with
  nothing to draw, and the car's box. The optimization merges the body into the space of one of its
  parts, and where that is tilted, as the charge port's frame is, the mesh's bounds are a tilted
  box: measured by them the car came out a quarter too small and off the floor. `Car.qml` gets
  `boxMin` / `boxMax`, worked out from every part, and `CarView` prefers them.
- **`Car.qml` is code the app runs**, loaded by a `Loader3D` with the app's rights. The folder is
  written only by the import script and by hand on the dev box (below); nothing on the device (the
  USB photo import included) writes there.
- **The import is edited by hand afterwards.** A fresh import undoes these, so redo them, or set
  them in Blender for the glTF export:
  - **The paint is the maintainer's car's, Deep Blue Metallic (PPSB)**, on `Material.010` (the
    body, the doors, the lids and the mirror caps) and on `Trunk | Inner paint` and `Frunk | Pearl
    inner panel`, the lids' undersides, which come white (these keep `NoCulling`): `baseColor`
    `#1F50B4`, `metalness` 0.8, `roughness` 0.4, `clearcoatAmount` 1, `clearcoatRoughnessAmount` 0.05. Only the colour is used: a clear-coated
    metal is what marks a material as the paint, which `CarView` draws with its own shader (*The
    paint and the glass*). The colour was picked by the user against the Tesla app's render of the
    same paint; the touch-up swatch, `#2E4058`, came out slate grey under this studio.
    (`Material.013` is the mirrors' glass, left as it comes.)
  - **The rear screen is dark**: `Geocockpithrsub000332Mtl` is a plain `#010101`, like the front
    screen (part of `Material.016`). The import gives it a seat-heating picture and
    `emissiveFactor` 1, which light it white whatever its colour.
  - **The window trim, the door handles and the tyres are matte** (`Geodoorl2sub11Mtl`,
    `Tire1Mtl`: `roughness` 0.7, the tyres without their metalness and roughness maps). The GLB
    has the trim at roughness 0 and an all-black roughness map on the tyres: mirrors, both.
  - **The doors' inner panes have a material of their own**, `Window Inner`: `#0b0e12` at opacity
    0.3, the second of the two glasses in each window's `materials` (`Window_FL` …). The GLB gives
    them the outer panes' material, which the app smokes, and the far windows seen through the car went black.

  To carry them to a new export, convert the installed car's own source into a scratch folder as
  well: its difference from the installed `Car.qml` is the edits, as a patch. Where the new model
  brings a texture, balsam renumbers them all (`_2_texture` …), so the tyre's edit takes its maps by
  their picture (`maps/`, by content), not by the old id.

## Which format

**The car imported is the maintainer's edited one, as glTF 2.0 binary (`.glb`) from Blender**: it
keeps the doors' animations, metalness, roughness and the textures (embedded). The purchase itself
came as `.blend`, `.dae`, `.fbx`, `.obj` + `.mtl` and `.stl`, plus three textures; of those the DAE
imports best, with its `Textures` folder, as its texture links are file names. The FBX names its
textures without an extension, so balsam wrote `maps/.` for all three. OBJ and STL lose parts of
the material set (STL all of it), and Qt reads no `.blend`. None of them carries transparency.

The conventions the scene relies on:

- **Y up, the nose facing +Z** — glTF's convention, which Blender's exporter produces from a car
  facing −Y in Blender. `CarView.frontQuarter` turns yaw 0 to the front-left three-quarter view
  (the driver's side, left-hand drive).
- **Scale and origin do not matter.** Once the mesh has loaded, `CarView` takes the car's box from
  the import, or else measures the bounds of every `Model` in `Car.qml` (they arrive with the first
  frame), scales the car to 4.7 units long,
  centres it and keeps it hidden until then. **Hidden inside the scene, never by fading the
  `View3D` in from opacity 0**: at 0 Qt Quick skips drawing it, so its one render after the load
  never happens and the car stays blank until the scene next changes — a drag (measured: nothing
  drawn after a fade, the car without one). The camera's distance follows the card's size and is
  fitted for `maxPitch`, so tilting the car toward its roof does not zoom.
- **Glass is found by name, the paint by kind.** A material whose name contains "glass" is drawn as
  the car's glass, whatever the model gave it, and a clear-coated metal as the paint (*The paint
  and the glass*). The GLB's own glass is a stand-in its export script sets.
- **The doors and lids are shut at frame 0**, which the bounds above are measured at.

## The doors and lids

Each door (`Door_FL`, `Door_FR`, `Door_RL`, `Door_RR`) is a node with its origin on its hinge and a
Blender action of its own, `DriverDoor_Open`, `PassengerDoor_Open`, `RearLeftDoor_Open` and
`RearRightDoor_Open`: shut at the start, 65° open at the end, 1.2 s, eased in its keyframes.
`balsam` writes each as a Qt Quick `Timeline` with the action's name as `objectName`.

The frunk, the trunk and the charge port's door have theirs too, `Frunk_Open` (2.2 s), `Trunk_Open`
(2.4 s) and `ChargePort_Open` (1.1 s), which move their hinges and struts as well. The model also has
`Window_FL_Down`, `_FR_`, `_RL_` and `_RR_` (1.2 s), played by the car's `FdWindow`, `FpWindow`,
`RdWindow` and `RpWindow` (driver's side left): all the way down when opened, a quarter for
`WindowStatePartiallyOpen`, which tells no more.

- **`CarView` swings them** (`driverDoorOpen`, `passengerDoorOpen`, `rearLeftDoorOpen`,
  `rearRightDoorOpen`, `frunkOpen`, `trunkOpen`, `chargePortOpen`; its `Door`s), each over its
  Timeline's own length, so a door retimed or reshaped in Blender needs no change here as long as its
  action keeps its name. The frames are milliseconds. Turned round halfway, a door takes as long back
  as it took there. Off screen a door is set at once. `CarCard` binds them to the car's doors
  (`Tesla.doorDriverFront`, `doorPassengerFront`, `doorDriverRear`, `doorPassengerRear`,
  `doorTrunkFront`, `doorTrunkRear`) and `Tesla.chargePortDoorOpen`: the driver's side is the left,
  as the model is left-hand drive. The charge port also stands open while a cable is in, and until
  the home charger's plug is back in its holder (*The home charger*).
- **A door opens only once the car is measured**: an open one would widen the bounds that scale and
  centre the car.
- **Imported with `--manualAnimations`**: without it every Timeline runs in a loop from the load,
  all the doors swinging and the card redrawn for ever.
- **`Car.qml` needs the `QtQuick.Timeline` module**, which CMake requires and `CarView` imports: a
  release bundle carries only the QML modules the app's own files import, and `Car.qml` is outside
  them. A kit without the module would fail to load the car.

## The wheels

Two more animations, `Wheels_Roll` (one turn of all four wheels forward) and `Wheels_Steer` (the
front two from straight through full left, straight and full right back to straight), each 1 s, on
nodes of their own (`Wheel_Roll_FL` … inside `Wheel_Steer_FL`, `_FR`), so wheels, steering, doors and
lids move apart. `CarView` sets them to a place (`wheels`) and never plays them.

- **The wheels roll as far as the car shown moves**, 2.159 m a turn: on the map's roads what
  `RoadGeometry.travelled` says (`core/CLAUDE.md`), so they never slip on the road drawn under them
  (a logged 460 m drive replayed, stop included, to the centimetre), elsewhere the plain road's eased
  speed, backwards in R. A car rolling in N turns them on the turntable. The last place stays.
- **Behind the driving car they turn only when the car is drawn again anyway** (`rollWheels()` on
  `carPoseChanged`): in a bend, where a side of it shows, and as it changes speed. Along a straight it
  is seen from straight behind, where they do not show turning, and a turn of them each frame would
  draw the whole car each frame. On the plain road they stand.
- **The plain road's speed follows the one reported while it does not run** (`onRoadSpeedChanged`): on
  the map's roads or off screen. Left at its last, it spun a parked car's wheels on for five seconds.
- **The front wheels stand straight**: Tesla streams no angle of the wheels or the steering wheel.
  `steeringAngle` is there for one: degrees on the road, left positive, to 20 either way, the
  animation turning the inner wheel farther by itself. Only a review sets it, from its scenario.

## The lights

Each of the 15 lamps is a material of its own, `Lamp_<kind>_<place>` (`DRL`, `Low`, `High`, `Tail`,
`Brake`, `Turn`; `FL`, `FR`, `RL`, `RR`, and `C` for the brake light in the middle), whose
`emissiveFactor` `finish()` binds to `lampLight()`. The rear ones ride the trunk's lid.

- **Their strength is the app's** (`lampLights`, from the model's `LightControls.json`): `balsam`
  drops `KHR_materials_emissive_strength`, and a lamp unlit in the model comes with no colour either.
- **They light nothing but themselves**: no glow and no light on the car or the floor. From the
  driving camera the rear ones are a few pixels, and the middle brake light, behind the smoked rear
  glass, barely shows.
- **The white front and red rear lights are on in D, R and N, and in park while someone sits in the
  driver's seat** (`CarCard.lightsOn`), the user's choice over always on. The car streams nothing of
  them: it is how the real ones behave, worked out from `Gear` and `DriverSeatOccupied`, which goes
  off within a minute of leaving the car.
- **`BrakePedal`, `LightsHighBeams`, `LightsHazardsActive` and `LightsTurnSignal` light the rest**, once
  the car is set to stream them; dark until then. The pedal is all there is of the brake lights: the
  real ones also come on under regenerative braking. Nothing tells of the low beams: `lowBeams` is
  for a review alone.
- **All turn signals share one clock** (`indicators`), so the hazards flash together: two redraws a
  flash, only while one is on and the card is live.

## The points

The model names four points for the controls, empty nodes: `POI_Frunk`, `POI_Trunk`,
`POI_ChargePort` and `POI_Lock` (the roof's middle). `CarView` gives each as a `CarPoint`: where it is
on the view (`at`), where it is with its lid shut and open, and whether it faces the camera.

- **Each is handed to its lid as the car loads**: the model has them on the body, where they would
  stay as the lid swings away. The node of the same name without `POI_` takes it.
- **`View3D.mapFrom3DScene` registers no dependency**, so `toView()` is handed what moves its answer,
  the camera's transform and the view's size, for the calling binding to read.
- **They are followed only while a control is in sight** (`pointsFollowed`, `CarCallouts.inSight`) and
  not driving: `CarPoint.node` is null otherwise. Projecting them at each step of the car took two fifths
  of the GUI thread's time in a drive, and at each step of a turn left some forty listeners on the
  transforms read (`../../CLAUDE.md`, *QML ↔ C++ traps*).
- **`outline()` is about the car's upper edge**, for the labels to keep off: ten corners from the
  points' heights and the car's box.

## What it costs the Pi

- **The import merges the car into 26 meshes with a subset per material**, the body and each part
  the model animates (`--optimizeMeshes --optimizeGraph`; an animated node is kept apart by itself):
  the source's 1 081 parts would be as many draw calls, the merged car is 198 a view (287 k
  triangles), twice that parked, with the reflection. Parts whose vertices carry different
  attributes do not merge even with the same material: the parts made for the doors and lids have no
  UV map, which splits each material they share with the rest. The same car with only its doors takes
  66, with nothing that opens, in one mesh, 21. The wheels add a mesh each, and every lamp a subset.
  **The car has no brakes**: a model with discs and calipers took 35 more draw calls a view and 53 k
  more triangles, for parts mostly hidden behind the spokes.
- **Turning the car is held back by its draw calls**, not by pixels or triangles: on the Pi the render thread
  is at 100 % of a core with the GPU no more than two thirds busy, so a smaller picture would gain nothing and
  every part left out does. Turned by a finger there, on the user's own dashboard with everything it has, by night
  and in rain: 28 pictures a second, none over 80 ms after the last. Fed by day: 28 at home, 26 in rain and 33
  without the charger, against 16, 16 and 18 with all of it drawn in both views.
  - **The parts nobody can see with the lids shut are left out** (`insides`), a third of the car's: the insides
    of the frunk, the trunk and the charge port. The import finds them by drawing the car from all round
    (`scripts/find-hidden-parts.py`) and writes them into `Car.qml` (`hiddenParts`), each with the lids that show
    it, and they are drawn from the moment one of those stirs. Not by their names, as some of what is made for a
    lid shows round its edges. An edited `Car.qml` keeps its line; run the script on it by hand after a change of
    its models or materials, as it goes by their order. Without the line all of the car is drawn.
  - **The floor's reflection is gone while the view turns** (`mirrored`), the user's choice, as it is all of the
    car once more; it fades over 180 ms at either end.
- **The import adds levels of detail** (`--generateMeshLevelsOfDetail`), which Qt picks
  by the car's size on screen, each camera with its `levelOfDetailBias`. Counted on the dashboard's
  card (indices drawn, three to a triangle): the full car 862 110; driving 29 061; the reflection,
  at half the size, 41 193 parked. **Parked, the main camera's bias is only 0.03** (692 517): the
  automatic choice opens holes in the windscreen and dents the bonnet, and from 0.04 the painted
  parts take a lesser level one by one, seen as ripples in the doors' highlights. **While the view
  turns or zooms (`turning`) it is 0.1** (457 338), as the car is then drawn again at every step and no
  eye follows a highlight. Both are for the car at its own rest distance and shrink as the camera
  backs off for the charger (`backedOff`): held at 0.03 there, five times as many pixels of the car at
  rest differ from the full one. Driving and in the reflection the two look alike (the driving view's
  car sparkles less, its sub-pixel triangles gone). For an edited `Car.qml` whose model changed only in shape, convert into a scratch folder
  (`--output`) and copy only its `meshes/` over the car's, which keeps the hand edits.
- **The card is live only while it is seen**: the dashboard current, the views not under the
  screensaver and the panel not off (`DashboardView`). Hidden but live, its weather steps draw the
  whole window 30 times a second (measured), and the charging chevrons would step all night.
- **A still car renders nothing.** The `View3D`s draw into their textures only when the scene changes,
  so frames come while a finger turns the car, through a flick's spin and the turn back to the
  front, and while the road runs past it (*Driving*, the car itself in few of them), and stop with them (`frontend_v2/CLAUDE.md`, *Motion that keeps running*). Leaving the
  view mid-spin jumps it home instead of animating off screen.
- **Lit only by a studio it also mirrors: a light probe from an HDR file**, after Tesla's own car
  view (rendered in Unreal Engine): a dark studio with a broad light overhead along the
  car, the sun, so the tops are bright and the sides fall into shade, the roof glass carries a
  reflection from end to end, and the glass shows the cabin. `scripts/gen-car-studio.py` draws it
  into `resources/car/studio.hdr` (committed, 53 KB); `probeExposure` 2.4. Load-bearing:
  - **No lights of its own**, the home charger's lamp by night neither (*The home charger*, which has what one
    costs). A directional light from the front lit the car evenly and flattened the light from above; the
    studio alone also spares the shader a light loop.
  - **The studio turns with the car** (`probeOrientation`, yaw + `frontQuarter`): the overhead
    light stays along the roof from every side. Free: under 1 ms a frame while turning on the dev
    box, as standing. The picture's centre column lies along the car at that rotation — found by
    looking, since how Qt maps an equirectangular probe was not worked out.
  - **The light is long, broad and soft-edged.** A box across the car showed on the glass as a bar
    of light; a round light stopped short and left most of the roof dark; a glow with no edge,
    bright enough to show, greyed all the glass. The side lights and the horizon are faint:
    brighter, they lit the lower doors as brightly as the roof.
  - **`finish()` gives a DAE's materials what it lacks** — it carries no transparency and no
    roughness, so all arrive opaque and as perfect mirrors. The glass and the paint get shaders of
    their own (below). Every other material still at roughness 0 and no metal gets 0.2 if plain, a
    sheen that spreads the studio into soft gradients, and 0.7 if textured (the tyres, the cabin),
    which the sheen turned grey. A glTF export keeps its own roughness.
  - **A studio can be swapped at run time when it is a baked `.ktx`**: a swap of
    `lightProbe.source` drew the car as a fresh start does. An `.hdr` that Qt filters itself kept
    part of the first probe's cube map, so a swapped-in studio still showed the old one's shapes
    on the glass.
  - **On white paint a reflection barely shows**: the filmic tonemap squeezes it against the body's
    own white, so the glass carries the effect; a coloured paint shows it plainly. A small sun
    disc's glint did not show at all.
  - **The kit's `balsam` filters the HDR into its cube map at build time**
    (`qt_add_lightprobe_images`), and the car loads `qrc:/resources/car/studio.ktx`: 16.7 MB,
    under 1 MB compressed in the binary. Left to Qt, the filtering ran on the GPU at every start:
    11–21 ms on the dev box, 30 s on the Pi, with the GUI thread waiting on it and the first login
    timing out. So every machine that builds needs the kit's `balsam` (the Windows and WSL kits
    have it; the Pi is cross-built), and a changed studio shows only after a rebuild.
    `ProceduralSkyTextureData` is no alternative: it regenerates its texture on the GUI thread at
    every property set (220 ms on the dev box for a tinted sky), and a `sourceItem` texture is
    refused as a probe.
  - **The probe needs desktop OpenGL 3.2 or OpenGL ES 3.0**, which is why the Pi draws on ES
    (`../../CLAUDE.md`, *OpenGL ES on the Pi*); below that the car draws black.
- **The paint and the glass are shaders of their own** (`resources/car/paint.frag`, `glass.frag`),
  `CustomMaterial`s that `finish()` puts in place of the model's, fitted against the Tesla app's
  render of the car: a deep, nearly pure blue (the hood `#011F4E`, its highlights `#2153A8`) and
  smoked windows. Qt's `PrincipledMaterial` could not draw that paint, two ways (Qt 6.12, read in
  its shader source):
  - **Its probe reflection is `light × (F·a + b)`, and `b`, about 0.09, is white whatever the
    paint**, so a saturated metal greys wherever it mirrors the overhead light. The paint's flake
    layer mirrors the studio through its colour alone, darkening toward its edges (`edgeFlop`), under
    a clear coat with a Schlick Fresnel of 4 %.
  - **Its clear coat takes the paint away by `1 − pow(N·V, fresnelPower)`**, about 94 % on a flank
    seen at 55°: the old paint drew black but for the parts facing the camera, and a white paint
    mid-grey. Qt's documentation describes `clearcoatFresnelPower` the other way round.
  - **The glass is Qt's own, worked out as its shader does it**, so that it can be two glasses: one
    material in the model covers the windows and the headlight covers. The windows are smoked
    (0.9 opaque, `windowTint` 0.5 dimming the reflection toward the glass's dark colour, the only
    way to dim Qt's white term, which `specularAmount` leaves alone); the headlight covers are the
    glass from `lampFrom` 0.7 along the car toward the nose (the windscreen starts near 0.45),
    placed by the car's length in the model's own space, which `framing.measure()` hands each glass
    material. The bought model has all its glass in one part (`Object_20.002`), so it cannot be told
    apart by name; a glTF export with its own headlight material would not need the place rule.
    The covers' colour, `#353840`, is fitted by eye to how Qt's glass drew them at 0.8 opacity:
    the same numbers in `glass.frag` drew them darker, for a reason not worked out.
  - Their numbers sit in `CarView`'s two `Component`s, the paint's colour in `Car.qml`. Qt builds
    both shaders at the car's first draw, as it does the road's; the Pi's cost is not measured.
- **The floor's reflection is a second view of the same scene** (`mirror`), from a camera mirrored
  below the floor: turned upside down by `resources/shaders/carreflection.frag` it is the reflection
  the real camera would see, faded out below the wheels (`floorLine`, worked out from the pitch
  rather than asked of the view, whose camera transform can be a step behind). It shares the car's
  meshes and materials — a second draw of the car, at half the view's size and without MSAA, in
  the car's lesser detail (levels of detail, above) — at 55 % strength,
  fading out over 30 % of the view's height below the wheels, and renders, as the car does, only
  as the car changes, and not while the view turns (`mirrored`, above).
  - **The scene is a node of its own (`stage`) that both views import**, Qt's way of sharing one
    scene. Owned by the main view and imported by the mirror declared before it, it drew in neither
    view — nothing at all, with no warning.
  - **The mirror is shown by a `ShaderEffect` from its own texture**, and lies itself in an item
    clipped to nothing. Through a layer of its own it was a frame late, and every change of the car
    redrew the whole window twice. OpenGL's texture begins at the bottom
    row, which the shader is told (`fromBottom`). Hidden, or at opacity 0, a `View3D`
    renders nothing, so its texture stays empty.
- **A faint pool of light on the floor**, a round textured quad 1.9 car lengths across at opacity
  0.14, as Tesla's car stands on a lit floor; the card shows no beams or rays (the user's choice).
  It and the snow are in a view of their own under the car's (*Nasu on the floor*).
- **A soft shadow from a textured quad** under the car, turning with it, instead of a shadow map:
  a lit ground would hide the card behind, and a shadow map is redrawn at every turn.
- **MSAA**, `antialiasingQuality: Medium`, which asks for 2 samples; Mesa's V3D driver
  multisamples only at 4, which the Pi therefore draws, in its tile memory.
