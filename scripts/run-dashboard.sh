#!/bin/sh
# Runs the dashboard and brings it back when it goes down, for a desktop session that starts it
# from XDG autostart, which restarts nothing (README, Frontend). The systemd unit's
# Restart=on-failure / RestartSec=5 in a script: without it a crash leaves a lit, empty screen.
#
#   run-dashboard.sh [path to appfrontend_v2]
export TESLA_HOMEDASH_FULLSCREEN=1
BIN=${1:-$HOME/Tesla-Homedash/frontend_v2/build/appfrontend_v2}

while :; do
    "$BIN"
    status=$?
    case $status in
        # The Options view's restart button (Settings::restartApp).
        42) continue ;;
        # Closed, or stopped on purpose: SIGHUP, SIGINT, SIGPIPE and SIGTERM, which systemd counts
        # as clean exits too.
        0 | 129 | 130 | 141 | 143) exit "$status" ;;
    esac
    echo "$(date '+%F %T') run-dashboard: the dashboard went down (exit $status), restarting in 5 s" >&2
    sleep 5
    # The compositor it was started under is gone, so the session is over: the next one starts a
    # dashboard of its own, and this loop would put a second one beside it.
    if [ -n "$LABWC_PID" ] && ! kill -0 "$LABWC_PID" 2>/dev/null; then
        exit "$status"
    fi
done
