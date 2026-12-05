// Keepalive Reloader — MV3 background service worker.
//
// Keeps a small set of web sessions alive by making sure a tab for each
// configured site exists and is reloaded on a schedule, so cookie/session
// expiry and "you have been logged out due to inactivity" pages are noticed
// (and usually prevented) before they matter.
//
// Design notes (learned the hard way):
// - Reloading must live in the service worker (chrome.alarms), NOT in a
//   content script: a content script in a tab that stays in the foreground
//   can postpone itself forever. The service worker can reload foreground,
//   background and discarded tabs alike.
// - "Ensure" alarm (30 min): guarantee the keep-alive tabs exist.
// - "Reload" alarm (first check 5 min after startup, then every 240 min):
//   reload every keep-alive tab.
// - Courtesy guard: if the user seems present, postpone and retry in
//   15 min — unless the tab has not loaded for >6h, then reload anyway so
//   the session cannot rot.
// - Presence is inferred from events the worker can actually see (tab
//   activations, window focus changes, non-self-caused loads of the active
//   keep-alive tab). Do NOT rely on chrome.idle: in some environments
//   (e.g. remote-desktop containers without an idle signal source) it
//   reports "active" forever and the guard would defer endlessly.
// - Every completed load of a keep-alive page (ours or the user's own
//   navigation) is timestamped, so a busy tab is left alone.
// - Tabs are regular (not pinned) and are converged into the last-focused
//   normal window, so they stay visible in the tab bar.
//
// Configure your sites in the KEEP array below (see config.example.js).

const KEEP = [
  { base: "https://example.com/", patterns: ["https://example.com/*"], host: "example" },
];
const RELOAD_PERIOD_MIN = 240;
const PRESENCE_WINDOW_MS = 15 * 60 * 1000;
const FORCE_AFTER_MS = 6 * 3600 * 1000;

async function targetWindowId() {
  try {
    const w = await chrome.windows.getLastFocused({ windowTypes: ["normal"] });
    if (w && typeof w.id === "number") return w.id;
  } catch (e) {}
  return undefined;
}

async function ensureTabs() {
  try {
    const windowId = await targetWindowId();
    for (const site of KEEP) {
      const tabs = await chrome.tabs.query({ url: site.patterns });
      if (tabs.length === 0) {
        const props = { url: site.base, active: false };
        if (windowId !== undefined) props.windowId = windowId;
        await chrome.tabs.create(props);
      } else {
        // Converge any strays: unpin and pull into the focused window.
        for (const t of tabs) {
          try {
            if (windowId !== undefined && t.windowId !== windowId) {
              await chrome.tabs.move(t.id, { windowId: windowId, index: -1 });
            }
            if (t.pinned) {
              await chrome.tabs.update(t.id, { pinned: false });
            }
          } catch (e) {}
        }
      }
    }
  } catch (e) {
    // never let the worker die loudly; next alarm retries
    console.warn("keepalive ensureTabs failed:", e);
  }
}

async function getStored(key) {
  try {
    const d = await chrome.storage.local.get(key);
    return d[key];
  } catch (e) {
    return undefined;
  }
}

async function setStored(key, value) {
  try { await chrome.storage.local.set({ [key]: value }); } catch (e) {}
}

// Presence: the user is probably at this browser if they recently switched
// tabs, refocused the window, or loaded a keep-alive page in the active tab
// themselves. Our own reloads/creations stamp lastSelfAction so the loads
// they cause are not mistaken for the user.
async function markPresence() { await setStored("lastPresence", Date.now()); }
chrome.tabs.onActivated.addListener(() => { markPresence(); });
try {
  chrome.windows.onFocusChanged.addListener((wid) => {
    if (wid !== chrome.windows.WINDOW_ID_NONE) markPresence();
  });
} catch (e) {}

async function reloadKeepTabs() {
  try {
    await ensureTabs();
    const now = Date.now();
    const last = (await getStored("lastLoad")) || {};
    const presence = (await getStored("lastPresence")) || 0;
    const userAround = now - presence <= PRESENCE_WINDOW_MS;
    let deferred = false;
    for (const site of KEEP) {
      const staleMs = now - (last[site.host] || 0);
      if (userAround && staleMs <= FORCE_AFTER_MS) {
        // Someone is using this browser right now; retry shortly instead
        // of yanking the page away. The >6h force rule still guarantees
        // several refreshes a day.
        deferred = true;
        continue;
      }
      const tabs = await chrome.tabs.query({ url: site.patterns });
      for (const t of tabs) {
        try {
          await setStored("lastSelfAction", Date.now());
          await chrome.tabs.reload(t.id);
          last[site.host] = now;
        } catch (e) {}
      }
    }
    await setStored("lastLoad", last);
    if (deferred) {
      chrome.alarms.create("reloadRetry", { delayInMinutes: 15 });
    }
  } catch (e) {
    console.warn("keepalive reloadKeepTabs failed:", e);
  }
}

// Timestamp every completed load of a keep-alive page, whoever caused it,
// so the reload alarm leaves freshly used tabs alone. A load of the ACTIVE
// tab that we did not cause ourselves also counts as user presence.
chrome.tabs.onUpdated.addListener(async (tabId, info, tab) => {
  if (info.status !== "complete" || !tab || !tab.url) return;
  for (const site of KEEP) {
    if (site.patterns.some((p) => matchUrl(p, tab.url))) {
      const last = (await getStored("lastLoad")) || {};
      last[site.host] = Date.now();
      await setStored("lastLoad", last);
      const selfAt = (await getStored("lastSelfAction")) || 0;
      if (tab.active && Date.now() - selfAt > 20 * 1000) markPresence();
    }
  }
});

function matchUrl(pattern, url) {
  // patterns here are simple "scheme://host/*" prefixes
  return url.startsWith(pattern.slice(0, -1));
}

function ensureAlarms() {
  // Callback style on purpose: works in every MV3 Chromium build.
  // Create only when missing: re-creating an existing periodic alarm on
  // every service-worker wake would keep pushing its next run out.
  try {
    chrome.alarms.get("ensure", (a) => {
      if (!a) chrome.alarms.create("ensure", { periodInMinutes: 30 });
    });
    chrome.alarms.get("reload", (a) => {
      if (!a) chrome.alarms.create("reload", { delayInMinutes: 5, periodInMinutes: RELOAD_PERIOD_MIN });
    });
  } catch (e) {}
}

chrome.runtime.onStartup.addListener(() => { ensureAlarms(); ensureTabs(); });
chrome.runtime.onInstalled.addListener(() => { ensureAlarms(); ensureTabs(); });
chrome.alarms.onAlarm.addListener((alarm) => {
  if (!alarm) return;
  // Heartbeat for outside diagnosis: lets a profile-side check confirm the
  // handlers really run (readable in the extension's local storage).
  try { chrome.storage.local.set({ lastAlarm: { name: alarm.name, at: Date.now() } }); } catch (e) {}
  if (alarm.name === "ensure") ensureTabs();
  if (alarm.name === "reload" || alarm.name === "reloadRetry") reloadKeepTabs();
});
ensureAlarms();
ensureTabs();
