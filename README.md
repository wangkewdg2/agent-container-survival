# agent-container-survival

A survival kit for AI agents that live in **ephemeral containers** — the
kind that get rebuilt several times a day. Every rebuild kills all
processes and wipes everything outside `$HOME`. This repo is the set of
small, boring, self-healing mechanisms that let long-running agent work
survive that anyway.

## The problem

Many hosted agent environments are not VMs you own. They are containers
that the platform rebuilds whenever it likes:

- **All processes die.** Your daemons, browser, and in-flight jobs are
  simply gone. Nothing restarts them unless you built the restart.
- **Only `$HOME` persists.** `/etc`, `/usr/local`, `/tmp` and everything
  else reset to the image. Tools "installed" last week are not there.
- **Nobody tells you.** There is no event, no webhook. You find out when
  something that should be running is not.

Treating such a container like a normal server fails quietly and
repeatedly. These tools treat rebuilds as a normal, expected event.

## Design principles

1. **Persist everything under `$HOME`.** Binaries, configs, state,
   checkpoints, logs, even the browser and its profile. If it is not
   under `$HOME`, assume it is already gone.
2. **Long tasks must be checkpointed and resumable.** A job registers
   itself, touches a heartbeat, and knows how to continue from its last
   checkpoint. Restarting is routine, not an incident.
3. **Detect, then restore — idempotently.** A sentinel notices the
   rebuild; a restore script repairs the damage. Both are safe to run
   any number of times, and healthy runs are silent.
4. **Watchdogs heal silently; humans hear about failures, not health.**
   A watchdog that cries wolf gets disabled. These log locally, fix what
   they can, and only escalate what they cannot.
5. **Never auto-rerun what is not idempotent.** The supervisor reports
   non-idempotent stalled jobs to a human/agent instead of executing
   them. Retry budgets are explicit and counted on disk.
6. **Push heavy long work off the box when you can.** If a job can run
   on a real server you control (backgrounded with `nohup`/`tmux`/
   `systemd`, progress on disk), the container is just the commander —
   a rebuild costs you a reconnect, not the job.

## Components

| Folder | What it does |
|---|---|
| [`sentinel/`](sentinel/) | Detects rebuilds: a marker file in rebuild-wiped territory (`/etc`) vs. the expected ID under `$HOME`. On detection it logs the time, re-arms, and triggers restore. |
| [`restore/`](restore/) | Idempotent post-rebuild restoration: tools live under `$HOME` (example: a portable Chrome extracted from its `.deb`, cached in `$HOME`), and the script repairs the PATH glue rebuilds wipe. |
| [`task-supervisor/`](task-supervisor/) | Registry-based watchdog for long tasks: JSON manifests with process/heartbeat/done probes, stall detection, retry budgets, and an alert hook a worker agent (or human) consumes. Never auto-reruns non-idempotent jobs. |
| [`keepalive-extension/`](keepalive-extension/) | MV3 browser extension that keeps configured sessions alive: a service worker ensures the tabs exist and reloads them on a schedule, presence-aware so it does not fight the user. |
| [`browser-watchdog/`](browser-watchdog/) | Cron watchdog for a containerized browser: starts the container if it is down, restarts it if the browser's main process died. Nothing more. |

## Quick start

```sh
git clone https://github.com/wangkewdg2/agent-container-survival.git
cd agent-container-survival

# 1. Arm the rebuild sentinel (first run only arms; later runs detect).
./sentinel/sentinel.sh

# 2. Schedule the checks (adjust paths):
#    hourly sentinel + restore trigger
#      17 * * * *  $HOME/agent-container-survival/sentinel/sentinel.sh
#    task supervisor every 3 minutes
#      */3 * * * * $HOME/agent-container-survival/task-supervisor/task-supervisor.sh
#    browser watchdog every 10 minutes
#      */10 * * * * BROWSER_CONTAINER=my-browser $HOME/agent-container-survival/browser-watchdog/watch.sh

# 3. Register a long task (see task-supervisor/example-manifest.json)
#    and have the task touch its heartbeat file as it works.

# 4. Load the keepalive extension in your browser and edit its KEEP list
#    (keepalive-extension/config.example.js).
```

Each component folder has its own README with assumptions and adaptation
notes; every component works standalone — adopt only the pieces you need.

## Limitations

- Detection is poll-based: the sentinel notices a rebuild up to one
  interval late, and in-flight (non-checkpointed) work at rebuild time
  is still lost. Checkpointing is the job's job.
- The restore example targets Debian/Ubuntu containers (`dpkg-deb`,
  `apt`, `sudo`). The patterns transfer; the package commands may not.
- The task supervisor needs `bash`, `jq` and `pgrep`; the browser pieces
  assume Chromium/Chrome.
- These tools assume `$HOME` really is persistent. If your platform
  wipes that too, you need an off-box sync as well — that is a different
  kit.

## Provenance

These are generalized, scrubbed versions of tools that run in production
in exactly such an environment (multiple rebuilds a day, every day).
Site names, hosts and credentials from that deployment are not in this
repo; everything environment-specific is a parameter.

## License

MIT — see [LICENSE](LICENSE).
