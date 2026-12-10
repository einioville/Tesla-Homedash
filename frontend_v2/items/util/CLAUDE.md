# `items/util/` — shared components

The view switch and the menu's swipe-up strip over every view are in `frontend_v2/CLAUDE.md`.

## `ScreenSaver.qml` and its photo folder

The photos come from one **fixed folder**, `~/.config/Tesla-Homedash/screensaver` (the `Photos`
singleton, `../../core/CLAUDE.md`). It is filled over scp or by the Options view's USB import
(`../settings/CLAUDE.md`). `FolderListModel.folder` binds to `Photos.url`, and the model watches the
folder, so photos copied in appear without a restart. With no photos the screensaver does not start
(`hasPhotos`).

Two measured facts about `FolderListModel` shape it. **An empty `folder` at component
completion does NOT leave the model empty** — it falls back to *the application's working
directory* and lists whatever images sit there — which is why the folder must never be bound to an
empty value. And **`nameFilters` match case-sensitively by default**, so a lowercase-only list
silently skips every `DSC_0042.JPG` a camera writes (measured: 2 of 5 files matched, 4 with
`caseSensitive: false`). The extension list lives once, on `Photos`, because the Options view counts
images with it and a second copy would vouch for photos the screensaver never shows.

`ScreenSaver.inhibited` is held while `Updater.busy`, so the photos never fade in over a live
update (`../../core/CLAUDE.md`, under `Updater`), in night mode (below) and under the Media view's
hold (*Spotify on the Media view holds the screen*, below).

## `NightSchedule.qml` — night mode (Yleinen > Yötila)

A decider with no machinery of its own. With `nightModeEnabled` on and inside the
`nightStartMin`–`nightEndMin` window (local time; a window crossing midnight is the normal case, and
start == end means none) it raises `active`, and `Main.qml` routes it into what already exists: it
**replaces the screensaver settings** — `ScreenSaver.inhibited` holds the screensaver back — and
arms `Display` with `nightWakeMin` as the timeout even when the daytime power-off is off, so the
panel goes straight to off and inherits wake-on-touch, the update inhibit and the `OUTPUT_LOST`
handling (#43). **The screensaver is only held back where `Display.available`**: on a host without
wlopm the panel cannot be powered off, and the screensaver is all there is.

`ScreenPower` restarts its countdown on a timeout change, so the panel goes dark `nightWakeMin`
after the window opens rather than at once. **The window closing counts as a touch**
(`Idle.poke()`): through `Display`'s activity hook that wakes a dark panel whatever the daytime
settings would leave it in. `nowMin` is seeded at construction —
a placeholder 0 would put the window in effect for one tick and poke the panel awake on the way out.

**Home return** (`homeReturnEnabled` / `homeReturnMin`, Yleinen > Navigointi) is a `Timer` in
`Main.qml` that runs only while a view other than the dashboard is current and restarts on every
`Idle.activity()`. It keeps counting under the screensaver, which is what makes the screensaver lift
onto the dashboard. The view menu's auto-pick delay (`menuAutoPickSec`, `frontend_v2/CLAUDE.md`,
*View switching*) sits in the same card.

**Spotify's takeover opens the Media view** (`spotifyAutoOpen`, on by default, in the same card),
also in `Main.qml`: the media type turning Spotify, from the radio or from nothing, which happens
once per Spotify session, so a pause and resume does not count and a Media view left while the
music plays stays left. It holds back in three cases:
- **Someone is using the panel**: a touch (`Idle.activity()`) within
  `Theme.spotifyAutoOpenQuietMs`, 30 s, a fixed value by choice.
- **The Options view's device scan is running** (`SpotifyDevice.flowActive`): re-identifying the
  device already in use takes playback over mid-scan, and leaving the view cancels the scan.
- **The snapshot a (re)connection brings** (3 s from `Server.connected`): it shows a takeover that
  happened earlier, and a backend restart would otherwise turn every display to the Media view.

With home return on as well, the dashboard comes back after its delay like after any other view,
once the music stops (next).

**Spotify on the Media view holds the screen** (#96, `Main.qml`'s `mediaHold`): while Spotify plays
and the Media view is current, there is no screensaver, no power-off — night mode's included, its
short wake time being no reason to blank a now-playing screen — and no home return, so the panel
stays a now-playing display. The radio, which plays for hours, never holds it.
- **Only a screen in sight is held.** Music that starts under the screensaver or on a dark panel —
  the takeover opens the Media view there too — wakes nothing; the hold begins with the tap that
  brings the screen back, once the screensaver has faded (`visible`, not `active`, which the hold
  itself sets: reading that would be a binding loop).
- **A release counts as a touch** (`Idle.poke()`), as the night window's end does, so the
  screensaver, the power-off and the home return each wait their full time from the pause, the
  view switch or the hand-back to the radio. `IdleWatcher` counted on under the hold, and without
  the poke the screensaver would come up at once. The screensaver and `Display` obey `mediaHold`,
  which is set after the poke, so the screensaver never sees the hold gone while `Idle` still says
  idle. No poke when the panel is already off — something else powered it down, and a poke would
  wake it.

## `HoldRepeatArea.qml` — tap to step, hold to repeat

The press area behind every ± button (the climate card's target arrows, `SettingNumber`'s
steppers), so they all behave the same (#48). A tap steps on **release**, so a press that becomes a
drag steps nothing; a hold repeats after a 400 ms delay, and the release ending a hold adds no
extra step (a naive `onClicked` + running `Timer` steps twice on any slightly long tap).
`canStep` false stops the repeat and swallows the tap, so a held button stops at its limit instead
of hammering it. `finished()` fires once per press however it ended, for callers that batch steps:
**`SettingNumber` must**, because every settings write is a disk write (`../settings/CLAUDE.md`),
whereas the climate arrows can send every step — `Vehicle.plus_temp` only moves the local setpoint
and nothing reaches the car until climate is next toggled.

## Shared motion and controls — use these, don't re-draw them

Five pieces exist so every future control moves and responds the same way. Their timings are
`Theme` tokens (*Motion*), so retuning one retunes every use.

- **`ToggleSwitch.qml`** — the on/off switch. `checked` in, `toggled()` out; the caller writes the
  value wherever it lives and the knob follows `checked`, whoever changed it. On a change the
  knob's **leading edge runs to the far end first** (`switchStretchDuration`), making it a pill
  across the track, then the tail follows (`switchSettleDuration`) and it is a circle again. The
  two edges are separate properties animated in sequence from wherever they are, so a second tap
  mid-change turns the knob around instead of jumping it. It never animates at construction.
  Sized with `trackWidth` / `trackHeight` (`touchMargin` widens the press area of a small one —
  `TeslaFieldTable`'s compact switch). It does not fade itself when disabled: the settings row
  already fades, and a second fade on top would leave it at about a sixth of full opacity.
- **`Reveal.qml`** — content that appears **slides out from under the item above it**, set back
  (`revealSetBackScale` / `revealSetBackOpacity`), then comes forward to level; hiding folds it back.
  The box grows from 0 to `fullHeight` while the content travels down from one full height above,
  clipped to the box — so in a Column it emerges from the shared edge and pushes everything below
  down. Clipping is what makes "under" work without drawing anything on top: the settings cards are
  translucent and rows have no background to hide behind. **Imperative on purpose**:
  `show(delay)` / `hide(delay)` / `snap(shown)`, because only the caller knows the order — the
  domino stagger (`revealStagger`) is the caller ranking what appeared in one change
  (`SettingsPane`'s `card.animateShown()`). Children go inside; they lay out at `fullHeight`.
  **It needs a delegate that outlives the change** — a Repeater recreating its items on every model
  update leaves nothing to animate (`../settings/CLAUDE.md`, *Rows survive a write*).
- **`ElasticFlickable.qml`** — a vertical Flickable with soft ends: dragged past the top or bottom it
  follows at half the finger's distance (measured in Qt 6.11's `qquickflickable.cpp`), a fast flick
  overshoots, and on release it springs back over `reboundDuration`. `VerticalFlick` rather than
  the default, so a short page still gives under the finger and never moves sideways. Use it for
  any scrolling page in place of a bare Flickable. (A ListView is its own Flickable: give it the
  same `boundsBehavior` and `rebound` to match.)
- **`WheelStepArea.qml`** — mouse wheel → value steps, the wheel's counterpart to
  `HoldRepeatArea` with the same contract (`settled()` in place of `finished()`):
  `stepped(direction)` per notch (120 units, touchpad deltas added up), `settled()` once the wheel
  has been still for `settleDelay`. Lay it over the whole control: `acceptedButtons: Qt.NoButton`
  lets presses and drags through, and it accepts every wheel event it gets, so the page does not
  start scrolling when the value hits its limit. A disabled control disables it too, and then the
  wheel scrolls the page as usual.
- **`ReleaseVelocity.qml`** — the speed a drag is let go at, for deciding whether a release is a
  flick: `start(position)` on press, `move(position)` per move, `release(position)` gives px/s.
  It measures over only the last `window` (100) ms, so a finger that stops before lifting releases
  at rest — the speed of the last move event would still read as a flick after a pause, and move
  events arrive in bursts whose 1 ms gaps are spikes of thousands of px/s. The view switch's three
  gestures use it (`../../CLAUDE.md`, *View switching*).

## `PagedCard.qml` — a card swiped between pages

The dashboard's top-right card: the 3D car (`../car/CarCard.qml`) and the household's grid power,
now and per phase over the past hour (`../charging/GridPhaseGraph.qml`). The pages are its children, each laid over the whole card;
a sideways drag along the bottom strip (`stripHeight`, the car's bottom stats' height) moves them under
the finger, a flick or a release past halfway lands on the next, and the ends give at a third of the
finger's way. `PageDots` in the strip say which page shows — the Weather view's days card uses the
same dots for its three days shown. `page` is set as the drag is let go, so a page's `isCurrent`
(the host binds it to `page`) turns off as it slides out: the car stops its timers and the phase
graph stops taking the stream. Only the shown page, and while they move its neighbour, are visible.

- **Each page keeps its own input above the strip** — CarCard's handlers sit in an item that stops at
  its footer, and the phase graph passes `inputBottomInset` to `HistoryGraph`, whose inspect overlay
  ends there. Otherwise a page's handler sees the press too and takes the drag over: the car's
  DragHandler did, the strip's DragHandler approving the take-over. **The card cannot gate it**: on Qt
  6.12 a clipping item's `containmentMask` does not keep presses from its children — delivery skips
  them by the item's rectangle ("outside rectangular bounds" in `qt.quick.pointer.localization`).
  Checked standalone: a MouseArea inside a `clip` item whose mask contains no point was pressed by
  touch and by the mouse.
- **The phase graph is `HistoryGraph` with `axesInside`**: Qt Graphs' axes are hidden — a hidden
  axis gives up its labels' room but still draws its line, so `lineVisible` goes with it — and the
  graph draws its own along the plot's left and bottom edges, ticks crossing them and each label just
  inside — a value level with its tick, a time over its own — so the plot keeps the card but for its
  title, the power now and 10 px for the ticks. A label that
  would crowd the corner, leave the plot or land on the dots (`labelsKeepClear`, bound to the card's
  `dotsRect`) is left out, its tick kept. Three lines, each with its glow (`extraSeries` entries with
  `glow`, traced by `GraphSeries` as the main glow is) at a lower `glowOpacity`, since they overlap.
  **`holdEnds` is off**: the main line is not held from its first reading back to the window's left
  edge, as a value held until now would be — the Zappi's readings are samples, and a line drawn over
  the time before the first showed readings nobody took, the main line flat across the hour while
  the extra lines drew nothing from one reading. Each line spans its own readings, and one reading
  draws no line until the next. **The lines are steps** (`lineMode: "step"`, which the extra lines
  follow too): a reading holds until the next poll's, a minute later — what the power did between
  two polls is unknown, and a straight line would claim it ramped. The colours
  (`Theme.gridPhaseColors`) are red, green and blue brightened to read on the dark card, every pair
  told apart under colour-blindness (checked with a palette validator; `Theme` says why the green is
  the lightest), and follow the phase, never its place in the list. `live` stays off: the pulsing now-dot is an endless
  animation, which would redraw the whole dashboard every frame; idle, the page draws no frames
  (measured, 0 in 4 s). The y-axis rests on 0 (`zeroBased`) and its top fits what is in view.
- **The power now is the last poll's**: the large total is the grid power the Zappi itself reports
  (`Charging.gridPowerW`), not the phases' sum. Every value reads "—" once its reading is older than
  three polls (`myenergi.pollIntervalSeconds`, up to 15 minutes, so never a fixed age), which a 15 s
  `Timer` checks while the page shows: with the charger or the backend gone nothing else would
  change, and the last numbers would stand as the power now.
- **The data is `Charging`'s** (`../../core/charging/chargingdata.hh`): `startPhases()` asks for the
  past hour of `GridPowerL1`…`L3` (`CHARGER_GET_HISTORY`) and extends each phase from the stream's
  `CHARGER_GRID_PHASES` (`backend/src/myenergi_service/CLAUDE.md`), a point a poll, kept even when
  unchanged: a line ends at its last reading and would stop short of now.

## `MarqueeText.qml` — a line too long for its place

The media title and artists on the dashboard card and the Media view. A line that fits stands
still at its `horizontalAlignment`; one that does not rests at its start, the cut end faded rather
than elided, and every `marqueeRestDuration` scrolls one loop — a copy following `gap` behind, so
it ends where it began — at `marqueeSpeed` line heights a second, so large and small lines read at
the same pace. The rest is a `Timer` and only the scroll a `NumberAnimation`, so a resting line
costs no frames (`../../CLAUDE.md`, *Motion that keeps running*); a `PauseAnimation` in a
sequence would redraw the window all through the rest. `active` gates the start of a scroll (the
callers pass their view's `isCurrent` and `Media.isPlaying`), as does the effective `visible`, so
nothing scrolls under the screensaver. The fade is a `MultiEffect` mask over a gradient, with
`RoundedImage`'s threshold and spread (smoothstep over the mask's alpha); the near edge's fade
follows the offset, so it grows in as the line leaves its start and is gone again as the copy
arrives.

## Frosted glass — `GlassPanel.qml`, `FrostLayer.qml`

**One container, one source of frost.** `GlassPanel` is the glass everything sits on — the
notification pill, the map panels, a dialog over a map, the Media view's next-track card, the
graph's inspect readout: a dark tint, a rim and a highlight over its part of a `FrostLayer`
(`frost`, with `backdropOrigin` the panel's top-left in the layer's source item). A `FrostLayer` is
the only thing that makes frost: its backdrop captured at a quarter of its size and blurred once, in
the notification glass's tone, from which each panel cuts its part with
`resources/shaders/glassfrost.frag` (the rounded rectangle, a one-pixel soft edge) — three render
targets per backdrop however many panels share it, and a texture lookup per panel. A panel never
captures or blurs on its own; one with no `frost` is the glass alone (the graph's readout, whose
backdrop would be its own ancestor). A FrostLayer is declared beside its backdrop, never inside it:
a capture of an item that holds the panels would hold the panels too. One per backdrop: the Kartta
view's panels share one and its dialogs have another, blurring further and darker
(`Theme.dialogFrost*`); the dashboard's map controls share one, live only while they show, and its
dialogs frost all of the dashboard (`surface`); the Sää view's radar bar has one and its dialogs
another; the notification pill frosts the whole view host while it shows; the next-track card
frosts the Media view's `backdrop` item (every layer under the player and nothing over it) for the
last 20 s of a track.

**A FrostLayer rebuilds itself** — capture, blur and output thrown away and made anew — each time
it goes live and every `Theme.glassRebuildMs` (60 s) while live. The reason is Qt's: an effect holds
a link to the provider of each texture it reads, and when that provider is destroyed Qt drops the
link and never looks it up again (`QSGRhiShaderEffectNode::handleTextureProviderDestroyed`; it looks
again only when the effect's source *property* changes or its node is rebuilt, not on a resize).
The effect then samples a transparent dummy, with no warning, until the app restarts. That is how
the glass went clear for good on the dev box (the Kartta layer menu 2026-10-18, the Sää radar bar
2026-10-24), through map drags, resizes and view switches. What destroyed the provider was never
found: nothing in the app does, and offscreen neither random view switching nor a watcher on every
provider caught one dying. A rebuild links everything afresh, so a lost link lasts a minute at
most, or until its view is opened again. Measured offscreen: a provider released the way Qt
releases one turns the glass dark (`glassfrost.frag` draws the frost opaque), and a rebuild, a view
switch and the timer each bring it back; the first frame after a rebuild is already frosted; a
rebuild costs 0.36 ms of GUI thread on the dev box; memory settles after a few hundred rebuilds
(measured over 3000).
