#!/bin/bash
# watch.sh — keep a containerized browser alive.
#
# Two checks, nothing more:
#   1. If the browser container is not running, start it.
#   2. If the container is up but the browser's main process is gone,
#      restart the container.
# It never touches cookies, profiles or extensions — it only guarantees
# "the browser process exists". Run it from cron every ~10 minutes.
#
# Config (environment):
#   BROWSER_CONTAINER   container name (default: agent-browser)
#   BROWSER_WATCH_LOG   log file (default: watch.log next to this script)
set -u
C="${BROWSER_CONTAINER:-agent-browser}"
DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="${BROWSER_WATCH_LOG:-$DIR/watch.log}"
ts() { date '+%Y-%m-%d %H:%M:%S'; }

running="$(sudo docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null || echo no)"
if [ "$running" != "true" ]; then
  echo "$(ts) HEAL container not running -> docker start" >> "$LOG"
  sudo docker start "$C" >> "$LOG" 2>&1
  sleep 45
fi

# Main-process check: a chromium process whose cmdline contains
# --user-data-dir and NOT --type= (renderer/utility subprocesses have one).
# The "[c]hromium" pattern stops pgrep -f from matching this check itself.
alive="$(sudo docker exec "$C" sh -c '
  for p in $(pgrep -f "[c]hromium.*--user-data-dir" 2>/dev/null); do
    grep -q -- "--type=" "/proc/$p/cmdline" 2>/dev/null || { echo yes; exit 0; }
  done
  echo no' 2>/dev/null)"
rc=$?
if [ "$rc" -ne 0 ]; then
  echo "$(ts) WARN docker exec failed, skipping this round" >> "$LOG"
elif [ "$alive" != "yes" ]; then
  echo "$(ts) HEAL chromium main process missing -> docker restart" >> "$LOG"
  sudo docker restart "$C" >> "$LOG" 2>&1
fi
