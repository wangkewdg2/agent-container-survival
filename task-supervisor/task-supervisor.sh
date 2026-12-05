#!/usr/bin/env bash
# task-supervisor — standalone watchdog for registered long-running tasks.
#
# Poll a directory of JSON task manifests; for each task decide whether it is
# healthy, finished-but-undelivered, or stalled — and act accordingly. It is
# pure shell + jq, costs nothing while everything is healthy, and never
# auto-reruns a task that is not marked idempotent.
#
# Manifest format (one JSON file per task in $TASK_DIR):
#   {
#     "id": "my-job",                       // defaults to the file name
#     "description": "what this job is",
#     "resume_cmd": "cd $HOME/job && ./run.sh --resume",
#     "proc_pattern": "run\\.sh",           // pgrep -f pattern proving it runs
#     "heartbeat_file": "$HOME/job/heartbeat",   // touched by the job itself
#     "heartbeat_max_age_secs": 600,
#     "done_check": "test -s $HOME/job/output.tar.gz",  // shell expr: done?
#     "delivered": false,                   // set true once the result is out
#     "auto_retry": true,                   // false = report only, never resume
#     "max_retries": 3,
#     "attempts": 0
#   }
# At least one probe (proc_pattern, heartbeat_file or done_check) is needed,
# otherwise the task is reported as "unmonitorable".
#
# Decisions per task:
#   process running, or heartbeat fresh          -> healthy, skip
#   done_check passes but delivered != true      -> alert "completed_not_delivered"
#   process gone AND heartbeat stale AND not done:
#     auto_retry=false                           -> alert "stalled_manual" (report only)
#     attempts+1 > max_retries                   -> move manifest to tasks-failed/, alert
#     otherwise                                  -> alert "stalled" (a worker may resume it)
#
# "Alert" here means: append a JSON line to $ALERT_LOG and, if
# $TASK_SUPERVISOR_NOTIFY_CMD is set, run it with the alert JSON on stdin.
# In the original deployment the alert woke an AI worker agent, which read
# the manifest, bumped "attempts", ran resume_cmd, verified the output and
# deleted the manifest on success. Any consumer (agent, cron job, human
# on-call) can play that role — see README.md.
#
# After alerting on a task, the supervisor stays quiet about it for
# REWAKE_SECS so the consumer has time to act. At most one alert per poll.
#
# Config (environment):
#   TASK_DIR                 manifest directory (default $HOME/watchdog/tasks)
#   TASK_SUPERVISOR_NOTIFY_CMD  optional command run per alert, JSON on stdin
#   REWAKE_SECS              re-alert suppression window (default 1800)
#
# Run it from cron every few minutes, e.g.:
#   */3 * * * * $HOME/agent-container-survival/task-supervisor/task-supervisor.sh
set -euo pipefail

TASK_DIR="${TASK_DIR:-$HOME/watchdog/tasks}"
FAILED_DIR="$(dirname "$TASK_DIR")/tasks-failed"
STATE_FILE="$(dirname "$TASK_DIR")/supervisor-state.json"
ALERT_LOG="$(dirname "$TASK_DIR")/supervisor-alerts.log"
REWAKE_SECS="${REWAKE_SECS:-1800}"
mkdir -p "$TASK_DIR" "$FAILED_DIR"
[ -f "$STATE_FILE" ] || echo '{"wakes":{}}' > "$STATE_FILE"

now=$(date +%s)
state="$(cat "$STATE_FILE")"

shopt -s nullglob
tasks=( "$TASK_DIR"/*.json )
[ "${#tasks[@]}" -eq 0 ] && exit 0

alert() { # $1 = payload json
  echo "$(date '+%F %T') $1" >> "$ALERT_LOG"
  if [ -n "${TASK_SUPERVISOR_NOTIFY_CMD:-}" ]; then
    printf '%s' "$1" | bash -c "$TASK_SUPERVISOR_NOTIFY_CMD" || true
  fi
}

for tf in "${tasks[@]}"; do
  [ -f "$tf" ] || continue
  t="$(jq -c '.' "$tf" 2>/dev/null)" || continue
  id="$(jq -r '.id // empty' <<<"$t")"; [ -n "$id" ] || id="$(basename "$tf" .json)"
  pat="$(jq -r '.proc_pattern // empty' <<<"$t")"
  hb="$(jq -r '.heartbeat_file // empty' <<<"$t")"
  hb_max="$(jq -r '.heartbeat_max_age_secs // 600' <<<"$t")"
  auto_retry="$(jq -r '.auto_retry // true' <<<"$t")"
  max_retries="$(jq -r '.max_retries // 3' <<<"$t")"
  attempts="$(jq -r '.attempts // 0' <<<"$t")"
  done_check="$(jq -r '.done_check // empty' <<<"$t")"
  delivered="$(jq -r '.delivered // false' <<<"$t")"

  running=0
  if [ -n "$pat" ] && pgrep -f "$pat" >/dev/null 2>&1; then running=1; fi

  hb_fresh=0
  if [ -n "$hb" ] && [ -f "$hb" ]; then
    age=$(( now - $(stat -c %Y "$hb") ))
    [ "$age" -lt "$hb_max" ] && hb_fresh=1
  fi

  is_done=0
  if [ -n "$done_check" ] && bash -c "$done_check" >/dev/null 2>&1; then is_done=1; fi

  reason=""
  if [ -z "$pat" ] && [ -z "$hb" ] && [ -z "$done_check" ]; then
    reason="unmonitorable"   # no probe at all: cannot judge
  elif [ "$is_done" = 1 ] && [ "$delivered" != "true" ]; then
    reason="completed_not_delivered"
  elif [ "$running" = 0 ] && [ "$hb_fresh" = 0 ] && [ "$is_done" = 0 ]; then
    if [ "$auto_retry" != "true" ]; then
      reason="stalled_manual"   # non-idempotent: report only, never execute
    elif [ "$(( attempts + 1 ))" -gt "$max_retries" ]; then
      mv -f "$tf" "$FAILED_DIR/$(basename "$tf")"
      reason="max_retries_exceeded"
    else
      reason="stalled"
    fi
  fi

  [ -z "$reason" ] && continue

  last_wake="$(jq -r --arg id "$id" '.wakes[$id] // 0' <<<"$state")"
  if [ "$(( now - last_wake ))" -lt "$REWAKE_SECS" ]; then
    continue   # already alerted recently; give the consumer time to act
  fi

  resume_cmd="$(jq -r '.resume_cmd // empty' <<<"$t")"
  desc="$(jq -r '.description // empty' <<<"$t")"
  payload="$(jq -cn --arg id "$id" --arg reason "$reason" --arg desc "$desc" \
    --arg resume "$resume_cmd" --argjson attempts "$attempts" \
    --argjson max "$max_retries" --arg auto "$auto_retry" \
    '{id:$id, reason:$reason, description:$desc, resume_cmd:$resume, attempts:$attempts, max_retries:$max, auto_retry:($auto=="true")}')"
  state="$(jq -c --arg id "$id" --argjson now "$now" '.wakes[$id] = $now' <<<"$state")"
  printf '%s\n' "$state" > "$STATE_FILE"
  alert "$payload"
  exit 0   # at most one alert per poll, so consumers never stampede
done

exit 0
