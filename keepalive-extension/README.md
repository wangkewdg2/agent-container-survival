# keepalive-extension/

An MV3 browser extension that keeps a small set of web sessions alive.

## Why

Agent workflows often depend on a browser that stays logged in to a few
sites. Sessions rot silently: the tab gets discarded, the cookie expires,
and the next automated run discovers the logout at the worst moment. This
extension keeps one tab per configured site open and reloads it on a
schedule, so the session is exercised regularly and a dead one is noticed
early.

## How it works

- **Service worker owns everything** (`background.js`, driven by
  `chrome.alarms`). Reloading from a content script is a trap: a tab that
  stays in the foreground can postpone a content-script timer forever.
- **Ensure alarm (30 min):** if no tab matches a configured site, open one
  (in the background, in the last-focused window, unpinned).
- **Reload alarm (every 240 min):** reload all keep-alive tabs.
- **Courtesy guard:** if the user seems present (recent tab switch, window
  focus, or a self-caused-load check), defer and retry in 15 min — but
  force the reload once a tab has not loaded for over 6 hours.
- **Presence is event-based, not `chrome.idle`-based.** In environments
  without an idle signal source (some remote-desktop containers),
  `chrome.idle` reports "active" forever and an idle-based guard would
  defer endlessly.
- The worker stamps `lastAlarm` into `chrome.storage.local` on every
  alarm, so an outside health check can confirm the handlers really run
  (service-worker script caches can silently serve a stale build after an
  update; if your edits "don't take", clear the profile's
  `Service Worker` directory once).

## Configure

Edit the `KEEP` array at the top of `background.js` — see
`config.example.js`. Each entry: a `base` URL to open when missing,
`patterns` to find existing tabs, and a short `host` key.

## Install

Load unpacked via `chrome://extensions` (developer mode), or launch the
browser with `--load-extension=<path>` — see `autostart.example.sh`, which
also pins the profile to a directory under `$HOME` so the tabs and the
extension state survive container rebuilds.

## Assumptions

- Chromium/Chrome with MV3 support. Permissions are minimal:
  `tabs`, `alarms`, `storage`. No content scripts, no network access.
