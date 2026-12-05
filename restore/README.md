# restore/

Idempotent post-rebuild restoration of the tools your agent depends on.

## Why

In an ephemeral container, a rebuild wipes everything outside `$HOME` —
including `/usr/local/bin`. Tools installed "normally" vanish; tools that
live under `$HOME` survive but lose their PATH glue. This script bridges
that gap: binaries live in `$HOME`, and the script re-creates the thin
system-level links and reinstalls only what is genuinely missing.

## What the example does

- Keeps a portable Chrome in `$HOME/chrome`, extracted from the official
  `.deb`. The `.deb` itself is cached in `$HOME/restore/`, so most rebuilds
  need no network at all.
- Re-creates `/usr/local/bin/google-chrome` → `$HOME/bin/google-chrome`
  on every run.
- Symlinks Playwright's expected Chromium paths to the same binary (useful
  where Playwright's own browser CDN is blocked or slow).
- Installs `ffmpeg` via apt if missing.
- Logs to `$HOME/logs/restore/restore.log`.

## Assumptions

- Debian/Ubuntu-like container, `dpkg-deb` available, `sudo` available for
  the two privileged fixups (PATH symlink fallback, chrome-sandbox setuid).
- `$HOME` is persistent; everything else is not.

## Adapting it

- Replace Chrome/ffmpeg with your own critical tools; keep the pattern:
  check → restore from a `$HOME` cache first → fall back to the network →
  log, never fail hard.
- Add your own daemons at the marked spot, guarded so re-runs are no-ops.
- Adjust the Playwright revision paths to your Playwright version.
