#!/usr/bin/env bash
# sentinel.sh — detect container rebuilds and trigger restoration.
#
# Idea: plant a marker file somewhere a rebuild wipes (default
# /etc/container-sentinel) whose content is a random ID. The expected ID
# lives under $HOME (which survives). On each check:
#   - marker exists and matches  -> no rebuild happened; exit quietly.
#   - marker missing or differs  -> the container was rebuilt since the
#     last check: log the detection time, re-arm the marker, and run the
#     restore script (../restore/restore.sh by default).
#
# The detection time is when you *noticed*, which lags the actual rebuild
# by up to one check interval — pick the interval accordingly (hourly is
# a reasonable default). All state (expected ID, rebuild log) lives under
# $HOME so it survives the very event it detects.
#
# Config (environment):
#   SENTINEL_MARKER    marker path        (default /etc/container-sentinel)
#   SENTINEL_ID_FILE   expected ID file   (default $HOME/.container-sentinel-id)
#   SENTINEL_LOG       rebuild log        (default $HOME/logs/rebuild-log.md)
#   RESTORE_CMD        run after a rebuild (default: the bundled restore.sh
#                      if present; set to "" to disable)
#   SENTINEL_NOTIFY_CMD  optional command run with a message on stdin
#
# First run ever: generates the ID, arms the marker, exits (that is a
# deployment, not a rebuild).
#
# Cron example (hourly):
#   17 * * * * $HOME/agent-container-survival/sentinel/sentinel.sh
set -u

MARKER="${SENTINEL_MARKER:-/etc/container-sentinel}"
ID_FILE="${SENTINEL_ID_FILE:-$HOME/.container-sentinel-id}"
LOG="${SENTINEL_LOG:-$HOME/logs/rebuild-log.md}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -z "${RESTORE_CMD+x}" ]; then
  RESTORE_CMD=""
  [ -x "$SCRIPT_DIR/../restore/restore.sh" ] && RESTORE_CMD="$SCRIPT_DIR/../restore/restore.sh"
fi
mkdir -p "$(dirname "$ID_FILE")" "$(dirname "$LOG")"

write_marker() {
  if ! printf '%s' "$1" > "$MARKER" 2>/dev/null; then
    printf '%s' "$1" | sudo tee "$MARKER" >/dev/null 2>&1 || true
  fi
}

notify() {
  if [ -n "${SENTINEL_NOTIFY_CMD:-}" ]; then
    printf '%s' "$1" | bash -c "$SENTINEL_NOTIFY_CMD" || true
  fi
}

# First deployment: create the expected ID and arm the marker.
if [ ! -f "$ID_FILE" ]; then
  if [ -r /proc/sys/kernel/random/uuid ]; then
    cat /proc/sys/kernel/random/uuid > "$ID_FILE"
  else
    date +%s%N | sha256sum | cut -c1-32 > "$ID_FILE"
  fi
  chmod 600 "$ID_FILE"
  write_marker "$(cat "$ID_FILE")"
  echo "$(date '+%F %T') sentinel armed (first run)" >> "$LOG"
  exit 0
fi

expected="$(cat "$ID_FILE")"
actual=""
[ -f "$MARKER" ] && actual="$(cat "$MARKER" 2>/dev/null)"

if [ "$actual" = "$expected" ]; then
  exit 0   # no rebuild; stay silent
fi

# Rebuild detected.
ts="$(date '+%F %T %Z')"
{
  echo "## Rebuild detected at $ts"
  echo "- marker before: ${actual:-<missing>}"
  echo "- note: everything outside \$HOME was reset; \$HOME is intact."
  echo ""
} >> "$LOG"
write_marker "$expected"
notify "Container rebuild detected at $ts. System-level config outside \$HOME was reset; restore has been triggered."

if [ -n "$RESTORE_CMD" ]; then
  echo "$(date '+%F %T') running restore: $RESTORE_CMD" >> "$LOG"
  bash -c "$RESTORE_CMD" >> "$LOG" 2>&1 || echo "$(date '+%F %T') restore exited non-zero" >> "$LOG"
fi
exit 0
