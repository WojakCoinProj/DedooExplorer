#!/usr/bin/env bash
#
# Watchdog for the DedooExplorer (Wojakcoin Blockchain Explorer) systemd service.
#
# It performs an HTTP health check against the explorer. If the service is not
# responding (process dead, hung, or returning a bad status), it restarts the
# systemd unit. This catches cases that `Restart=on-failure` does NOT, such as a
# clean stop (SIGTERM) or a process that is alive but no longer serving requests.
#
# Run from cron (see install instructions at the bottom of this file).

set -uo pipefail

# ---- config -----------------------------------------------------------------
SERVICE="dedoo-explorer.service"
URL="http://localhost:3010/"
EXPECT_CODE="200"        # HTTP status considered healthy
RETRIES=3                # consecutive failed probes before restarting
RETRY_DELAY=5            # seconds between probes
CURL_TIMEOUT=10          # per-probe timeout (seconds)
LOG="/var/log/dedoo-explorer-watchdog.log"
# -----------------------------------------------------------------------------

log() {
    printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG" 2>/dev/null || \
    printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"
}

probe() {
    # Returns 0 if the explorer answers with the expected HTTP code.
    local code
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time "$CURL_TIMEOUT" "$URL" 2>/dev/null)
    [ "$code" = "$EXPECT_CODE" ]
}

# Try a few times so a single transient blip doesn't trigger a restart.
for ((i = 1; i <= RETRIES; i++)); do
    if probe; then
        # Healthy — nothing to do. (Stay quiet to keep the log readable.)
        exit 0
    fi
    [ "$i" -lt "$RETRIES" ] && sleep "$RETRY_DELAY"
done

# All probes failed — restart the service.
ACTIVE=$(systemctl is-active "$SERVICE" 2>/dev/null)
log "HEALTHCHECK FAILED on $URL (expected $EXPECT_CODE) after $RETRIES tries; systemd state=$ACTIVE. Restarting $SERVICE."

if systemctl restart "$SERVICE" 2>>"$LOG"; then
    # Give it a moment to bind the port, then confirm.
    sleep 8
    if probe; then
        log "RESTART OK — $SERVICE is healthy again."
    else
        log "RESTART ISSUED but $URL still not healthy. Check 'journalctl -u $SERVICE'."
    fi
else
    log "ERROR: 'systemctl restart $SERVICE' failed."
fi
