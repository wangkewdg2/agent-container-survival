# task-supervisor/

A standalone watchdog for long-running tasks, extracted from a hook that
supervised AI-agent jobs on an ephemeral host.

## The problem

Long jobs (renders, downloads, multi-hour agent work) outlive the things
that started them: the container is rebuilt, the shell session dies, the
orchestrator forgets. Without a registry, a dead job is indistinguishable
from a slow one, and nobody resumes it.

## How it works

1. When a long job starts, it **registers itself**: one JSON manifest in
   `$TASK_DIR` (default `$HOME/watchdog/tasks/`). See
   `example-manifest.json` for the format. The job touches its heartbeat
   file as it progresses and knows how to resume (`resume_cmd`).
2. `task-supervisor.sh` polls every few minutes (cron is fine). Per task:
   - process alive (via `proc_pattern`) or heartbeat fresh → healthy;
   - `done_check` true but `delivered` not set → alert
     `completed_not_delivered` (finished work nobody picked up is a real
     failure mode);
   - process gone, heartbeat stale, not done → **stalled**:
     - `auto_retry: false` → alert only. Non-idempotent jobs are *never*
       auto-rerun.
     - retries exhausted → manifest moves to `tasks-failed/`, alert
       `max_retries_exceeded`.
     - otherwise → alert `stalled`.
   - no probes at all → alert `unmonitorable`.
3. An alert is a JSON line appended to `supervisor-alerts.log`, plus an
   optional hook: if `TASK_SUPERVISOR_NOTIFY_CMD` is set, it runs with the
   alert JSON on stdin. After an alert, the same task is not re-alerted for
   `REWAKE_SECS` (default 30 min), and at most one alert fires per poll.

## The consumer contract

The supervisor deliberately does not resume jobs itself. In the original
deployment the alert woke an AI worker agent, which would:

1. re-read the manifest (someone else may have handled it meanwhile);
2. for `stalled`: increment `attempts` in the manifest, run `resume_cmd`,
   verify the output, and delete the manifest on success;
3. for `completed_not_delivered`: verify and deliver, then delete the
   manifest or set `delivered: true`;
4. for `stalled_manual` / `unmonitorable` / `max_retries_exceeded`: do not
   execute anything — report to a human.

A cron job, a systemd service, or a human on-call can implement the same
contract. The safety rules that matter: verify state before acting, count
attempts in the manifest (not in memory), and never auto-rerun a job that
was not declared idempotent.

## Assumptions

- `bash`, `jq`, `pgrep` available. Manifests and state live under `$HOME`
  so they survive rebuilds.
- Heartbeats are the job's own responsibility; the supervisor only reads
  file mtimes.
