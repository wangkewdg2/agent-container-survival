# browser-watchdog/

A tiny cron watchdog for a browser that runs in a Docker container (for
example a remote-desktop browser your agent depends on).

## What it does

Every run (schedule it every ~10 minutes):

1. Container not running → `docker start`, wait for it to come up.
2. Container running but no Chromium **main** process inside →
   `docker restart`. The main process is identified as a chromium process
   whose command line has `--user-data-dir` and no `--type=` (renderers
   and utilities all carry `--type=`).
3. `docker exec` itself failed → log a warning and skip the round instead
   of restarting blindly.

It deliberately does nothing else: no cookie handling, no extension
management, no page interaction. "Browser is alive" is a separate concern
from "session is alive" (that is what `../keepalive-extension/` is for).

## Config

- `BROWSER_CONTAINER` — container name (default `agent-browser`).
- `BROWSER_WATCH_LOG` — log path (default `watch.log` beside the script).

## Assumptions

- Docker accessible via `sudo docker` from the cron user.
- The browser is Chromium/Chrome with a `--user-data-dir` argument.
- Note the `[c]hromium` pgrep trick: a plain `pgrep -f chromium` can match
  the watchdog's own command line and report the browser alive forever.
