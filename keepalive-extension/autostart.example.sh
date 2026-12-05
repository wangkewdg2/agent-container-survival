#!/bin/sh
# Example: launch Chromium at desktop startup with this extension loaded,
# using a persistent profile under $HOME so tabs and logins survive rebuilds.
# Adapt paths and flags to your environment; keep it POSIX sh if your
# session manager executes it with sh.
sleep 2
exec chromium \
  --no-sandbox \
  --user-data-dir="$HOME/chromium-data" \
  --password-store=basic \
  --start-maximized \
  --disable-dev-shm-usage \
  --load-extension="$HOME/keepalive-ext" \
  "https://example.com/"
