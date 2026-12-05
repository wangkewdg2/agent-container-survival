# sentinel/

Detect "the container was rebuilt while I wasn't looking" — reliably,
with one file.

## How it works

- A **marker file** is planted at a path a rebuild wipes (default
  `/etc/container-sentinel`), containing a random ID.
- The **expected ID** is stored under `$HOME`
  (`$HOME/.container-sentinel-id`), which survives rebuilds.
- Each check (cron, hourly is fine):
  - marker matches → nothing happened, exit silently;
  - marker missing or different → a rebuild happened: append the
    detection time to `$HOME/logs/rebuild-log.md`, **re-arm** the marker
    (so it does not fire twice), optionally notify, and run the restore
    script (`../restore/restore.sh` by default).

The first ever run only arms the sentinel — deployment is not a rebuild.

## Why not just check uptime / boot time?

Boot time works too, but it is easy to misread across timezones and clock
changes, and it tells you nothing once the machine has been up a while.
The marker pattern is unambiguous, survives partial wipes (anything that
resets `/etc` counts), and doubles as a deployment check: if the marker
is gone, system-level state is gone, period.

## Config (environment variables)

| Variable | Default |
|---|---|
| `SENTINEL_MARKER` | `/etc/container-sentinel` |
| `SENTINEL_ID_FILE` | `$HOME/.container-sentinel-id` |
| `SENTINEL_LOG` | `$HOME/logs/rebuild-log.md` |
| `RESTORE_CMD` | bundled `../restore/restore.sh` if present |
| `SENTINEL_NOTIFY_CMD` | *(unset)* — command run with a message on stdin |

## Assumptions

- Write access to the marker path (directly or via `sudo`).
- Detection lags the rebuild by up to one check interval; the log
  records *detection* time, labelled as such.
