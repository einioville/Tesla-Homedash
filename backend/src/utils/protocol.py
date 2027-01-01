'''
The binary protocol's constants and framing helpers — the single source of
truth for the backend; frontend_v2/core/protocol.hh mirrors it.  All values
are single bytes unless noted otherwise.  The message table is in
utils/CLAUDE.md.
'''

import json
import struct


# Frontend-to-backend and backend-to-frontend Tesla-data framing
MSG_TERMINATE = 0x03
MSG_STREAM = 0x04

# Media stream and control bytes
# The cover's URL, not its bytes: each display fetches and caches the picture itself (#84).
MEDIA_STREAM_IMAGE_URL = 0x13  # B->F: len(2B) + UTF-8
MEDIA_STREAM_NAME = 0x15
MEDIA_STREAM_PROGRESS = 0x16
MEDIA_STREAM_DURATION = 0x17
MEDIA_SKIP = 0x18           # F->B: request(4B) — the display's number for this command
MEDIA_SKIP_BACKWARD = 0x19  # F->B: request(4B)
MEDIA_PAUSE_PLAY = 0x1A     # F->B: request(4B) + playing(1B) — 1 to play, 0 to pause
MEDIA_IS_PLAYING = 0x1B
MEDIA_SET_PROGRESS = 0x1C
MEDIA_STREAM_ARTISTS = 0x1D
MEDIA_STREAM_TYPE = 0x1E
# The spectrum of what is playing (audio_service/spectrum.py). A display that shows it
# says so, and only displays that do get the frames — to each, not a broadcast.
MEDIA_SPECTRUM_WATCH = 0x1F  # F->B: on(1B) — 1 showing, 0 not; sent again after a reconnect
MEDIA_SPECTRUM = 0x20        # B->F: count(1B) + count*level(1B, 0-255), low to high frequency
# What plays after the current item, sent only to the display that asks: the head of
# Spotify's queue, or every radio station from the next one round to the current.
MEDIA_GET_NEXT = 0x21  # F->B: (empty)
MEDIA_NEXT = 0x22      # B->F: count(1B) + count*(name, artists, cover URL, each len(2B) + UTF-8, + duration_ms(4B))
# The answer to a skip or a pause/play, to the display that sent it: whatever the command
# changed has been sent before this, and one that failed changed nothing.
MEDIA_COMMAND_DONE = 0x23  # B->F: request(4B), echoed

# Media-type byte values carried inside MEDIA_STREAM_TYPE payloads
MEDIA_TYPE_RADIO = 0x01
MEDIA_TYPE_SPOTIFY = 0x02

# The Weather view's whole document (B->F, broadcast every 10 min and on connect):
# status(1B, always OK) + len(4B) + UTF-8 JSON {meta, now, hourly, daily, astro, warnings}.
WEATHER_VIEW = 0x36

# Tesla command bytes (frontend -> backend)
TESLA_SWITCH_CLIMATE_STATE = 0x60
TESLA_MINUS_TARGET_TEMP = 0x61
TESLA_PLUS_TARGET_TEMP = 0x62

# The Options view's telemetry-field table (issue #29): the per-field flags in
# config.json's `tesla data` that are safe to change at runtime — log, line_mode,
# zero_based. Everything else in that table is mirrored by the frontend registry
# and stays read-only. Status bytes are CONFIG_STATUS_*.
TESLA_GET_PROPERTY_TABLE = 0x63    # F->B: (empty)
TESLA_PROPERTY_TABLE = 0x64        # B->F: status(1B) + len(4B) + UTF-8 JSON {"properties": [...]};
                                   #       to the requester, and broadcast after an accepted change
TESLA_SET_PROPERTY = 0x65          # F->B: len(4B) + UTF-8 JSON {"id", "field", "value"}
TESLA_SET_PROPERTY_RESULT = 0x66   # B->F: status(1B) + len(4B) + UTF-8 JSON
                                   #       {"ok", "id", "field", "value", "message"}

# The car's lock and lids, from the 3D car's controls: the state wanted, not a switch,
# so a display behind the car's state cannot turn it the wrong way.
TESLA_CAR_COMMAND = 0x67       # F->B: part(1B, CAR_*) + on(1B) — 1 to lock or to open
TESLA_CAR_COMMAND_DONE = 0x68  # B->F: part(1B) + accepted(1B), to the display that sent it; what
                               #       changed comes as the car's telemetry (MSG_STREAM)
CAR_LOCK = 0x01
CAR_FRUNK = 0x02
CAR_TRUNK = 0x03
CAR_CHARGE_PORT = 0x04

# Historical-data request/response (the History view). Unlike the fire-and-forget
# command bytes above, these are a request/response pair: the backend replies to
# the requesting client only (server.send_to), never a broadcast.
TESLA_GET_GRAPH_PROPERTIES = 0x70  # F->B: request the graphable-property list (empty payload)
TESLA_GRAPH_PROPERTIES = 0x71      # B->F: count(2B) + per property id/unit/category/line_mode (each len(2B)+UTF-8) + zero_based(1B); line_mode = "step"|"linear" graph render hint, zero_based = pin the y-axis bottom to 0
TESLA_GET_HISTORY = 0x72           # F->B: range_code(1B) + id(len(2B)+UTF-8) + start_ms(8B) + end_ms(8B)
TESLA_HISTORY = 0x73               # B->F: id(len(2B)+UTF-8) + status(1B) + count(4B) + count*(ts_ms(8B)+value(8B double))

# range_code values of TESLA_GET_HISTORY / CHARGER_GET_HISTORY. A custom range uses
# the request's start_ms/end_ms; the presets end at "now".
HISTORY_RANGE_1H = 0
HISTORY_RANGE_1D = 1
HISTORY_RANGE_1M = 2
HISTORY_RANGE_CUSTOM = 3
HISTORY_RANGE_1W = 4

# Trip request/response (the Trips view, issue #6). Contiguous with the History
# codes above and, like them, a request/response pair: the backend replies to the
# requesting client only (server.send_to), never a broadcast. A trip's natural key
# is its start_ms, echoed in TRIP_DETAIL so a stale reply can be discarded.
TRIP_GET_LIST = 0x74    # F->B: start_ms(8B) + end_ms(8B)  — the query window (a week)
TRIP_LIST = 0x75        # B->F: req_start_ms(8B) + req_end_ms(8B) + count(2B) + count*(start_ms(8B) + end_ms(8B) + distance_km(8B double))
                        #       (the echoed request window lets the client drop an out-of-order reply)
TRIP_GET_DETAIL = 0x76  # F->B: start_ms(8B) + end_ms(8B)  — the selected trip's window
TRIP_DETAIL = 0x77      # B->F: trip_id/start_ms(8B) + status(1B) + count(4B)
                        #       + count*(ts_ms(8B) + lat(8B double) + lon(8B double) + speed_kmh(8B double))
TRIP_GET_WEEK_COUNTS = 0x78  # F->B: num_weeks(2B) + num_weeks*(week_start_ms(8B) + week_end_ms(8B))
TRIP_WEEK_COUNTS = 0x79      # B->F: num_weeks(2B) + num_weeks*(week_start_ms(8B) + trip_count(2B))
                             #       (populates the week-selector dropdown's per-week counts;
                             #       week_start_ms is echoed so the client matches counts to weeks)

# Per-trip stats + graph (the Trips-view detail panel). Same request/response
# convention as the trip codes above — replied to the requesting client only, with
# the trip's start_ms echoed as trip_id so a stale reply (after switching trip) is
# dropped. The summary carries the values Trip.summary() already computes; the
# series reuses the History read path (get_data_history over the trip window) to
# return one numeric property's raw time series for the graph.
TRIP_GET_SUMMARY = 0x7A  # F->B: start_ms(8B) + end_ms(8B)  — the selected trip's window
TRIP_SUMMARY = 0x7B      # B->F: trip_id(8B) + status(1B) + start_ms(8B) + end_ms(8B)
                         #       + 7*double(8B): distance_km, avg_speed, max_speed,
                         #       energy_wh, wh_per_km, start_soc, end_soc (any may be NaN)
TRIP_GET_SERIES = 0x7C   # F->B: start_ms(8B) + end_ms(8B) + id(len(2B)+UTF-8)  — one property over the trip
TRIP_SERIES = 0x7D       # B->F: trip_id(8B) + id(len(2B)+UTF-8) + status(1B) + count(4B)
                         #       + count*(ts_ms(8B) + value(8B double))
# The maps' route layer: the drive under way up to now, or while parked the last trip,
# by the Trips detection (TripLoader.current_trip). trip_id 0 = no trip in a week;
# live 1 = under way.
TRIP_GET_CURRENT = 0x7E  # F->B: (empty)
TRIP_CURRENT = 0x7F      # B->F: trip_id/start_ms(8B) + live(1B) + status(1B) + count(4B) + TRIP_DETAIL's records

# MyEnergi (Zappi) charger live stream (backend -> frontend). Like the weather
# frame, a CHARGER_STREAM packet is a sequence of (sub_id(1B) + value) pairs; each
# fixed-width sub_id implies its value width, so fields can be added without a format
# bump, and a field absent from a given frame just keeps its last value on the
# frontend. The variable-width sub_ids carry their own count or length
# (CHARGER_GRID_PHASES a 1-byte count, CHARGER_RAW_JSON a 4-byte length), so they stay
# self-delimiting. The service polls the myenergi cloud (pymyenergi) and
# broadcasts this; a new client gets the last frame replayed via stream_everything.
CHARGER_STREAM = 0x50
CHARGER_STATUS = 0x51           # uint8: see CHARGER_STATUS_* below
CHARGER_PLUG_STATUS = 0x52      # uint8: see CHARGER_PLUG_* below
CHARGER_MODE = 0x53             # uint8: see CHARGER_MODE_* below
CHARGER_CHARGE_POWER = 0x54     # float64: power currently delivered to the car (W)
CHARGER_SESSION_ENERGY = 0x55   # float64: energy added this charging session (kWh)
CHARGER_SUPPLY_VOLTAGE = 0x56   # uint16: supply voltage (V)
CHARGER_GRID_POWER = 0x57       # float64: net grid power (W); + import from grid / - export
CHARGER_GENERATED_POWER = 0x58  # float64: local generation power (W), e.g. solar / PV
CHARGER_SUPPLY_FREQUENCY = 0x59 # float64: supply frequency (Hz)
CHARGER_L1_PHASE = 0x5A         # uint8: which phase L1 is wired to (pymyenergi Zappi.l1_phase)
CHARGER_GRID_PHASES = 0x5B      # count(1B) + count*float64: the household's grid power per
                                #   phase (W), L1 first; + import / - export. One per grid CT
                                #   (myenergi_service._grid_phases); count 0 without any.
CHARGER_LIGHT = 0x5C            # uint8: what the light on the charger's front shows, see
                                #        CHARGER_LIGHT_* below
CHARGER_FAULT = 0x5D            # uint8: the fault the charger reports, by the zappi's own
                                #        number (its manual's Fault Codes), or CHARGER_FAULT_* below
CHARGER_RAW_JSON = 0x5F         # length(4B) + UTF-8 JSON: the complete raw pymyenergi
                                #   Zappi.data payload — every field the myenergi API
                                #   returned this poll (most never used). Lets new fields
                                #   reach the frontend with no protocol change.

# CHARGER_STATUS enum (maps pymyenergi Zappi.status: Paused/Charging/Completed)
CHARGER_STATUS_UNKNOWN = 0
CHARGER_STATUS_PAUSED = 1
CHARGER_STATUS_CHARGING = 2
CHARGER_STATUS_COMPLETED = 3

# CHARGER_PLUG_STATUS enum (maps pymyenergi Zappi.plug_status)
CHARGER_PLUG_UNKNOWN = 0
CHARGER_PLUG_DISCONNECTED = 1
CHARGER_PLUG_CONNECTED = 2
CHARGER_PLUG_WAITING = 3
CHARGER_PLUG_READY = 4
CHARGER_PLUG_CHARGING = 5
CHARGER_PLUG_FAULT = 6

# CHARGER_LIGHT enum, by the zappi v2.1 manual's key for its front light
CHARGER_LIGHT_UNKNOWN = 0
CHARGER_LIGHT_OFF = 1          # no car connected
CHARGER_LIGHT_CONNECTED = 2    # pink
CHARGER_LIGHT_GREEN = 3        # green: charging on green power alone
CHARGER_LIGHT_GRID = 4         # white: charging from the grid alone
CHARGER_LIGHT_MIXED = 5        # yellow: charging on both
CHARGER_LIGHT_COMPLETE = 6     # blue
CHARGER_LIGHT_ERROR = 7        # red

CHARGER_FAULT_NONE = 0
CHARGER_FAULT_UNKNOWN = 255    # a fault it gives no number for

# CHARGER_MODE enum (maps pymyenergi Zappi.charge_mode: Fast/Eco/Eco+/Stopped)
CHARGER_MODE_UNKNOWN = 0
CHARGER_MODE_FAST = 1
CHARGER_MODE_ECO = 2
CHARGER_MODE_ECO_PLUS = 3
CHARGER_MODE_STOPPED = 4

# Charging-session request/response (the Charging / charging-losses view). Same
# request/response convention as the Trips codes above: replied to the requesting
# client only (server.send_to), never broadcast. A session's natural key is its
# start_ms, echoed in the summary reply so a stale reply can be discarded. Sessions
# are derived on demand from stored telemetry (DetailedChargeState segmentation)
# joined to the logged myenergi charger energy — see charging_service.
CHARGING_GET_LIST = 0x80   # F->B: start_ms(8B) + end_ms(8B)  — the query window
CHARGING_LIST = 0x81       # B->F: req_start_ms(8B) + req_end_ms(8B) + count(2B)
                           #       + count*(start_ms(8B) + end_ms(8B) + charger_kwh(8B double))
                           #       (the echoed request window lets the client drop an out-of-order reply)
CHARGING_GET_SUMMARY = 0x82  # F->B: start_ms(8B) + end_ms(8B)  — the selected session's window
CHARGING_SUMMARY = 0x83      # B->F: session_id(8B) + status(1B) + start_ms(8B) + end_ms(8B)
                             #       + 11*double(8B): charger_kwh, ac_in_kwh, battery_kwh,
                             #       loss_cable_kwh, loss_conversion_kwh, loss_total_kwh,
                             #       loss_total_pct, start_soc, end_soc, cost_eur,
                             #       avg_price_eur_per_kwh (any may be NaN — cost is NaN when
                             #       spot pricing is off/unavailable and no flat tariff is set)

# Month-to-date charging aggregate (the Charging view's stats grid). Request/response,
# replied to the requesting client only. The backend derives the month window from the
# 1st (00:00 in the configured timezone) to now, sums the myenergi-detected sessions and
# reads the tesla month counters, so the request carries no window.
CHARGING_GET_MONTH = 0x84  # F->B: (empty)
CHARGING_MONTH = 0x85      # B->F: status(1B) + 13*double(8B): charger_kwh, car_kwh,
                           #       wasted_kwh, efficiency_pct, car_wh_per_km, charger_wh_per_km,
                           #       driving_kwh, km_month, session_count, total_charge_s,
                           #       charging_cost_eur, home_grid_kwh, home_cost_eur (any may be NaN)

# Charger (myenergi) telemetry history — the Charging view's past-hour power graphs.
# Request/response, replied to the requesting client only. Same shape as TESLA_HISTORY,
# but read from the "myenergi_data" measurement (GridPower / ChargePower), which is
# logged every poll, so the series is gap-free.
CHARGER_GET_HISTORY = 0x86  # F->B: range_code(1B) + id(len(2B)+UTF-8) + start_ms(8B) + end_ms(8B)
CHARGER_HISTORY = 0x87      # B->F: id(len(2B)+UTF-8) + status(1B) + count(4B) + count*(ts_ms(8B)+value(8B double))

# Live Nord Pool spot electricity price (the Charging view's current-price tile). A
# broadcast, like CHARGER_STREAM: SpotPriceService fetches the hourly FI-zone spot price
# (sähkötin.fi), applies VAT + seller margin, and re-broadcasts the current hour's price
# once per hour. status is 0 when no price is available yet (fetch failed / unpublished),
# else 1. spot is the raw wholesale price (€/kWh, no VAT); all_in is the estimate the tiles
# price energy with = (spot + margin) * (1 + VAT). hour_start_ms is the UTC start of the
# price's hour, so the frontend can tell whether the tile is current.
SPOT_PRICE_STREAM = 0x88    # B->F: status(1B) + hour_start_ms(8B) + spot_eur_per_kwh(8B double)
                            #       + all_in_eur_per_kwh(8B double) (both NaN when status 0)

# The monthly recap (the Kooste view), replied to the requesting client only. The month is
# the backend's to settle: its clock and zone say which one is going on.
RECAP_GET_MONTH = 0x8A  # F->B: year(2B) + month(1B); year 0 = the month going on
RECAP_MONTH = 0x8B      # B->F: status(1B) + len(4B) + UTF-8 JSON — recap_service/recap.py
                        #       month_recap(), with the `first` and `current` month there are and
                        #       the request it answers (`asked`), which is all an error has

# --- Runtime configuration (the Options view) --------------------------------
# A request/response pair plus one command, mirroring the History/Trip idiom: the
# backend replies to the REQUESTING client only (send_to), except that a successful
# CONFIG_SET also BROADCASTS a fresh CONFIG_SCHEMA so a second frontend refreshes.
#
# Both bodies are UTF-8 JSON with a 4-byte length prefix (the CHARGER_RAW_JSON idiom)
# rather than a packed layout: the schema is variable-shaped and these packets are
# rare (a settings screen, not a stream), so self-describing beats compact here.
#
# CONFIG_SCHEMA's JSON is {"path", "startedAt", "groups": [{"id", "label", "icon",
# "sections": [{"id", "label", "settings": [...]}]}]} where each setting carries
# key/type/label/default/value plus per-type bounds (min/max/step, options) and an
# "apply" tier — see config_service.SETTINGS_SCHEMA. Keys are dotted paths into
# config.json ("myenergi.pollIntervalSeconds").
#
# CONFIG_SET_RESULT's "applied" tells the frontend what a write actually did:
#   hook      — a service hook ran (rescheduled a poll job, forced a refresh)
#   restart   — written to config.json, but only picked up on the next process start
#   unchanged — the value already matched; nothing was written
CONFIG_GET_SCHEMA = 0x90    # F->B: (empty) — request the editable-settings schema + values
CONFIG_SCHEMA = 0x91        # B->F: status(1B) + len(4B) + UTF-8 JSON
CONFIG_SET = 0x92           # F->B: len(4B) + UTF-8 JSON {"key": <dotted>, "value": <json>}
CONFIG_SET_RESULT = 0x93    # B->F: status(1B) + len(4B) + UTF-8 JSON
                            #       {"key", "value", "applied": hook|restart|unchanged, "message"}
CONFIG_RESTART = 0x94       # F->B: (empty) — exit with code 42 so systemd's
                            #       Restart=on-failure brings the process back (README)
HOST_REBOOT = 0x95          # F->B: (empty) — reboot the whole host (issue #40). Nothing
                            #       is replied when it starts; a refusal (a veto, or no
                            #       privilege on the host) comes back as CONFIG_SET_RESULT

# CONFIG_* status byte. 0 is the failure case for both CONFIG_SCHEMA (no schema could
# be built) and CONFIG_SET_RESULT (validation rejected the value, nothing was written).
CONFIG_STATUS_ERROR = 0
CONFIG_STATUS_OK = 1

# ── Spotify re-authorisation (the Options view's "refresh token" action) ────
# Request/response like CONFIG_*: the backend replies to the requesting client
# only. The frontend only starts a flow and hears how it ended: the client secret,
# the authorization code and every token stay in the backend.
#
# The backend opens the authorize URL in the host's real browser and catches the
# redirect on its own loopback listener at the redirect URI's host/port, so the
# code never leaves loopback (media_service/CLAUDE.md). The redirect URI still has
# to be registered byte-identically in the Spotify Developer app, because the
# token POST echoes it.
SPOTIFY_AUTH_STATUS = 0xA0    # B->F: status(1B) + len(4B) + UTF-8 JSON — grant state.
                              #   Snapshot on connect + broadcast after a successful
                              #   exchange. {"authorized", "needsReauth", "scope",
                              #   "expiresAt", "redirectUri", "cachePath", "reason",
                              #   "authorizedAt", "validUntil", "email", "displayName"}
SPOTIFY_AUTH_GET_URL = 0xA1   # F->B: (empty) — start a flow, replacing any pending one
SPOTIFY_AUTH_URL = 0xA2       # B->F: status(1B) + len(4B) + UTF-8 JSON
                              #   ok:    {"url", "redirectUri", "state"}
                              #   error: {"message"}
# 0xA3 is retired: the backend catches the redirect on its own loopback listener,
# so nothing sends one.
SPOTIFY_AUTH_RESULT = 0xA4    # B->F: status(1B) + len(4B) + UTF-8 JSON, requester only
                              #   {"ok", "message", "scope", "expiresAt"}

# Leading status byte for the three B->F packets above. Same convention as
# CONFIG_STATUS_*, named separately so the two families stay independent.
SPOTIFY_AUTH_ERROR = 0
SPOTIFY_AUTH_OK = 1

# ── Spotify device detection (the Options view's "Tunnista laite" action) ───
# Request/response like the auth codes above, and reusing their status byte: the
# backend replies to the SCANNING client only (send_to), never a broadcast, so a
# second dashboard is not fed a scan it did not ask for.
#
# The problem this solves: spotifyDeviceId decides which Spotify Connect device
# this backend claims playback from, and a wrong value makes every transport
# control silently do nothing. The scan asks the user to start playing
# on the device they want, polls Spotify for what is playing anywhere, and shows
# the device + track so the choice can be confirmed before it is written.
#
# Bodies are status(1B) + len(4B) + UTF-8 JSON (the CONFIG_* / SPOTIFY_AUTH_*
# idiom): variable-shaped documents on a rare, user-initiated path.
#
# Every packet in this family carries a "scanId": an unsigned epoch the FRONTEND
# generates (it is the side that knows when a new flow began) and the backend
# stores on the scan and echoes on every reply. A single boolean fence cannot say
# WHICH scan a late packet belongs to — cancel a scan, start another, and a state
# from the old one still in flight would repopulate the dialog with the previous
# device. Both halves drop anything whose scanId is not the current one, and a
# missing/malformed field parses as 0 rather than raising.
SPOTIFY_DEVICE_SCAN_START = 0xA5  # F->B: len(4B) + UTF-8 JSON {"scanId": <uint>}
                                  #   — stop other playback and start scanning
SPOTIFY_DEVICE_SCAN_STOP = 0xA6   # F->B: (empty) — stop the scan; nothing is replied
SPOTIFY_DEVICE_STATE = 0xA7       # B->F: status(1B) + len(4B) + UTF-8 JSON, scanning client only
                                  #   {"scanId", "scanning", "message", "device", "track", "current"}
                                  #   device/track are null when nothing is playing anywhere;
                                  #   "current" describes the configured spotifyDeviceId
SPOTIFY_DEVICE_SELECT = 0xA8      # F->B: len(4B) + UTF-8 JSON
                                  #   {"deviceId": "<id>", "scanId": <uint>};
                                  #   a scanId that is not the live scan's is refused
SPOTIFY_DEVICE_RESULT = 0xA9      # B->F: status(1B) + len(4B) + UTF-8 JSON, requester only
                                  #   {"scanId", "ok", "message", "deviceId", "deviceName"}
# The configured device's standing, for the "Tunnista laite" row's details. Not
# part of the scan family and carries no scanId: it describes config.json, not a
# flow. On request (it costs a Spotify device-list call, so it is not snapshotted
# to every client), and broadcast after a successful select.
SPOTIFY_DEVICE_GET_STATUS = 0xAA  # F->B: (empty)
SPOTIFY_DEVICE_STATUS = 0xAB      # B->F: status(1B, always OK) + len(4B) + UTF-8 JSON
                                  #   {"configured", "id", "name", "type", "detected",
                                  #    "isRestricted", "reason"}; detected is null when
                                  #   Spotify's device list could not be read

# ── System status (the Options view's maintenance dashboard) ────────────────
# Request/response rather than a broadcast: the Options view is open a fraction
# of the time, and sampling /proc for every client every few seconds to feed a
# screen nobody is looking at is pure waste.
SYSTEM_GET_STATUS = 0xB0      # F->B: (empty)
SYSTEM_STATUS = 0xB1          # B->F: status(1B) + len(4B) + UTF-8 JSON
# The Järjestelmän tila graphs. Sampled in the background (a graph needs the
# minutes before anyone looked), but still only sent on request, incrementally.
SYSTEM_GET_HISTORY = 0xB2     # F->B: since_ms(8B, signed) — 0 = everything
SYSTEM_HISTORY = 0xB3         # B->F: status(1B) + len(4B) + UTF-8 JSON
                              #   {interval_s, window_s, reset, mem_total_b, cpu_count,
                              #    disk{path,device,total_b,used_b,free_b,used_pct},
                              #    samples[{t, cpu[], mem_used_b, disk_read_bps,
                              #             disk_write_bps, net_rx_bps, net_tx_bps,
                              #             cpu_temp_c}], temp_available}
# One service card's warnings and errors, newest first, for its list dialog.
SYSTEM_GET_LOG = 0xB4         # F->B: len(4B) + UTF-8 JSON {"service": <probe id>}
SYSTEM_LOG = 0xB5             # B->F: status(1B) + len(4B) + UTF-8 JSON
                              #   {service, label, entries[{t, level, logger, message}]}
# The app's own log files (Ylläpito > Lokit). The journal is never touched.
LOG_CLEAR = 0xB6              # F->B: len(4B) + UTF-8 JSON {"keep": "warnings" | "none"}
LOG_CLEAR_RESULT = 0xB7       # B->F: status(1B) + len(4B) + UTF-8 JSON {ok, freedBytes, message}

# ── Display power (the panel the dashboard runs on) ─────────────────────────
# The FRONTEND decides WHEN (it is the only side that sees touch input); the
# BACKEND does the switching, because talking to the system is the backend's job.
DISPLAY_SET_POWER = 0xC0      # F->B: on(1B) — 1 = wake the panel, 0 = power it down
DISPLAY_POWER_STATE = 0xC1    # B->F: available(1B) + on(1B) + fault(1B) — available=0
                              #       means the host has no wlopm, so the feature is inert

# DISPLAY_POWER_STATE fault codes: why the panel is not doing what was asked.
DISPLAY_FAULT_NONE = 0
DISPLAY_FAULT_REFUSED = 1      # wlopm exited non-zero (a VNC server holding the output)
DISPLAY_FAULT_OUTPUT_LOST = 2  # wlopm --on exited 0 but the output is gone from the
                               # compositor (the labwc 0.20 / wlroots 0.20 wedge); sticky,
                               # and power-off is refused until the backend restarts

# ── App update (the Options view's "Päivitys" card) ─────────────────────────
# Updates the checkout this backend and the dashboard are running FROM, in place:
# fetch, move the working tree to a target commit, re-sync the backend's deps,
# rebuild the frontend, then restart both halves.  Two channels the frontend
# picks between: "development" tracks origin/main, "releases" tracks the newest
# v* tag.  The verdict is a COMMIT COMPARISON, not a version-string compare, so
# switching channels in either direction — including back to an older release —
# is an ordinary outcome rather than a special case.
#
# UPDATE_STATE is a BROADCAST, unlike the Spotify device scan's per-client
# stream.  A scan is one user's dialog; an update rewrites the installation both
# dashboards are running, so a second panel must see it happening rather than be
# free to start its own.  It is also the progress channel: the state document
# carries a "job" object while a run is in flight, so there is one B->F code
# instead of a separate progress packet that a late client would never see.
UPDATE_GET_STATE = 0xD0   # F->B: len(4B) + UTF-8 JSON {"fetch": <bool>}
                          #   fetch=true contacts origin first (seconds, network);
                          #   fetch=false answers from the local repository only
UPDATE_STATE = 0xD1       # B->F: status(1B) + len(4B) + UTF-8 JSON, BROADCAST
                          #   {available, reason, repoPath, remoteUrl, branch, dirty,
                          #    current{...}, channels{development{...}, releases{...}},
                          #    job: null | {steps, log, ok, finished, restartFrontend, ...}}
UPDATE_APPLY = 0xD2       # F->B: len(4B) + UTF-8 JSON {"channel": <str>, "commit": <sha>}
                          #   the commit FENCES the request: if the channel no longer
                          #   resolves to what the user was shown, the run is refused
UPDATE_CANCEL = 0xD3      # F->B: (empty) — kill the running step's process group

# ── Screensaver photo import from USB (the Options view's "Kuvakansio" row) ──
# Copies the images in a USB stick's tesla_homedash_screensaver folder into the
# screensaver's fixed folder.  The BACKEND lists the drives, mounts the chosen one
# and copies, because those are system calls; the frontend only walks the user
# through it.  Every request carries the frontend's flow epoch and every state
# echoes it, so a reply from a dialog that was closed can be told apart from the
# live one.  One state packet carries the whole flow (the drive list, the scan
# result and the copy progress), sent to the client running the flow only.
USB_IMPORT_LIST = 0xE0    # F->B: len(4B) + UTF-8 JSON {"flowId"} — list the USB drives
USB_IMPORT_SCAN = 0xE1    # F->B: len(4B) + UTF-8 JSON {"flowId", "device"} — mount the
                          #   drive if needed and count the photos in its folder
USB_IMPORT_START = 0xE2   # F->B: len(4B) + UTF-8 JSON {"flowId", "device"} — copy them
USB_IMPORT_CLOSE = 0xE3   # F->B: len(4B) + UTF-8 JSON {"flowId"} — end the flow: stop a
                          #   copy after the current file and unmount what it mounted
USB_IMPORT_STATE = 0xE4   # B->F: status(1B, always OK) + len(4B) + UTF-8 JSON
                          #   {flowId, phase, message, drives, device, found, count,
                          #    bytes, copied, skipped, total, unmounted}

# ── Login (issue #64) ──────────────────────────────────────────────────────
# The connection is TLS 1.3, and nothing else crosses it until the display has
# logged in: the backend opens with AUTH_HELLO, the display answers with a
# remembered token or a SCRAM-SHA-256-PLUS exchange (RFC 5802 / 7677 messages,
# channel binding tls-server-end-point), and only an AUTH_RESULT with ok=true
# is followed by the snapshot. auth_service/CLAUDE.md has the whole exchange.
AUTH_HELLO = 0xF0              # B->F: status(1B, always OK) + len(4B) + UTF-8 JSON
                               #   {"passwordSet": <bool>} — the first frame on a connection
AUTH_TOKEN = 0xF1              # F->B: len(4B) + UTF-8 JSON {"deviceId", "token"}
AUTH_SCRAM_START = 0xF2        # F->B: len(4B) + UTF-8 JSON {"message": client-first-message}
AUTH_SCRAM_CHALLENGE = 0xF3    # B->F: status(1B, always OK) + len(4B) + UTF-8 JSON
                               #   {"message": server-first-message}
AUTH_SCRAM_PROOF = 0xF4        # F->B: len(4B) + UTF-8 JSON {"message": client-final-message,
                               #   "name": <the display's name>}
AUTH_RESULT = 0xF5             # B->F: status(1B) + len(4B) + UTF-8 JSON {"ok", "reason",
                               #   "message", "retryAfter"?, and on a SCRAM success "serverFinal",
                               #   "deviceId", "token", "name"}; status mirrors ok
AUTH_GET_DISPLAYS = 0xF6       # F->B: (empty) — the Ylläpito › Näytöt list
AUTH_DISPLAYS = 0xF7           # B->F: status(1B, always OK) + len(4B) + UTF-8 JSON
                               #   {"displays": [{id, name, address, created, lastSeen,
                               #   connected}]}; to the requester, and broadcast on any change
AUTH_REVOKE = 0xF8             # F->B: len(4B) + UTF-8 JSON {"id"} — forget a display's login
                               #   and close its connection

# AUTH_RESULT reasons. The frontend decides from these whether to drop its
# remembered token (token) or to keep asking for the password (the others).
AUTH_REASON_TOKEN = "token"          # unknown, revoked, expired, or the password changed
AUTH_REASON_PASSWORD = "password"    # the proof did not verify
AUTH_REASON_NO_PASSWORD = "noPassword"
AUTH_REASON_THROTTLED = "throttled"  # too many wrong passwords from this address
AUTH_REASON_BINDING = "binding"      # the client saw another certificate than ours
AUTH_REASON_PROTOCOL = "protocol"    # a malformed or out-of-order message

# Maximum accepted size of a single incoming message (defensive cap)
MAX_MSG_SIZE = 1024 * 1024  # 1 MB
# Before login a client may send only small auth messages.
MAX_PREAUTH_MSG_SIZE = 4096


def frame(msg_type: int, payload: bytes = b"") -> bytes:
    '''
    Wraps a message in the wire format: [4B length][1B type][payload].
    Length covers the type byte plus the payload.  Used by every service
    to build packets so the framing logic lives in exactly one place.
    Arguments:
        msg_type (int): Single-byte message type from the constants above.
        payload (bytes): Type-specific payload bytes; empty for commands.
    '''
    body = bytes((msg_type,)) + payload
    return struct.pack("!I", len(body)) + body


def json_frame(msg_type: int, status: int, document, compact: bool = False) -> bytes:
    '''
    Frames status(1B) + len(4B) + UTF-8 JSON, the reply shape of every
    JSON-bodied code (CONFIG_*, SPOTIFY_*, SYSTEM_*, UPDATE_STATE, ...).
    Non-ASCII text goes out as raw UTF-8, never \\u-escaped.  Raises
    TypeError/ValueError when the document is not JSON-serializable.
    Arguments:
        msg_type (int): Single-byte message type from the constants above.
        status (int): The leading status byte (CONFIG_STATUS_* and friends).
        document: Any JSON-serializable value, normally a dict.
        compact (bool): Drop the separator spaces, for a document sent often.
    '''
    separators = (",", ":") if compact else None
    body = json.dumps(document, ensure_ascii=False, separators=separators).encode("utf-8")
    return frame(msg_type, bytes((status,)) + struct.pack("!I", len(body)) + body)


def request_epoch(request: dict, key: str) -> int:
    '''
    Reads the flow epoch a request carries (the scan's scanId, the USB import's
    flowId).  Anything missing or malformed reads as 0 — the epoch is a fence
    against late packets, not a credential, and a frame that cannot carry one
    must not crash a handler.  (bool is a subclass of int, so it is rejected
    explicitly.)
    Arguments:
        request (dict): The parsed request document.
        key (str): The epoch's field name.
    '''
    value = request.get(key)
    if isinstance(value, bool) or not isinstance(value, int) or value < 0:
        return 0
    return value


def parse_json_body(payload: bytes) -> dict:
    '''
    Unpacks a len(4B) + UTF-8 JSON object request body.  Bytes past the
    declared length are ignored.  Raises ValueError with a Finnish message the
    Options view shows verbatim: "Vaillinainen pyyntö" (truncated),
    "Virheellinen JSON" (undecodable) or "Virheellinen pyyntö" (not an object).
    Arguments:
        payload (bytes): The raw payload after the message-type byte.
    '''
    if len(payload) < 4:
        raise ValueError("Vaillinainen pyyntö")
    (length,) = struct.unpack("!I", payload[:4])
    body = payload[4:4 + length]
    if len(body) != length:
        raise ValueError("Vaillinainen pyyntö")
    try:
        request = json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as e:
        raise ValueError("Virheellinen JSON") from e
    if not isinstance(request, dict):
        raise ValueError("Virheellinen pyyntö")
    return request
