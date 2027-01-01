#ifndef FRONTEND_V2_PROTOCOL_HH
#define FRONTEND_V2_PROTOCOL_HH

#include <QByteArray>
#include <QDataStream>
#include <QIODevice>
#include <QJsonDocument>
#include <QJsonObject>
#include <QList>
#include <QPointF>
#include <QString>
#include <QtEndian>
#include <QtGlobal>

#include <optional>

/**
 * Binary protocol constants + outbound framing — the frontend mirror of
 * backend/src/utils/protocol.py. Keep the two in lockstep: these byte values
 * are the contract between the asyncio backend and this client. All multi-byte
 * integers on the wire are big-endian.
 *
 * Inbound frames are reassembled and stripped in ServerClient; outbound ones
 * are built with frame() below.
 */
namespace protocol {

// Tesla-data framing (both directions)
inline constexpr quint8 MSG_TERMINATE = 0x03;
inline constexpr quint8 MSG_STREAM = 0x04;

// Media stream + control bytes
// The cover's URL; MediaData fetches and caches the picture (#84).
inline constexpr quint8 MEDIA_STREAM_IMAGE_URL = 0x13;
inline constexpr quint8 MEDIA_STREAM_NAME = 0x15;
inline constexpr quint8 MEDIA_STREAM_PROGRESS = 0x16;
inline constexpr quint8 MEDIA_STREAM_DURATION = 0x17;
inline constexpr quint8 MEDIA_SKIP = 0x18;           // F->B: request(4B), the command's own number
inline constexpr quint8 MEDIA_SKIP_BACKWARD = 0x19;  // F->B: request(4B)
inline constexpr quint8 MEDIA_PAUSE_PLAY = 0x1A;     // F->B: request(4B) + playing(1B)
inline constexpr quint8 MEDIA_IS_PLAYING = 0x1B;
inline constexpr quint8 MEDIA_SET_PROGRESS = 0x1C;
inline constexpr quint8 MEDIA_STREAM_ARTISTS = 0x1D;
inline constexpr quint8 MEDIA_STREAM_TYPE = 0x1E;
// The spectrum of what is playing: a display that shows it says so (WATCH, on(1B)) and
// gets count(1B) + count*level(1B) frames, low to high frequency.
inline constexpr quint8 MEDIA_SPECTRUM_WATCH = 0x1F;
inline constexpr quint8 MEDIA_SPECTRUM = 0x20;
// What plays next: GET_NEXT (empty) asks, NEXT answers to the asker with count(1B) + count *
// (name, artists, cover URL, each len(2B) + UTF-8, + duration_ms(4B)): the head of Spotify's
// queue, or every radio station from the next one round to the current.
inline constexpr quint8 MEDIA_GET_NEXT = 0x21;
inline constexpr quint8 MEDIA_NEXT = 0x22;
// Answers a skip or a pause/play with its number, after everything it changed has been sent.
inline constexpr quint8 MEDIA_COMMAND_DONE = 0x23;   // B->F: request(4B)

// Media-type byte values carried inside MEDIA_STREAM_TYPE payloads
inline constexpr quint8 MEDIA_TYPE_RADIO = 0x01;
inline constexpr quint8 MEDIA_TYPE_SPOTIFY = 0x02;

// The Weather view's document: status(1B) + len(4B) + UTF-8 JSON (protocol.py).
inline constexpr quint8 WEATHER_VIEW = 0x36;

// Tesla command bytes (frontend -> backend)
inline constexpr quint8 TESLA_SWITCH_CLIMATE_STATE = 0x60;
inline constexpr quint8 TESLA_MINUS_TARGET_TEMP = 0x61;
inline constexpr quint8 TESLA_PLUS_TARGET_TEMP = 0x62;

// The Options view's telemetry-field table (issue #29). JSON bodies; status bytes
// are CONFIG_STATUS_*.
inline constexpr quint8 TESLA_GET_PROPERTY_TABLE = 0x63;    // F->B: (empty)
inline constexpr quint8 TESLA_PROPERTY_TABLE = 0x64;        // B->F: status(1B) + len(4B) + JSON {properties}
inline constexpr quint8 TESLA_SET_PROPERTY = 0x65;          // F->B: len(4B) + JSON {id, field, value}
inline constexpr quint8 TESLA_SET_PROPERTY_RESULT = 0x66;   // B->F: status(1B) + len(4B) + JSON {ok, id, field, value, message}

// The car's lock and lids: the state wanted, not a switch (protocol.py).
inline constexpr quint8 TESLA_CAR_COMMAND = 0x67;           // F->B: part(1B, CAR_*) + on(1B), 1 to lock or to open
inline constexpr quint8 TESLA_CAR_COMMAND_DONE = 0x68;      // B->F: part(1B) + accepted(1B), to the sender only
inline constexpr quint8 CAR_LOCK = 0x01;
inline constexpr quint8 CAR_FRUNK = 0x02;
inline constexpr quint8 CAR_TRUNK = 0x03;
inline constexpr quint8 CAR_CHARGE_PORT = 0x04;

// History request/response (the History view): the backend replies to this
// client only (not a broadcast).
inline constexpr quint8 TESLA_GET_GRAPH_PROPERTIES = 0x70;  // F->B: request graphable-property list (empty)
inline constexpr quint8 TESLA_GRAPH_PROPERTIES = 0x71;      // B->F: count(2B) + per property id/unit/category/line_mode (len(2B)+UTF-8) + zero_based(1B)
inline constexpr quint8 TESLA_GET_HISTORY = 0x72;           // F->B: range_code(1B) + id(len(2B)+UTF-8) + start_ms(8B) + end_ms(8B)
inline constexpr quint8 TESLA_HISTORY = 0x73;               // B->F: id(len(2B)+UTF-8) + status(1B) + count(4B) + count*(ts_ms(8B)+value(8B double))

// Trip request/response (the Trips view). Contiguous with the History codes and,
// like them, a request/response pair — the backend replies to this client only.
// A trip's natural key is its start_ms, echoed in TRIP_DETAIL so a stale reply
// (after switching trip) can be discarded.
inline constexpr quint8 TRIP_GET_LIST = 0x74;    // F->B: start_ms(8B) + end_ms(8B)
inline constexpr quint8 TRIP_LIST = 0x75;        // B->F: req_start_ms(8B) + req_end_ms(8B) + count(2B) + count*(start_ms(8B) + end_ms(8B) + distance_km(8B double))
inline constexpr quint8 TRIP_GET_DETAIL = 0x76;  // F->B: start_ms(8B) + end_ms(8B)
inline constexpr quint8 TRIP_DETAIL = 0x77;      // B->F: trip_id(8B) + status(1B) + count(4B) + count*(ts_ms(8B) + lat(8B double) + lon(8B double) + speed_kmh(8B double))
inline constexpr quint8 TRIP_GET_WEEK_COUNTS = 0x78;  // F->B: num_weeks(2B) + num_weeks*(week_start_ms(8B) + week_end_ms(8B))
inline constexpr quint8 TRIP_WEEK_COUNTS = 0x79;      // B->F: num_weeks(2B) + num_weeks*(week_start_ms(8B) + trip_count(2B))

// Per-trip stats + graph (the Trips-view detail panel). Same request/response
// convention: replied to this client only, trip_id (== start_ms) echoed so a stale
// reply (after switching trip) is dropped. TRIP_SERIES also echoes the property id.
inline constexpr quint8 TRIP_GET_SUMMARY = 0x7A;  // F->B: start_ms(8B) + end_ms(8B)
inline constexpr quint8 TRIP_SUMMARY = 0x7B;      // B->F: trip_id(8B) + status(1B) + start_ms(8B) + end_ms(8B) + 7*double(8B): distance_km, avg_speed, max_speed, energy_wh, wh_per_km, start_soc, end_soc
inline constexpr quint8 TRIP_GET_SERIES = 0x7C;   // F->B: start_ms(8B) + end_ms(8B) + id(len(2B)+UTF-8)
inline constexpr quint8 TRIP_SERIES = 0x7D;       // B->F: trip_id(8B) + id(len(2B)+UTF-8) + status(1B) + count(4B) + count*(ts_ms(8B)+value(8B double))
// The drive under way (the Kartta view's route layer): trip_id 0 = none.
inline constexpr quint8 TRIP_GET_CURRENT = 0x7E;  // F->B: (empty)
inline constexpr quint8 TRIP_CURRENT = 0x7F;      // B->F: TRIP_DETAIL's body

// MyEnergi (Zappi) charger live stream (backend -> frontend broadcast). A sequence of
// (sub_id(1B) + value) pairs; each fixed-width sub_id implies its value width. The
// variable-width ones carry their own count (CHARGER_GRID_PHASES, 1B) or length
// (CHARGER_RAW_JSON, 4B).
inline constexpr quint8 CHARGER_STREAM = 0x50;
inline constexpr quint8 CHARGER_STATUS = 0x51;            // uint8 (CHARGER_STATUS_*)
inline constexpr quint8 CHARGER_PLUG_STATUS = 0x52;       // uint8 (CHARGER_PLUG_*)
inline constexpr quint8 CHARGER_MODE = 0x53;              // uint8 (CHARGER_MODE_*)
inline constexpr quint8 CHARGER_CHARGE_POWER = 0x54;      // float64 W
inline constexpr quint8 CHARGER_SESSION_ENERGY = 0x55;    // float64 kWh
inline constexpr quint8 CHARGER_SUPPLY_VOLTAGE = 0x56;    // uint16 V
inline constexpr quint8 CHARGER_GRID_POWER = 0x57;        // float64 W (+import/-export)
inline constexpr quint8 CHARGER_GENERATED_POWER = 0x58;   // float64 W (solar/PV)
inline constexpr quint8 CHARGER_SUPPLY_FREQUENCY = 0x59;  // float64 Hz
inline constexpr quint8 CHARGER_L1_PHASE = 0x5A;          // uint8
inline constexpr quint8 CHARGER_GRID_PHASES = 0x5B;       // count(1B) + count*float64 W, L1 first
inline constexpr quint8 CHARGER_LIGHT = 0x5C;             // uint8 (CHARGER_LIGHT_*)
inline constexpr quint8 CHARGER_FAULT = 0x5D;             // uint8: the zappi's own fault number, 0 none, 255 no number
inline constexpr quint8 CHARGER_RAW_JSON = 0x5F;          // len(4B) + UTF-8 JSON (full raw Zappi payload)

// CHARGER_LIGHT enum: what the light on the charger's front shows, by the zappi's own key
inline constexpr quint8 CHARGER_LIGHT_UNKNOWN = 0;
inline constexpr quint8 CHARGER_LIGHT_OFF = 1;        // no car connected
inline constexpr quint8 CHARGER_LIGHT_CONNECTED = 2;  // pink
inline constexpr quint8 CHARGER_LIGHT_GREEN = 3;      // green: charging on green power alone
inline constexpr quint8 CHARGER_LIGHT_GRID = 4;       // white: charging from the grid alone
inline constexpr quint8 CHARGER_LIGHT_MIXED = 5;      // yellow: charging on both
inline constexpr quint8 CHARGER_LIGHT_COMPLETE = 6;   // blue
inline constexpr quint8 CHARGER_LIGHT_ERROR = 7;      // red

// CHARGER_STATUS enum (maps pymyenergi Zappi.status)
inline constexpr quint8 CHARGER_STATUS_UNKNOWN = 0;
inline constexpr quint8 CHARGER_STATUS_PAUSED = 1;
inline constexpr quint8 CHARGER_STATUS_CHARGING = 2;
inline constexpr quint8 CHARGER_STATUS_COMPLETED = 3;
// CHARGER_PLUG_STATUS enum
inline constexpr quint8 CHARGER_PLUG_UNKNOWN = 0;
inline constexpr quint8 CHARGER_PLUG_DISCONNECTED = 1;
inline constexpr quint8 CHARGER_PLUG_CONNECTED = 2;
inline constexpr quint8 CHARGER_PLUG_WAITING = 3;
inline constexpr quint8 CHARGER_PLUG_READY = 4;
inline constexpr quint8 CHARGER_PLUG_CHARGING = 5;
inline constexpr quint8 CHARGER_PLUG_FAULT = 6;
// CHARGER_MODE enum
inline constexpr quint8 CHARGER_MODE_UNKNOWN = 0;
inline constexpr quint8 CHARGER_MODE_FAST = 1;
inline constexpr quint8 CHARGER_MODE_ECO = 2;
inline constexpr quint8 CHARGER_MODE_ECO_PLUS = 3;
inline constexpr quint8 CHARGER_MODE_STOPPED = 4;

// Charging-losses / month request/response + charger telemetry history (the Charging
// view). All replied to this client only.
inline constexpr quint8 CHARGING_GET_LIST = 0x80;    // F->B: start_ms(8B) + end_ms(8B)
inline constexpr quint8 CHARGING_LIST = 0x81;        // B->F: req_start(8B)+req_end(8B)+count(2B)+count*(start(8B)+end(8B)+charger_kwh(8B))
inline constexpr quint8 CHARGING_GET_SUMMARY = 0x82; // F->B: start_ms(8B) + end_ms(8B)
inline constexpr quint8 CHARGING_SUMMARY = 0x83;     // B->F: session_id(8B)+status(1B)+start(8B)+end(8B)+11*double (…, end_soc, cost_eur, avg_price_eur_per_kwh)
inline constexpr quint8 CHARGING_GET_MONTH = 0x84;   // F->B: (empty)
inline constexpr quint8 CHARGING_MONTH = 0x85;       // B->F: status(1B) + 13*double (charger_kwh, car_kwh, wasted_kwh, efficiency_pct, car_wh_per_km, charger_wh_per_km, driving_kwh, km_month, session_count, total_charge_s, charging_cost_eur, home_grid_kwh, home_cost_eur)
inline constexpr quint8 CHARGER_GET_HISTORY = 0x86;  // F->B: range_code(1B)+id(len(2B)+UTF-8)+start(8B)+end(8B)
inline constexpr quint8 CHARGER_HISTORY = 0x87;      // B->F: id(len(2B)+UTF-8)+status(1B)+count(4B)+count*(ts(8B)+value(8B double))

// Live Nord Pool spot price broadcast (the Charging view's current-price tile).
// Status 0 => no price (fields NaN), else 1. spot is raw wholesale €/kWh,
// allIn the VAT+margin estimate; hourStartMs is the UTC start of the priced hour.
inline constexpr quint8 SPOT_PRICE_STREAM = 0x88;    // B->F: status(1B)+hour_start_ms(8B)+spot(8B double)+all_in(8B double)

// The Kooste view's month (RecapData). Year 0 asks for the month going on.
inline constexpr quint8 RECAP_GET_MONTH = 0x8A;      // F->B: year(2B) + month(1B)
inline constexpr quint8 RECAP_MONTH = 0x8B;          // B->F: status(1B) + len(4B) + UTF-8 JSON (recap.py month_recap(), plus first, current, asked)

// Runtime configuration (the Options view): a request/response pair plus two
// commands. Both JSON bodies are len(4B) + UTF-8 (the CHARGER_RAW_JSON idiom)
// because the schema is variable-shaped and these packets are rare. A successful
// CONFIG_SET replies CONFIG_SET_RESULT to this client AND broadcasts a fresh
// CONFIG_SCHEMA to every client, so a second frontend refreshes its values.
inline constexpr quint8 CONFIG_GET_SCHEMA = 0x90;  // F->B: (empty)
inline constexpr quint8 CONFIG_SCHEMA = 0x91;      // B->F: status(1B) + len(4B) + UTF-8 JSON
inline constexpr quint8 CONFIG_SET = 0x92;         // F->B: len(4B) + UTF-8 JSON {"key","value"}
inline constexpr quint8 CONFIG_SET_RESULT = 0x93;  // B->F: status(1B) + len(4B) + UTF-8 JSON
inline constexpr quint8 CONFIG_RESTART = 0x94;     // F->B: (empty) — ask the backend to exit for systemd
inline constexpr quint8 HOST_REBOOT = 0x95;        // F->B: (empty) — reboot the host; a refusal arrives as CONFIG_SET_RESULT

// CONFIG_* status byte: 0 = failure (schema unavailable / value rejected, nothing written).
inline constexpr quint8 CONFIG_STATUS_ERROR = 0;
inline constexpr quint8 CONFIG_STATUS_OK = 1;

// History request range codes (also used as literals by the QML RangeSelector)
inline constexpr quint8 HISTORY_RANGE_1H = 0;
inline constexpr quint8 HISTORY_RANGE_1D = 1;
inline constexpr quint8 HISTORY_RANGE_1M = 2;
inline constexpr quint8 HISTORY_RANGE_CUSTOM = 3;
inline constexpr quint8 HISTORY_RANGE_1W = 4;

// MSG_STREAM value-type tags (select the payload encoding of a Tesla field)
inline constexpr quint8 VALUE_TYPE_FLOAT = 0;   // double (8B)
inline constexpr quint8 VALUE_TYPE_STRING = 1;  // length(2B) + UTF-8
inline constexpr quint8 VALUE_TYPE_BOOL = 2;    // uint8 (1B)
inline constexpr quint8 VALUE_TYPE_DICT = 3;    // sequence of double(8B) — Location = lat, lon

// ── Spotify re-authorisation ───────────────────────────────────────────────
// The backend opens the consent page in the host's browser, catches the redirect
// and performs the token exchange; this side only starts a flow and hears the
// outcome.
inline constexpr quint8 SPOTIFY_AUTH_STATUS = 0xA0;
inline constexpr quint8 SPOTIFY_AUTH_GET_URL = 0xA1;
inline constexpr quint8 SPOTIFY_AUTH_URL = 0xA2;
inline constexpr quint8 SPOTIFY_AUTH_RESULT = 0xA4;

// ── Spotify device identification (the "Tunnista laite" flow) ──────────────
// Writes config.json's spotifyDeviceId from the dashboard: the backend stops any
// other playback, polls Spotify for what is playing on ANY device and streams the
// hit back, and this side posts the id the user confirmed. SPOTIFY_DEVICE_STATE is
// sent to the SCANNING CLIENT ONLY (send_to), not broadcast. Both JSON bodies use
// the len(4B) + UTF-8 shape CONFIG_* / SPOTIFY_AUTH_* already use.
//
// Every packet in this group carries a "scanId" — a monotonic epoch the FRONTEND
// generates per scan (it is the side that knows when a new flow began) and the
// backend stores on the scan and echoes back. Without it a reply already in
// flight from a cancelled scan repopulates the dialog of the scan that replaced
// it, and the user saves the previous device. A missing field parses as 0 on
// both sides, which never matches a live scan; a SELECT whose epoch is stale is
// refused rather than applied.
inline constexpr quint8 SPOTIFY_DEVICE_SCAN_START = 0xA5;  // F->B: len(4B) + UTF-8 JSON {"scanId"}
inline constexpr quint8 SPOTIFY_DEVICE_SCAN_STOP = 0xA6;   // F->B: (empty)
inline constexpr quint8 SPOTIFY_DEVICE_STATE = 0xA7;       // B->F: status(1B) + len(4B) + UTF-8 JSON {scanId,scanning,message,device,track,current}
inline constexpr quint8 SPOTIFY_DEVICE_SELECT = 0xA8;      // F->B: len(4B) + UTF-8 JSON {"deviceId","scanId"}
inline constexpr quint8 SPOTIFY_DEVICE_RESULT = 0xA9;      // B->F: status(1B) + len(4B) + UTF-8 JSON {ok,message,deviceId,deviceName,scanId}
// The configured device's standing for the "Tunnista laite" row. Outside the scan
// family: no scanId, since it describes config.json rather than a flow. Replied to
// the requester, and broadcast after a successful SELECT.
inline constexpr quint8 SPOTIFY_DEVICE_GET_STATUS = 0xAA;  // F->B: (empty)
inline constexpr quint8 SPOTIFY_DEVICE_STATUS = 0xAB;      // B->F: status(1B) + len(4B) + UTF-8 JSON {configured,id,name,type,detected,isRestricted,reason}

// Leading status byte on every B->F packet above (auth and device alike).
inline constexpr quint8 SPOTIFY_AUTH_ERROR = 0;
inline constexpr quint8 SPOTIFY_AUTH_OK = 1;

// ── System status (the maintenance dashboard) ──────────────────────────────
inline constexpr quint8 SYSTEM_GET_STATUS = 0xB0;
inline constexpr quint8 SYSTEM_STATUS = 0xB1;
// The Järjestelmän tila graphs: sampled by the backend all the time, fetched
// incrementally while the graphs are on screen.
inline constexpr quint8 SYSTEM_GET_HISTORY = 0xB2;  // F->B: since_ms(8B, signed) — 0 = everything
inline constexpr quint8 SYSTEM_HISTORY = 0xB3;      // B->F: status(1B) + len(4B) + UTF-8 JSON {…, reset, samples[]}
// One service card's warnings and errors, for its list dialog.
inline constexpr quint8 SYSTEM_GET_LOG = 0xB4;      // F->B: len(4B) + JSON {"service"}
inline constexpr quint8 SYSTEM_LOG = 0xB5;          // B->F: status(1B) + len(4B) + JSON {service, label, entries[]}
// The app's own log files (Ylläpito > Lokit). Each half clears its own.
inline constexpr quint8 LOG_CLEAR = 0xB6;           // F->B: len(4B) + JSON {"keep": "warnings" | "none"}
inline constexpr quint8 LOG_CLEAR_RESULT = 0xB7;    // B->F: status(1B) + len(4B) + JSON {ok, freedBytes, message}

// ── Display power ──────────────────────────────────────────────────────────
// This side decides WHEN (it sees the touch events); the backend does the actual
// switching, because system calls belong to the backend.
inline constexpr quint8 DISPLAY_SET_POWER = 0xC0;
inline constexpr quint8 DISPLAY_POWER_STATE = 0xC1;
// DISPLAY_POWER_STATE's third byte. Optional on the wire: a two-byte payload
// reads as NONE.
inline constexpr quint8 DISPLAY_FAULT_NONE = 0;
inline constexpr quint8 DISPLAY_FAULT_REFUSED = 1;
inline constexpr quint8 DISPLAY_FAULT_OUTPUT_LOST = 2;

// ── App update ─────────────────────────────────────────────────────────────
// Updates the checkout both halves run from: fetch, move the working tree to a
// target commit, re-sync the backend's dependencies, rebuild this binary, then
// restart both. The BACKEND does all of it — every step is a system call — and
// this side only picks a channel, shows progress and restarts itself when told.
//
// UPDATE_STATE is a BROADCAST and doubles as the progress channel: a run in
// flight is the document's "job" object. That is deliberate. A Spotify device
// scan belongs to the panel that started it, but an update rewrites the
// installation every panel is running, so a second dashboard has to see it
// happening rather than be free to start its own — and one that connects
// mid-update gets the whole picture from its on-connect snapshot.
inline constexpr quint8 UPDATE_GET_STATE = 0xD0;  // F->B: len(4B) + JSON {"fetch": bool}
inline constexpr quint8 UPDATE_STATE = 0xD1;      // B->F: status(1B) + len(4B) + JSON, broadcast
inline constexpr quint8 UPDATE_APPLY = 0xD2;      // F->B: len(4B) + JSON {"channel","commit"}
inline constexpr quint8 UPDATE_CANCEL = 0xD3;     // F->B: (empty)

// ── Screensaver photo import from USB ──────────────────────────────────────
// The backend lists the USB drives, mounts the chosen one and copies the images
// in its tesla_homedash_screensaver folder into the screensaver folder; this side
// only runs the dialog. Every request carries this side's flow epoch and every
// USB_IMPORT_STATE echoes it, so a late reply from a closed dialog is dropped.
inline constexpr quint8 USB_IMPORT_LIST = 0xE0;   // F->B: len(4B) + JSON {"flowId"}
inline constexpr quint8 USB_IMPORT_SCAN = 0xE1;   // F->B: len(4B) + JSON {"flowId","device"}
inline constexpr quint8 USB_IMPORT_START = 0xE2;  // F->B: len(4B) + JSON {"flowId","device"}
inline constexpr quint8 USB_IMPORT_CLOSE = 0xE3;  // F->B: len(4B) + JSON {"flowId"}
inline constexpr quint8 USB_IMPORT_STATE = 0xE4;  // B->F: status(1B) + len(4B) + JSON, flow client only

// ── Login (issue #64) ──────────────────────────────────────────────────────
// The connection is TLS 1.3, and until the display has logged in ServerClient
// handles every frame itself: the backend opens with AUTH_HELLO, this side
// answers with its remembered token or a SCRAM-SHA-256-PLUS exchange, and only
// an AUTH_RESULT with ok=true makes the session (and `connected`) live.
// backend/src/auth_service/CLAUDE.md has the whole exchange.
inline constexpr quint8 AUTH_HELLO = 0xF0;            // B->F: status(1B) + len(4B) + JSON {"passwordSet"}
inline constexpr quint8 AUTH_TOKEN = 0xF1;            // F->B: len(4B) + JSON {"deviceId","token"}
inline constexpr quint8 AUTH_SCRAM_START = 0xF2;      // F->B: len(4B) + JSON {"message"}
inline constexpr quint8 AUTH_SCRAM_CHALLENGE = 0xF3;  // B->F: status(1B) + len(4B) + JSON {"message"}
inline constexpr quint8 AUTH_SCRAM_PROOF = 0xF4;      // F->B: len(4B) + JSON {"message","name"}
inline constexpr quint8 AUTH_RESULT = 0xF5;           // B->F: status(1B) + len(4B) + JSON {"ok","reason",
                                                      //   "message","retryAfter"?,"serverFinal"?,
                                                      //   "deviceId"?,"token"?,"name"?}
inline constexpr quint8 AUTH_GET_DISPLAYS = 0xF6;     // F->B: (empty)
inline constexpr quint8 AUTH_DISPLAYS = 0xF7;         // B->F: status(1B) + len(4B) + JSON {"displays"},
                                                      //   to the requester and broadcast on a change
inline constexpr quint8 AUTH_REVOKE = 0xF8;           // F->B: len(4B) + JSON {"id"}

// AUTH_RESULT "reason" values (protocol.py AUTH_REASON_*).
inline constexpr char AUTH_REASON_TOKEN[] = "token";
inline constexpr char AUTH_REASON_PASSWORD[] = "password";
inline constexpr char AUTH_REASON_NO_PASSWORD[] = "noPassword";
inline constexpr char AUTH_REASON_THROTTLED[] = "throttled";
inline constexpr char AUTH_REASON_BINDING[] = "binding";
inline constexpr char AUTH_REASON_PROTOCOL[] = "protocol";

// Receive-side defensive cap. NOTE the deliberate asymmetry: the backend caps a
// single message at 1 MB (MAX_MSG_SIZE in protocol.py), but this client tolerates
// up to 16 MB before treating the length prefix as corrupt and resetting the
// stream. This is intentional receive-side headroom — do not "fix" it to 1 MB.
inline constexpr qint64 MAX_PACKET_LENGTH = 16 * 1024 * 1024;

/**
 * Wraps a message in the wire format: [4B big-endian length][1B type][payload].
 * Length covers the type byte plus the payload. Mirror of protocol.py frame();
 * the single place outbound framing is built on the frontend.
 */
inline QByteArray frame(quint8 msgType, const QByteArray &payload = QByteArray()) {
    const quint32 bodyLength = static_cast<quint32>(1 + payload.size());

    QByteArray out;
    out.resize(4);
    qToBigEndian<quint32>(bodyLength, out.data());
    out.append(static_cast<char>(msgType));
    out.append(payload);
    return out;
}

/**
 * The body of a JSON request: len(4B) + compact UTF-8 JSON, which protocol.py
 * parse_json_body() reads.
 */
inline QByteArray jsonRequestBody(const QJsonObject &object) {
    const QByteArray json = QJsonDocument(object).toJson(QJsonDocument::Compact);
    QByteArray body(4, Qt::Uninitialized);
    qToBigEndian<quint32>(static_cast<quint32>(json.size()), body.data());
    body.append(json);
    return body;
}

/** A JSON reply as protocol.py json_frame() builds it: status(1B) + len(4B) + UTF-8 JSON. */
struct JsonReply {
    quint8 status = 0;
    QJsonObject body;
};

/**
 * Reads a JSON reply, or nothing when the payload is shorter than its header,
 * its declared length runs past the payload, or the body is not a JSON object.
 * Bytes past the declared length are ignored.
 */
inline std::optional<JsonReply> readJsonReply(const QByteArray &payload) {
    if (payload.size() < 5) {
        return std::nullopt;
    }
    const quint32 length = qFromBigEndian<quint32>(payload.constData() + 1);
    // 64-bit so a huge declared length cannot wrap.
    if (static_cast<qint64>(payload.size()) < 5 + static_cast<qint64>(length)) {
        return std::nullopt;
    }
    QJsonParseError error{};
    const QJsonDocument doc =
        QJsonDocument::fromJson(payload.mid(5, static_cast<qsizetype>(length)), &error);
    if (error.error != QJsonParseError::NoError || !doc.isObject()) {
        return std::nullopt;
    }
    return JsonReply{static_cast<quint8>(payload.at(0)), doc.object()};
}

/**
 * Writes a len(2B) + UTF-8 string, the shape of every property id on the wire.
 * (`stream << QByteArray` would write a 4-byte length instead.)
 */
inline void writeString(QDataStream &stream, const QString &text) {
    const QByteArray raw = text.toUtf8();
    stream << static_cast<quint16>(raw.size());
    stream.writeRawData(raw.constData(), static_cast<int>(raw.size()));
}

/** Reads a len(2B) + UTF-8 string; false when the payload ends first. */
inline bool readString(QDataStream &stream, QString &out) {
    QIODevice *device = stream.device();
    if (device->bytesAvailable() < 2) {
        return false;
    }
    quint16 length;
    stream >> length;
    if (device->bytesAvailable() < length) {
        return false;
    }
    QByteArray raw(length, Qt::Uninitialized);
    stream.readRawData(raw.data(), length);
    out = QString::fromUtf8(raw);
    return true;
}

/**
 * The TESLA_GET_HISTORY / CHARGER_GET_HISTORY body: range(1B) + id + start_ms(8B) +
 * end_ms(8B). The bounds count only for HISTORY_RANGE_CUSTOM.
 */
inline QByteArray historyRequestBody(quint8 rangeCode, const QString &id, qint64 startMs,
                                     qint64 endMs) {
    QByteArray payload;
    QDataStream stream(&payload, QIODevice::WriteOnly);
    stream.setByteOrder(QDataStream::BigEndian);
    stream << rangeCode;
    writeString(stream, id);
    stream << startMs << endMs;
    return payload;
}

/**
 * The series block of TESLA_HISTORY, CHARGER_HISTORY and TRIP_SERIES
 * (start_services.py _pack_series): status(1B) + count(4B) + count x (ts_ms i64,
 * value f64). Status 0 means no data and carries no points.
 */
struct Series {
    quint8 status = 0;
    QList<QPointF> points;
    // The payload ended before `count` points; the ones before that are kept.
    bool truncated = false;
};

/** Reads a series block, or nothing when the payload ends inside its header. */
inline std::optional<Series> readSeries(QDataStream &stream) {
    QIODevice *device = stream.device();
    if (device->bytesAvailable() < 5) {
        return std::nullopt;
    }
    Series series;
    quint32 count;
    stream >> series.status >> count;
    if (series.status != 1) {
        return series;
    }
    series.points.reserve(static_cast<qsizetype>(qMin<qint64>(count, device->bytesAvailable() / 16)));
    for (quint32 i = 0; i < count; ++i) {
        if (device->bytesAvailable() < 16) {
            series.truncated = true;
            break;
        }
        qint64 timestamp;
        double value;
        stream >> timestamp >> value;
        series.points.append(QPointF(static_cast<double>(timestamp), value));
    }
    return series;
}

}  // namespace protocol

#endif  // FRONTEND_V2_PROTOCOL_HH
