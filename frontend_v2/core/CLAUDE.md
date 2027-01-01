# `frontend_v2/core/` — the C++ core and QML singletons

The QML faces of several singletons here are noted in `../items/settings/CLAUDE.md`.

**Every QML type here is registered in `main.cpp`** (`qmlRegisterSingletonInstance`,
`qmlRegisterType`, `qmlRegisterUncreatableType`), not with `QML_ELEMENT`: the generated registration
includes the header by its bare name, which the `core/…` include path does not resolve.

## `GraphSeries` — `graphseries.{hh,cpp}`

The data half of every graph (`../items/history/HistoryGraph.qml`, #83): M4 decimation, the step or
linear path, its trace into plot pixels (a `QPolygonF`, which `PathPolyline` takes as it is), the y
envelope and the inspect lookups. QML keeps the gestures, axes, transforms and draw-in.

- **Series arrive as point lists, bound property to property.** `History.points`,
  `Trips.seriesPoints` and Charging's `points` are `QList<QPointF>`, which a binding hands over in
  O(1) (100 binds of 30 000 points: 0.2 ms); a JS array of `Qt.point`s converts point by point
  (4–9 ms for the same), so no source builds one — only the Järjestelmän tila graphs, ~300 points
  every 2 s.
- **`snapshot()` takes the bound list as what is drawn and answered for**, on a load or a live tick;
  a list bound in between changes nothing until then.
- **Bindings follow `revision`.** `valueAt()`, `extraValueAt()` and `fitY()` are invokables, which
  register no dependency, so HistoryGraph's wrappers read `revision` first. `rebuild()` bumps it
  before tracing, so the paths are traced in the axes the new y-fit chose.

## `SpectrumLevels` — `media/spectrumlevels.{hh,cpp}`

The data half of the spectrum (`../items/media/MediaSpectrum.qml`, #83), one per drawing — the Media
view's and the equalizer's. While `live` it retains `Media`'s spectrum — `MediaData` counts its
watchers, since one view's instance is going as the other's comes — and applies the rise and fall
(`Theme.spectrumRise` / `spectrumFall`) and the 1-2-1 blur. `Media.spectrum` is C++ only; no QML
reads the frames.

- **A list model, a row per band with its `level`**, so a frame updates each bar's own value and no
  list crosses into QML: at 120 frames a second, a quarter less GUI-thread time than bars indexing a
  list property.
- **The line is SVG cubics built in C++** (`path`, for `PathSvg`), not a sampled polyline: the Shape
  took half as long again on ~470 points as on the 39 cubics, and the polyline's joins speckled the
  translucent glow. Built only with `tracePath` (the line style), and again on a resize.

## `SoftLight` — `media/softlight.{hh,cpp}`

The backdrop's drifting light (`../items/media/MediaBackdrop.qml`, on the dashboard and the Media
view), one small picture of half floats worked out on the CPU at each step (80 × 50 cells for the
window, 0.2 ms on the dev box in a release build) and stretched over the item.

- **Not drawn by the GPU, in place or through a layer.** In place its four gradients were 1.8 of the 5
  million pixels every redraw of the dashboard shaded, whatever it was for; through a layer, each step
  redraws the window twice (`../CLAUDE.md`, *Motion that keeps running*). The picture is within 4 levels
  of 255 of the gradients drawn in place, nearly everywhere within 1.
- **Opaque where it can be** (`base`, the flat colour under it, laid into the picture): Qt Quick draws
  opaque things front to back, so neither the rectangles under it nor, under the map, the light itself
  are shaded, a fifth of the pixels of a redraw of the dashboard. The dashboard takes `base` away while
  the climate switch's wave shows, which paints by the light's transparency (`climatewave.frag`).
- **It is a texture provider**, and the map's rounded corners (`../items/tesla/TeslaMap.qml`) are filled
  from it. A `ShapePath.fillItem` is placed by the texture's own size, so a small one needs a
  `fillTransform` that stretches it (`stretched()`), or the fill shows the wrong part of it. An opaque
  light is the corners' only coat: over the flat colour's, the edge is covered twice and hardens.

## `MotionTimer` — `motiontimer.{hh,cpp}`

What steps motion that goes on for minutes (`../CLAUDE.md`, *Motion that keeps running*): the backdrop's
drift, a charge's chevrons, the weather round the 3D car, the pulse along the charger's cable, a radar
loop's crossfade. All that run share one timer, at the shortest `interval` among them, so a step may come
sooner than asked: motion goes by the milliseconds `step` gives, never by a fixed amount a step.

## `Media` — `media/mediadata.{hh,cpp}`

The now-playing state and its cover. The backend sends the cover's URL (`MEDIA_STREAM_IMAGE_URL`,
#84) and each display fetches it, so no download runs in the backend's Spotify poll or in a
connecting display's snapshot.

- **A disk cache keeps covers across restarts** (`<GenericCacheLocation>/Tesla-Homedash/covers`,
  50 MiB) and a request **prefers it** (`PreferCache`): a cover URL names one picture for good —
  Spotify's are content hashes, Nelonen's a file and a size — and both CDNs send lifetimes of months
  to years anyway.
- **Up to 10 decoded covers stay in memory** by URL (`m_covers`, served as `image://media/<hash>`),
  with their k-means colours, decoded together on a worker. A URL already there shows at once — the
  snapshot after a reconnect, the next track off the same album, the item a skip brings. **A load is
  never cancelled**: one the display has moved past lands in memory and is shown only if it is still
  the current item's (`m_item.cover`). A failed or stalled fetch (20 s without a byte) keeps the shown
  picture and logs a warning. Eviction is least recently used, never the shown, wanted or neighbour
  covers; a radio's lap of stations fits.
- **A skip shows at the tap** (`skip()`), from the buttons and the swipe alike: title, artists,
  duration, cover and its colours move to the item known to lie that way, and the progress to 0.
  Until the backend answers with `MEDIA_COMMAND_DONE`, its reports only fill `m_reported`, since they
  tell of the tracks on the way; the answer counts only when it carries the latest skip's number, so
  a burst never shows the ones between. `settleSkip()` then shows what was reported: nothing new when
  the guess was right, the old item when the skip failed, the cover sliding back the other way. No
  answer in 10 s, or a lost connection, settles it too. A skip to an item not known, or from one,
  shows nothing but `coverWaits` until then.
- **Play and pause show at the tap too** (`pausePlay()`), by the same numbered commands and answer:
  `MEDIA_IS_PLAYING` only fills `m_reportedPlaying` meanwhile. The display sends the state it wants,
  not a switch, so two quick taps cannot cross with a state the backend has yet to see.
- **The play order** is `m_upcoming` and `m_played` either side of `m_placed`. `moveTo()` moves along
  them by title and artists, whoever caused the change, and gives the way it went (`coverDirection`):
  a skip from the phone or a track ending moves them as a tap does. For Spotify they are the queue's
  head and the tracks seen to play since it took over. An item in neither, after a jump from the phone
  or several skips past the known ones, empties both: a guess that is wrong slides in and out again,
  which is worse than a cover that waits. For the radio `m_upcoming` is the ring of the other stations, its last the previous one.
- **Covers are loaded ahead**, five forward and three back, so a skip finds its own in memory.
- **Back over 5 s into a Spotify track starts it over**: a seek to 0, decided here from what the
  display shows, not by the backend.
- **What plays next** is asked for (`requestNext()`, `MEDIA_GET_NEXT`), and answered to this display
  alone (`backend/src/media_service/CLAUDE.md`). `MediaCover.qml` asks while its view is current:
  at once when nothing is known to be next, and 3 s into each Spotify track, since the queue can lag
  a track change. The *Seuraavaksi* card (`../items/media/MediaUpNext.qml`) asks again `askAheadMs`
  (6 s) before it is due at `Theme.mediaUpNextLeadMs` (20 s, fixed by choice: the card's only setting
  is its switch), catching a song queued meanwhile. An ask during a skip waits for its end, and an
  answer that arrives during one is dropped and asked for again: there is no telling which side of the
  skip it was read on. The card drops 1 s before the end, on a timer armed from each progress update,
  so it is gone before the next track arrives and the cover slides; it keeps its own copy while it
  drops, and loads its cover with a QML `Image`, outside the cache above.

## `QmlNetworkFactory` — `qmlnetworkfactory.hh`

The QML engine's network access, which every `XMLHttpRequest` and http(s) `Image` goes through (the
radar, the lightning, the road cameras): a 30 s transfer timeout, which Qt's default manager lacks,
so a stalled request ends as an error (an XHR's status 0) instead of hanging. Map tiles are not
covered — they go through the Qt Location plugin's own manager.

## `LightningLayer` — `weather/lightninglayer.{hh,cpp}`

The lightning over the radar loop (`../items/weather/RadarLayer.qml`, #83), drawn on the GPU: it
parses FMI's response (`load`) and keeps the strikes in `area`, the view the frames were fetched for.

- **Quads are built only when the strikes, the area or the loop change, and when `project` puts them
  in the camera of the moment** — RadarLayer's `placeStrikes()`, at each map rest and every 1.5 s
  while it moves; in between the item is carried with the map like a frame. 10 000 strikes rebuild in
  under a millisecond of scene-graph sync.
- **A loop step builds nothing.** One quad per strike serves four passes in drawing order — the
  earlier frames' outlines, their crosses, then the shown frame's — and a step only changes the frame
  the shaders (`resources/shaders/lightning.*`) compare each strike's slot with; a quad its pass does
  not draw collapses to a point. A pass's outlines all go down before its crosses, so a cluster's
  crosses do not cut each other. The cross is a distance field (two round-capped strokes) with a
  one-pixel soft edge.
- **A strike's slot is the frame whose 5 minutes end at or after it**; the newest frame also takes
  those since it, and one at or before the loop's start is in none. Earlier frames fade by their own
  age.

## `ServerClient` — `serverclient.{hh,cpp}`, `scram.{hh,cpp}`, `credentialstore.{hh,cpp}`

The one socket to the backend (QML `Server`), **TLS 1.3 with a login in front** (#64; the exchange
is `backend/src/auth_service/CLAUDE.md`). Until the backend answers `AUTH_RESULT ok`, every frame is
handled here and nothing is emitted — `connected` stays false, so no data model ever sees a session
that has not logged in.

- **Nothing but the login goes out before it is done.** `sendPacket` drops what a model sends until
  the session, as while disconnected, and the login's own messages go straight to the socket
  (`sendJson`). The backend takes only the login's next message there and refuses anything else as
  `protocol`, which put the Pi on the password prompt when the Trips view asked for its trips as the
  dashboard connected. Dropped rather than held, so no car command goes out late. **A saved login
  refused as `protocol` is tried again** on the 10 s reconnect, never answered with the password
  prompt: no password mends it, and the panel may be one nobody can reach to type one.

- **The certificate is checked by hash, never by a CA.** `QueryPeer` takes it unvalidated (it is
  self-signed by design; Qt still emits `sslErrors`, and nothing listens). Its SHA-256 is SCRAM's
  channel binding at a password login and, once that succeeds, the **pin** stored beside the token. A
  connection whose certificate is not the pinned one sends no token: the password is asked for again,
  and the SCRAM exchange proves the new certificate.
- **The login prompt is a state, not a dialog this class opens.** `authState`, `authMessage`,
  `loginBusy` and `loginPromptVisible` drive `items/settings/BackendLoginPrompt.qml`; `login()`,
  `dismissLoginPrompt()` and `showLoginPrompt()` are the whole API. **While a password is needed
  there is no reconnect loop**: `requireLogin()` closes the socket and `login()` opens the next one.
  With no password on the backend it retries every 10 s, since setting one restarts the backend, and
  logs that once.
- **PBKDF2 runs on a `QtConcurrent` worker** (seconds on a Pi); the password is moved into the worker
  and dropped there. `scram.cpp` mirrors the backend's `scram.py` — change both together — and
  refuses a challenge under 100 000 rounds, so a man in the middle cannot ask for a cheap key.
- **A socket error aborts the socket.** A clean end of session (a revoked login, a shutdown) sends a
  TLS close_notify, which arrives as `RemoteHostClosedError` while the socket stays *connected* —
  `disconnected` never comes. `onError` aborts, and both paths end in the one `connectionLost()`.
- **`CredentialStore`** keeps `{deviceId, token, certSha256}` per `host:port` in
  `frontend_credentials.json`, 0600 from the first byte (the permissions go on `QSaveFile`'s temp
  file before the write). Not the settings file, which is not a secret, and not the OS keyring, which
  is never unlocked on a kiosk that logs in by itself. A refused token (revoked, expired, the password
  changed) is forgotten.

## `PairedDisplays` — `paireddisplays.{hh,cpp}`

The Ylläpito › Näytöt list (#64), with `revoke(id)`. It holds no copy it edits: the rows are the
backend's `AUTH_DISPLAYS`, broadcast after a login, a revoke and a display connecting or leaving.
Asked for when the card is built, and again on reconnect once asked. This display is the row whose
`id` is `Server.deviceId`; revoking it is how this display logs out.

## `Settings` — `settings.{hh,cpp}`

One QML singleton fronting **both** halves of the Options view:

- **Local settings** — schema from the bundled `:/config/settings.json`, overrides persisted with
  `QSaveFile` (atomic; the Pi loses power without a shutdown). `values` is a **`QQmlPropertyMap`**,
  whose per-key change notification is what makes `app/Theme.qml`'s bindings re-evaluate. Only
  *overridden* keys are written, so a default changed in a later release still reaches existing
  installs.
- **Backend settings** — the `CONFIG_SCHEMA` document, never edited optimistically: the backend
  re-broadcasts the authoritative schema after each accepted write.

`groups` merges both, tagging each subsection `origin: "local" | "backend"`, so one delegate family
renders everything. **Construction order in `main.cpp` matters**: `Settings` is built **before**
`AppConfig`, which reads `savedValue()` for `backendHost` / `backendPort` / `screensaverTimeoutMin`
— a user override must beat the environment. The socket does not exist yet then, so the `CONFIG_*`
wiring waits for `attachServer()`.

**The two schemas merge by group id** (`rebuildGroups()`), so one sidebar section can hold
subsections from both:
- **`config/settings.json` is the canonical section list** — order, label and icon come from it,
  which is why `electricity` and `tesla` appear there with empty `sections`: placeholders that place
  and name a backend-only section, hidden while it has no subsections.
- A backend group the local schema does not know is **appended**, not dropped.
- `origin` is per **subsection** (the *sovellus* / *palvelin* badge on each card), because a section
  can mix the two.
- `sectionsOf()` also reads a group with a bare `settings` array as one subsection, so mismatched
  halves still render.

**Two restart tiers, both derived, not latched.** `restartPending` covers restart-tier *backend*
settings, `appRestartPending` restart-tier *local* ones (`backendHost` / `backendPort`, read once by
`AppConfig`). They restart different processes, so the banner names which and has a button per
pending one. Each is "the current value differs from the **baseline** the running process consumed",
so reverting a value clears the banner. The backend baseline is seeded **insert-if-absent** — the
schema is re-broadcast after every accepted write, and taking its value as the baseline would erase
the difference the banner reports — and dropped only when the schema's **`startedAt`** changes: that
tells "the backend restarted" from "the socket reconnected", which the schema's content cannot, since
it reports `config.json`, not what each service read at construction.

An `action` row that `invokeAction` does not handle itself emits **`actionRequested(key)`**, which
`SettingsView` routes — so the backend owns the Spotify exchange while the consent UI stays a view
concern, with `Settings` knowing neither.

**`restartApp()` quits with exit code 42**, the backend's code, so the `Restart=on-failure` unit
relaunches it. It calls `QCoreApplication::exit()`: unwinding `exec()` closes the socket and flushes
cleanly. On the embedded target this is the only way to restart the dashboard (fullscreen, no
keyboard), which is also why no bare "quit" is offered. The Kartta card's `clearMapCache` ends in it,
after deleting the tile folder (`items/tesla/CLAUDE.md`, *The basemap*).

**A JS object written from QML arrives as a `QJSValue`** inside `setValue`'s `QVariant`, which
`QJsonValue::fromVariant` turns into null — the home location's write would clear it — so `setValue`
converts it to a `QVariantMap` first.

## `App` — `appconfig.{hh,cpp}`

Startup configuration from the environment / `.env` (its header lists the variables). The OpenGL
context is `main.cpp`'s: Qt's default, or OpenGL ES where desktop OpenGL is below 3.2, as on the Pi
(`../CLAUDE.md`, *OpenGL ES on the Pi*). The climate wave is built for contexts with no float
layers (`../items/tesla/CLAUDE.md`).

## `Geocoder` — `map/geocoder.{hh,cpp}`

Address search and reverse lookup for the *Koti* dialog (`../items/settings/CLAUDE.md`). It is C++
because **Nominatim's usage policy wants a User-Agent naming the application**, which QML's
`XMLHttpRequest` may not set, and **at most one request a second**: a request waits its turn and a
newer one replaces any still waiting (`m_generation` drops a reply nobody wants). One result per
distinct address — Nominatim answers the building, its entrance and a shop in it separately.
Searches are limited to Finland, where the weather and the road cameras are. The home's timezone is
added by the backend (`backend/src/config_service/CLAUDE.md`, *Location and timezone*).

## `Probe` — `connectionprobe.{hh,cpp}`

Backend reachability for `items/settings/BackendProbeStatus.qml` (#36). **Deliberately not
`ServerClient`**, which owns the live session and reconnects forever — the opposite of what a
validation check may do. It connects, waits 3 s, reports `reachable` / `unreachable` with the
socket's own error text ("Connection refused" and "Host not found" are different problems) and
closes; a success aborts the instant it connects. Plain TCP: a connect to the TLS port answers the
question, and the backend drops the unfinished handshake silently.

## `Photos` — `screensaverphotos.{hh,cpp}`

The screensaver's photo folder, **fixed** at `<GenericConfigLocation>/Tesla-Homedash/screensaver`
and created at startup; the backend's `usb_import_service` copies into the same path
(`screensaver_dir()`), so neither half makes it configurable. `count` is kept live by a
`QFileSystemWatcher`, debounced 500 ms since a copy fires an event per file. `imageNameFilters` is
the one extension list: `ScreenSaver.qml` plays with it and the backend copies the same set.

## `CarModel` — `carmodel.{hh,cpp}`

Where the dashboard's 3D car is: `source` is `Car.qml` in the fixed folder
`<GenericConfigLocation>/Tesla-Homedash/car`, or empty, looked for once at startup. The model is
bought and kept out of git and the binary; the import and the folder are `../items/car/CLAUDE.md`.
`maskSource` is the import's `mask/CarMask.qml`, which hides Nasu behind the car's parts,
`chargerSource` is the home charger's `ZappiStation.qml` in `…/Tesla-Homedash/charger` beside it,
found the same way (`../items/car/CLAUDE.md`, *The home charger*).

## `UsbImport` — `usbimport.{hh,cpp}`

The photo import from a USB stick. The backend does every step
(`backend/src/usb_import_service/CLAUDE.md`); this side sends the user's choices and exposes the
`USB_IMPORT_STATE` document. Fenced like `SpotifyDevice`: every request carries `m_flowId`, a state
with any other value is dropped, and `close()` advances the epoch so a state in flight cannot reopen
the dialog. A lost connection ends the flow with an error rather than a dialog waiting forever.

## `Display` — `screenpower.{hh,cpp}`

Panel power-down (#35), a step beyond the screensaver, which keeps the backlight on for its photos.
**It runs no process**: this side owns only the countdown, being the only side that sees touch; the
`wlopm` call is `display_service`'s (`backend/src/display_service/CLAUDE.md`). `off` and `available`
are *reported* by the backend over `DISPLAY_POWER_STATE`, never assumed, so a host with no wlopm
answers `available=false` and the toggle has nothing to drive. Activity reaches it through
**`IdleWatcher::activity()`**, so both timeouts share one definition of "the user is here"; its own
filter on the window only swallows (below). Its settings are pushed from `Main.qml` (`Binding` on
`Display.enabled` / `.timeoutMs`), as the screensaver timeout is for `Idle`, which makes them live.

- **`DISPLAY_POWER_STATE`'s second byte is `on`**, the opposite sense of `m_off` — read the other way
  round, a lit panel looks dark forever (#44).
- **Wakes from activity are throttled to one per `kWakeRetryMs` (2 s)** while the panel is reported
  off: activity fires per input event, so a wake that keeps failing (wlopm blocked by a VNC server, a
  failed startup power-on) would otherwise send a request — and spawn a `wlopm` — per touch move. A
  working wake answers in milliseconds, so the throttle never delays one; `wake()` bypasses it.
- **`fault`** mirrors the backend's third state byte (a two-byte payload reads as none); while it is
  `OUTPUT_LOST` the countdown requests no power-off, and `items/settings/ScreenPowerStatus.qml`
  explains it in the Näytönsäästäjä card.
- **A dark panel passes no input on** (#95): the tap that wakes it would also press whatever lies
  under the finger — at night, with the screensaver set aside, a media skip. An overlay
  `MouseArea` cannot stop that: once an item accepts a press, Qt still hands it to the pointer
  handlers beneath (`qquickdeliveryagent.cpp`, `handlersOnly`), and the cover's swipe and the car's
  drag are handlers. So `guardInput()` puts an event filter on the window that swallows each
  stroke — press to last release, touch, mouse or pen, plus wheel and hover — begun while the
  panel is reported off, to its end even once it lights under the finger; a stroke begun lit is
  never cut off. Qt runs the application's filters before an object's own, so `IdleWatcher` has
  counted the tap as activity — the wake, and the screensaver's dismissal — before it is dropped.
  Only while connected: across a lost connection `off` is the word of a backend that may since have
  lit the panel at its start, and a panel swallowing every touch could not be logged in to again.
  Probed offscreen against a fake backend: touch, mouse, an 800 ms hold through the wake, a cover
  swipe and a tap on the screensaver each reached the backend as the wake alone.
- **The views are not drawn on a dark panel, nor until a waking one has settled** (`settled`, which
  `Main.qml` binds the view host's `visible` to). The reference Pi's panel drops its output 1.3 s
  after every wake and brings it back at once. wlroots destroys the dropped `wl_output` 5 s later,
  and Qt binds it only when the GUI thread gets to it: a first frame that built 91 shaders for 18 s
  bound one that was gone (`invalid global wl_output`), a protocol error, which ends the process.
  So `settled` goes false with the panel and true again 2 s after it lights, or 1 s after the last
  screen change if that is later; a screen change on a lit panel starts the 1 s too. Shaders can
  still hold up the first frame, but with no output change waiting behind it. Across a lost
  connection a touch brings the views back, as `off` may be stale (above). A host whose panel is
  not switched (`available` false) never unsettles.
- **Disarming (`enabled` false) wakes only a dark panel**: the Media view's hold (`Main.qml`,
  `../items/util/CLAUDE.md`) disarms and re-arms it at every pause and play.

## `System` — `systemstatus.{hh,cpp}`

The service cards of `items/settings/SystemStatusSection.qml` (#39). It polls `SYSTEM_GET_STATUS`
every 5 s **only while retained**, and **retaining is reference-counted** (`retain()` / `release()`),
not a flag: a screen being built and one being torn down overlap (a section switch, a rebuilt
Loader), and a flag set by the newcomer was cleared by the one leaving. Each consumer retains while
visible and releases exactly once (`syncPoll()`). The document stays an opaque `QVariantMap` on
purpose — a dashboard, not a contract — so a metric, service or setting added on the backend needs no
C++ change. `openLog(service, label)` fetches one card's warning/error list (`SYSTEM_GET_LOG` →
`logEntries`, `logOpenSince`); a reply for another card, or for a list since closed, is dropped.

## `SystemHistory` — `systemhistory.{hh,cpp}`

The Järjestelmän tila graphs' data. The backend samples continuously
(`backend/src/system_service/CLAUDE.md`); this side fetches every 2 s **only while retained**
(reference-counted like `System`), sending the newest sample's timestamp so a poll moves a sample or
two and a return to the section fetches only what was missed; a `reset` reply replaces the buffer.
Samples are kept as **rows** and handed to QML as **columns** (`series`), because a polyline is built
from a column; `info` carries what changes too rarely to be one. A missing value is **NaN**, the
graph's gap. The buffer is trimmed to the window **plus three intervals**, because the graph slides
each sample in and during the slide its left edge shows what lies just past the window. Unlike
`System` it is typed: the graphs need named columns.

## `Logs` — `logcontrol.{hh,cpp}`

Clearing the app's log files (Ylläpito › Lokit). Each half clears its own: `clear(keepWarnings)`
empties this half's at once (`Logger::clearFiles`, local to wherever the frontend runs) and sends
`LOG_CLEAR` for the backend's. They come back as **one `finished(ok, message)`** with the bytes freed
summed; no backend, or no answer in 15 s, finishes with the frontend's half done and says so.
`ServerClient`'s `localAddress` / `localPort` are how the server card's client list marks
*tämä näyttö*.

## `CarTrack`, `CarMotion` — `tesla/cartrack.{hh,cpp}`, `tesla/carmotion.{hh,cpp}`

Where the maps draw the car (`../items/tesla/CLAUDE.md`). `TeslaData` owns the `CarTrack` and hands
it each fix and heading with the packet's car timestamp, the gear, and each speed as it arrives; it moves the
car along its fixes 1.5 s behind the car, at the speed reported then. Each `TeslaMap` reads it
through a `CarMotion` (`source: Tesla`), and `CurrentDrive` takes each fix into the drawn route once
the car has reached it (`fixAdded`, `reachedChanged`). More in `cartrack.hh`:

- **Neither the arrival nor the car's stamp says when a position was true** — some drives stamp a
  fifth of the fixes 2 s after the last with a second of road, others a second after with two — so
  the car moves at its reported speed along the path's shape, never by the stamps.
- **A correction holds the lag** (over 4 s, a 0.5 s deadband of road, 1 s while standing), the speed
  shown eases toward it over 0.4 s, and the car brakes into the newest fix instead of passing it.
  Replayed over three logged drives, it stalled in at most 0.4 % of the frames and never dashed,
  where a glide of a fixed second toward each new fix stalled in 7–34 % and dashed in up to 30 %.
- **The car's heading is worked out from the path, not read from `GpsHeading`**, which the car is
  asked for only every 10 s: at 1 s it alone took a third of the Teslemetry plan's streaming allowance.
  Each fix gets the way of an arc through it and the two before, turned by 180° in R; the car's own
  heading counts below 1.5 m/s and before the first fix. Replayed over 21 logged drives with a
  heading every 10 s, the arrow was within 4° of the one drawn from a heading every second in nine
  frames out of ten, and over 30° off in 0.2 %, most of them where the fixes themselves jumped;
  the 10 s headings alone were over 30° off in 10 %. `Tesla.heading` is the heading at the newest
  fix, for what draws the car where it last reported to be: read it, never `Tesla.gpsHeading`.
- **`advance(now)` is the one clock**: every `CarMotion` asking in a frame gets the same place, and
  one asked after more than 2 s (no map was live) places the car at once.
- **`CarMotion` steps on a `FrameTicker`** (`../frameticker.hh`, a `QAbstractAnimation` that
  `RoadGeometry` steps on too) while `live`, so the steps fall on the frames; not live, it is
  placed at each arrival and nothing runs. Time is fractional milliseconds (`nsecsElapsed`):
  whole ones stepped the car 16 or 17 ms' worth per frame.
- **`reportedSpeed(now)`** is the speed the car shown runs at then — the one reported 1.5 s
  before — which `RoadFollower` runs the 3D car at; 0 once neither a fix nor a speed has come for
  5 s (`fresh`, `CarMotion.fresh` in QML), as the last speed heard from a feed that stopped would
  run the 3D car, and its plain road, on for good.

## `CurrentDrive`, `PlaceNames`, `Basemap` — `trip/currentdrive.{hh,cpp}`, `map/placenames.{hh,cpp}`, `map/basemapstatus.{hh,cpp}`

The Kartta view's drive under way, the OSM place names, and whether MML's tile service answers
(the maps' fallback to EOX), written up with the maps in `../items/tesla/CLAUDE.md`.

## `Roads`, `RoadGeometry` — `map/roadnetwork.{hh,cpp}`, `map/roadgeometry.{hh,cpp}`, `map/roadmesh.{hh,cpp}`, `map/roadfollower.{hh,cpp}`

The roads under the dashboard's 3D car while it drives (`../items/car/CLAUDE.md`, *Driving*).
`Roads` (`RoadNetwork`) fetches and keeps them; a `RoadGeometry` in `CarView` turns them into a
mesh round the car and puts the car on its road; `roadmesh` (the mesh, the snap) and
`RoadFollower` (the car driven along it) are the plain C++ between, and `map/vectortile` reads
the tiles.

- **OpenFreeMap's vector tiles, not Overpass**: OpenStreetMap's roads in the OpenMapTiles schema,
  free, keyless and unmetered, credited in the README. A car on a road the cache lacks needs the
  tile before it gets there: OpenFreeMap's CDN answered a central-Tampere road tile in 50 ms where
  Overpass's two servers took 13–31 s when they answered — one refused as at capacity, the other
  with a database error. The tile URL names the data's weekly version, so it comes from the
  TileJSON index, asked again when a tile is refused as gone.
- **Fetched once per tile and kept**: zoom 14 (about 1.2 km a side in Finland), the 3 × 3 round the
  car's tile, from the first fix — parked at home, the roads round it are on disk before the
  first drive. Only the roads go on disk (`<GenericCacheLocation>/Tesla-Homedash/roads`, ~15 KB a
  tile against the 270 KB fetched), refreshed after half a year; a daily route costs no request.
- **The mesh is never built per frame**: the roads within 300 m, on a `QtConcurrent` worker, again
  every 120 m or once a burst of tiles has settled (2 s). The vertices are metres west and north of
  the build's origin, and `maproad.vert` turns them into the camera's frame: between builds only
  `viewX`, `viewZ` and `viewHeading` change.
- **The edges are cut line by line, never merged as shapes** (`roadmesh.cpp`, `EdgeLines`): each
  road's two sides, less what runs inside a road it opens into, joined up again at the corners.
  `QPainterPath::simplified` over the stroked roads lost whole sides of roads and left stray half
  circles — against a brute-force outline of 300 places in three Finnish towns, at 57 of them, this
  at one — and took ten times as long. Lane lines are sampled every 2 m and dropped inside a
  crossing road.
- **A change of width is tapered, never capped** (`roadmesh.cpp`, `endOf`, `kTaper`): the widths are
  by class, so one road changes width wherever its class or `oneway` does, and a round end on the
  wider piece stood out as a knob. A plain join narrows the wider road over its last 10 m. At a fork
  the narrower branches start at the wider road's width instead — narrowing that road would pinch it
  just before it parts. Edges, what they hide and lane lines all follow the tapered width; the
  car's lane (`laneOffset`) keeps the class's.
- **Which roads open into each other is `Meeting`'s**: those at one level wherever they touch, and two
  at different levels only round where one ends on the other. Outlined level by level instead, a
  bridge and the road up to it each ended in a half circle there: a full circle across the road at
  either end of every bridge, culvert and underpass. By the same rule a bridge's point over a point
  of the road below is no link (`links`), so the car does not turn off a bridge onto it.
- **Every road's corners are rounded first** (`roadmesh.cpp`, `roundedRoads`): a quadratic curve
  at each point, reaching along each side up to half the line and a reach by class (12 m on a
  minor street, 60 m on a motorway), so OSM's few points round a bend draw no angles. Two pieces
  of one road meeting end to end — an OSM way split, a tile's edge — have their ends made one
  point and share one curve, each taking half (the few centimetres between two tiles' own ends
  made the next curve double back, and both edges were lost for 30 m); at a junction the curve
  keeps within 30 cm of the shared point, so the roads ending there still meet it. The edges'
  corners get 3 m kerbs. The mesh also records each road's length along it and where another road
  meets one of its points (`along`, `links`), the graph `RoadFollower` drives on.
- **The camera trails the car** (`chase()`): its heading follows the car's on a spring of 3/s with
  nothing fed forward — 2r/3 behind through a bend turning r degrees a second, 30° at most — and
  its place on a spring of 3/s fed 85 % of the car's speed, so the car runs 0.1 s of road ahead
  of it, 5 m at most. `viewX`, `viewZ` and `viewHeading` are the frame the roads are drawn in;
  `carX`, `carZ` and `carTurn` place the car in it, in steps too small to see with a signal of their own
  (`carPoseChanged`), as each draws the whole car (`../items/car/CLAUDE.md`, *Driving*). A jump of
  30 m starts the camera over on the car.
- **`travelled` is what the 3D car's wheels roll**: the metres the car shown has gone the way it
  faces, backwards counted off, a jump of 30 m left out.
- **The car drives along its lane by `RoadFollower`** (`roadfollower.hh` has the load-bearing
  points): its path predicted from the roads, never its speed — it runs at the reported speed,
  at the moment `CarTrack` shows, held within a band of where the maps' car lies on the road, and
  at a junction takes the way passing nearest the newest fix. The car shown is its lane averaged
  over 5 m either side, so a junction's corner and a change of lane are a curve while a bend is
  followed within centimetres (a pure-pursuit steer cut bends by a metre). Put on the nearest
  road each frame instead, the car jolted metres sideways and stepped its speed at every fix. Off the roads
  and reversing, `RoadGeometry` shows the maps' car itself; each change between the two, and any
  jump, glides on a critically damped spring, which starts from rest where an exponential ease
  set off at full speed. `snap` finds the road: a candidate within 12 m of its edge and 60° of
  the car's way, the road it was on kept unless another fits clearly better (by 4 m).

## `RouteBands` — `trip/routebands.{hh,cpp}`

A route coloured by speed, as `items/tesla/SpeedRoute.qml` draws it (#83): `Trips.route` and
`CurrentDrive.route`, one each, owned by their model and registered uncreatable. It holds the fixes
and builds the Shapes' geometry, so no fix is ever a JavaScript value.

- **The geometry is GeoFrame's**: EPSG:3857 metres east and south of the first fix (`origin`), the
  projection `GeoFrame.local()` uses, so the frame carries it with the map. A segment goes to the
  band of its two fixes' mean speed; a band's consecutive segments are one run, a `QPolygonF`, and
  `PathMultiline` takes a `QList<QPolygonF>` as it is — O(1), where 30 000 points as JS arrays took
  1.7 ms. The band scheme is the drawer's (`bandCount`, `bandKmh` from `Theme.tripMaxSpeedKmh`);
  nothing is built until it is set.
- **It is a list model whose rows are chunks**, each a Shape in the drawer. A reset (a reply, a trip)
  puts all its fixes in one chunk; fixes appended after it go to chunks of at most 200 segments, a
  row inserted per new chunk — so a live fix has one short chunk processed again however long the
  drive, and a new chunk adds one Shape without rebuilding the others. A row's `revision` role
  changes with its geometry; `runs()` and `casing()` are invokables, so the drawer's bindings read
  `revision` too.
- **`positionAt(t)`** answers the fix nearest a time, with the bearing toward the next, for the Trips
  map's inspect arrow — the reason a fix keeps its `ts`.

## `Recap` — `recap/recapdata.{hh,cpp}`

The Kooste view's month (`views/RecapView.qml`, `items/recap/`), a request and a reply of its own; what
the figures mean is the backend's (`backend/src/recap_service/CLAUDE.md`).

- **`year` and `month` change at the tap, `data` with the answer**, a few seconds later the first time on
  the Pi. Until then, and after a failure, `ready` is false and the view dims what it still shows: it is
  another month's than the title says.
- **Only the reply to the latest request counts**, told by the request it repeats (`asked`). Quick taps
  pass several months, and a failure of one on the way must not be taken for the one on show.
- **The view asks as it is built**, in the background after startup, and each time it opens: the month is
  there at the first opening, and refreshed behind it at the next.

## `TeslaFields` — `tesla/teslafieldeditor.{hh,cpp}`

The telemetry-field table (#29), the `teslaProperties` widget of the backend's *Tesla ›
Telemetriakentät* subsection — which is out of the backend's schema
(`backend/src/tesla_service/CLAUDE.md`), so the singleton sits idle. **It holds no copy it edits**:
`setField()` sends `TESLA_SET_PROPERTY` and the rows re-render from the table the backend broadcasts
after an accepted change, so two open panels can never disagree. A refusal comes back as
`lastError`, naming the view that needs a field's history. Requested when the card is built and on
reconnect once asked.

## `SpotifyAuth` — `spotifyauth.{hh,cpp}`

Spotify re-authorisation (#38): `SpotifyAuthPopup.qml` over the view, `SpotifyAuthDetails.qml` under
the *Tunnistaudu uudelleen* row. `phase` is a plain string (`idle`/`requesting`/`consent`/`done`/
`error`), so QML switches on it with no enum registration. The grant record's `authorizedAt` and
`validUntil` (`backend/src/media_service/CLAUDE.md`) are epoch **ms**, **0 = unknown** — a grant
issued before the record existed has neither date.

- **This side renders no browser and never touches a credential.** The backend opens the consent
  page in the host's real browser and catches the redirect on its own loopback listener; the
  singleton is `begin()`, `cancel()`, and turning `SPOTIFY_AUTH_URL` / `_RESULT` into a phase. The
  popup is a progress dialog that learns only "started" and "finished"; no code or token crosses the
  link. *Peruuta* stays available while the flow runs: a browser that never comes back would
  otherwise strand the dialog.
- **Qt WebEngine is not used, and an embedded `WebEngineView` is a dead end.** Making it pass for a
  real browser — `GALLIUM_DRIVER` for WebGL, `--disable-gpu-compositing`, a `Sec-CH-UA` rewritten
  together with `httpUserAgent` — all worked, and none of it got past Spotify's login gate: an
  embedded user-agent is not supposed to work (RFC 8252 §8.12).
- **The prompt and the progress dialog live in `Main.qml`, not `SettingsView`.** The grant can die
  while any view is on screen, so `SpotifyAuthAlert.qml` is raised over whatever view that is — and
  the flow it starts would have its progress dialog hidden in a settings screen nobody is looking at.
  Both sit **below the screensaver**: a dashboard asleep stays asleep for a prompt that will still be
  there on waking. `alertVisible` is derived in C++ from `needsReauth`, dismissed and
  `phase == "idle"`, so the prompt never stacks under the dialog. Dismissing is sticky until the
  grant works again and then fails afresh (a dashboard nobody can re-authorize right now must stay
  usable), and `begin()` counts as dismissing, so a failed flow does not re-raise the prompt the
  moment its error is closed.
- **`m_flowActive` fences late replies**: a `SPOTIFY_AUTH_URL` arriving after `cancel()` would flip
  the phase back to `consent` and reopen the dialog for an abandoned flow. Set in `begin()`, cleared
  in `cancel()` and on `SPOTIFY_AUTH_RESULT`; the `SPOTIFY_AUTH_STATUS` snapshot is unfenced on
  purpose — it must always apply.

## `SpotifyDevice` — `spotifydevice.{hh,cpp}`

Spotify device identification: `items/settings/SpotifyDevicePopup.qml`, from the *Tunnista laite*
row. The popup lives **inside `SettingsView`**, not `Main.qml`: unlike a grant dying, a scan is only
ever started from this screen.

- **A scan costs a Spotify request every 2 s and silences the radio**, so it must not outlive the
  screen: `SettingsView` cancels it when the view goes away, and `connectedChanged` ends it (phase
  `error`) when the socket drops — otherwise the dialog spins forever on a scan the backend dropped
  with the old `StreamWriter`, a stale device still selectable.
- **Two fences.** `m_flowActive` answers "is a flow running"; the `scanId` epoch
  (`backend/src/media_service/CLAUDE.md`) answers "is this packet THIS flow's". The epoch is
  incremented *before* the first send, so a missing field parsing as 0 never matches a live scan.
- **`configuredStatus` belongs to no flow and is never fenced** — the configured device's
  `SPOTIFY_DEVICE_STATUS`, an opaque `QVariantMap` for `SpotifyDeviceDetails.qml`, handled before the
  fence since the backend broadcasts it after any panel's select. `refreshStatus()` is **throttled to
  one request per 15 s** unless forced: each costs a Spotify device-list call, and the row asking is
  rebuilt whenever its section is shown. It re-asks on reconnect (forced) once anything has asked,
  and drops its pending flag on disconnect — that reply died with the socket, and a flag left set
  would refuse every later unforced refresh.
- **The button row's membership is constant** across a `hasDevice` change, and the guide and detail
  blocks share one container with a floor height: on a touch panel a control that moves between
  reach and tap mis-routes the tap — here onto *Peruuta*, which would kill the scan.

## `Updater` — `appupdate.{hh,cpp}`

In-place app updates: `items/settings/UpdatePanel.qml` as the `appUpdate` widget of a *Päivitys*
subsection, which is **out of `config/settings.json`** until the release-only rework (#56). The
singleton, the banner, the screensaver inhibit and the backend service stay wired, so restoring the
card is one schema entry — first in Ylläpito, which a local subsection gets for free since local
ones fold in first. **This side runs no process**: the backend does the git work, the sync and the
rebuild (`backend/src/update_service/CLAUDE.md`); the singleton picks a channel, shows the opaque
`UPDATE_STATE` map, and restarts the app when told.

- **The channel is `Settings.values.updateChannel`**, read and written by `UpdatePanel`'s own
  segmented control, because the channel decides the verdict beneath it. No schema declares the key,
  so the restored subsection must declare it a `hidden` local setting — otherwise
  `Settings.setValue` treats it as a backend key. #56 removes the channel.
- **The restart is a signal, not a call**: `restartRequested()` is connected in `Main.qml` to
  `Settings.restartApp()`, app-level because a rebuild takes minutes and the user may walk back to
  the dashboard meanwhile. It is fenced on the job's **`startedMs`** — the job keeps being broadcast
  after the flag is set — and NOT on the job id, a per-process counter that restarts at 1 with the
  backend and could swallow a later job's restart.
- **The screensaver and the panel blackout are inhibited while `Updater.busy`**
  (`ScreenSaver.inhibited`, the `Display.enabled` Binding), and `items/settings/UpdateBanner.qml`
  shows *"Älä katkaise virtaa"* over every view: a black screen mid-flash is precisely when a user
  reaches for the plug.
- **`SettingAction` is disabled while a run is in flight**: two of those buttons restart a process;
  the backend vetoes that anyway, but a button that silently does nothing is worse.
- **`UpdatePanel` indexes `Updater.state.channels` directly; there is no `channelInfo()`
  invokable** — a binding on one never re-evaluated, and the card froze on the state from when its
  Loader was built while the sibling bindings kept refreshing.
- **The build's commit is compiled in** as `Updater.buildCommit` (`FRONTEND_V2_BUILD_COMMIT`,
  resolved at each CMake configure, which the build script always runs, and scoped by
  `set_source_files_properties` to the one file that reads it — a target-wide definition would change
  every translation unit's command line per commit and make each update a full C++ rebuild on the
  Pi). HEAD and the running binary differ between a checkout and the restart, exactly when it
  matters; `restartPending` derives the mismatch and the card says so.
