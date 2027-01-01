const api = typeof browser !== "undefined" ? browser : chrome;

const CANDIDATE_PORTS = [52520, 52521, 52522, 52523, 52524, 52525, 52526, 52527, 52528, 52529, 52530];
const STORAGE_KEY_SESSIONS = "clipshare_tab_sessions_v1";
const STORAGE_KEY_CLIENT = "clipshare_client_id_v1";

let activeBaseUrl = "http://127.0.0.1:52520";
const tabSessions = new Map();
let cachedClientId = null;
let cachedBrowserName = null;
let observedIsBrave = false;
let pushTimer = null;
let longPollRunning = false;
let stateRestored = false;

async function getClientId() {
  if (cachedClientId) return cachedClientId;
  try {
    if (api.storage && api.storage.session) {
      const res = await api.storage.session.get(STORAGE_KEY_CLIENT);
      if (res && res[STORAGE_KEY_CLIENT]) {
        cachedClientId = res[STORAGE_KEY_CLIENT];
        return cachedClientId;
      }
      cachedClientId = `ext-${Math.random().toString(36).slice(2, 10)}-${Date.now().toString(36)}`;
      await api.storage.session.set({ [STORAGE_KEY_CLIENT]: cachedClientId });
      return cachedClientId;
    }
  } catch (_) {}
  cachedClientId = `ext-${Math.random().toString(36).slice(2, 10)}-${Date.now().toString(36)}`;
  return cachedClientId;
}

async function restoreStoredSessions() {
  if (stateRestored) return;
  stateRestored = true;
  try {
    if (api.storage && api.storage.session) {
      const res = await api.storage.session.get(STORAGE_KEY_SESSIONS);
      const saved = res && res[STORAGE_KEY_SESSIONS];
      if (saved && typeof saved === "object") {
        const now = Date.now();
        for (const [k, v] of Object.entries(saved)) {
          if (v && v.hasMedia && now - (v.seenAt || 0) < 90000) {
            tabSessions.set(k, v);
          }
        }
      }
    }
  } catch (_) {}
}

async function persistSessions() {
  try {
    if (api.storage && api.storage.session) {
      const obj = {};
      for (const [k, v] of tabSessions.entries()) {
        obj[k] = v;
      }
      await api.storage.session.set({ [STORAGE_KEY_SESSIONS]: obj });
    }
  } catch (_) {}
}

async function detectBrowserName() {
  if (observedIsBrave) return "Brave";
  try {
    if (typeof navigator !== "undefined" && navigator.brave && (await navigator.brave.isBrave())) {
      observedIsBrave = true;
      return "Brave";
    }
  } catch (_) {}
  const ua = (typeof navigator !== "undefined" && navigator.userAgent) || "";
  if (ua.includes("Edg/")) return "Edge";
  if (ua.includes("OPR/") || ua.includes("Opera")) return "Opera";
  if (ua.includes("Vivaldi")) return "Vivaldi";
  if (ua.includes("Firefox/")) return "Firefox";
  if (ua.includes("Chrome/")) return "Chrome";
  return "Browser";
}

async function getBrowserName() {
  if (observedIsBrave) return "Brave";
  if (!cachedBrowserName) {
    cachedBrowserName = await detectBrowserName();
  }
  return cachedBrowserName;
}

async function resolveDesktopEndpoint() {
  try {
    const res = await fetch(`${activeBaseUrl}/api/ping`, { cache: "no-store", headers: { "X-ClipShare-Extension": "1" } });
    if (res.ok && (await res.json()).capabilities?.mediaControl) return activeBaseUrl;
  } catch (_) {}

  for (const p of CANDIDATE_PORTS) {
    const candidate = `http://127.0.0.1:${p}`;
    try {
      const res = await fetch(`${candidate}/api/ping`, { cache: "no-store", headers: { "X-ClipShare-Extension": "1" } });
      if (res.ok && (await res.json()).capabilities?.mediaControl) {
        activeBaseUrl = candidate;
        return candidate;
      }
    } catch (_) {}
  }
  return null;
}

async function getActiveTabIds() {
  return new Promise((resolve) => {
    try {
      api.tabs.query({ active: true }, (tabs) => {
        if (!Array.isArray(tabs)) return resolve(new Set());
        resolve(new Set(tabs.map((t) => t.id)));
      });
    } catch (_) {
      resolve(new Set());
    }
  });
}

async function pushSessionsToDesktop() {
  await restoreStoredSessions();
  const endpoint = await resolveDesktopEndpoint();
  if (!endpoint) return;

  const clientId = await getClientId();
  const browserName = await getBrowserName();
  const activeTabIds = await getActiveTabIds();
  const now = Date.now();

  const sessions = [];
  let changedMap = false;
  for (const [key, entry] of tabSessions.entries()) {
    if (now - entry.seenAt > 90000) {
      tabSessions.delete(key);
      changedMap = true;
      continue;
    }
    if (!entry.hasMedia || entry.status === "Ended") {
      tabSessions.delete(key);
      changedMap = true;
      continue;
    }
    sessions.push({
      sessionId: `ext:${browserName.toLowerCase()}:${entry.tabId}:${entry.frameId}`,
      sourceType: "extension",
      browserOrApp: browserName,
      siteName: entry.siteName || "Browser",
      title: entry.title || "Media Playback",
      artist: entry.artist || entry.siteName || browserName,
      status: entry.status || (entry.playing ? "Playing" : "Paused"),
      playing: Boolean(entry.playing),
      buffering: Boolean(entry.buffering),
      currentTime: Number(entry.currentTime || 0),
      duration: Number(entry.duration || 0),
      playbackRate: Number(entry.playbackRate) > 0 ? Number(entry.playbackRate) : 1,
      volume: typeof entry.volume === "number" ? entry.volume : 1.0,
      muted: Boolean(entry.muted),
      artworkUrl: entry.artworkUrl || "",
      tabUrl: entry.tabUrl || "",
      isActiveTab: activeTabIds.has(entry.tabId),
      canSeek: Boolean(entry.canSeek),
      canControlVolume: true,
      canNextPrev: Boolean(entry.canNextPrev),
      updatedAtMs: Number(entry.updatedAtMs) || entry.seenAt
    });
  }
  if (changedMap) persistSessions();

  try {
    const res = await fetch(`${endpoint}/api/media/browser-sessions`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-ClipShare-Extension": "1" },
      body: JSON.stringify({
        clientId,
        browserName,
        sessions
      })
    });
    if (res.ok) {
      const data = await res.json();
      if (data && Array.isArray(data.commands) && data.commands.length > 0) {
        await handleIncomingCommands(data.commands);
      }
    }
  } catch (_) {}
}

function schedulePush(immediate = false) {
  if (immediate) {
    if (pushTimer) {
      clearTimeout(pushTimer);
      pushTimer = null;
    }
    pushSessionsToDesktop();
    return;
  }
  if (!pushTimer) {
    pushTimer = setTimeout(() => {
      pushTimer = null;
      pushSessionsToDesktop();
    }, 150);
  }
}

async function handleIncomingCommands(commands) {
  for (const cmd of commands) {
    const sid = cmd.sessionId || "";
    const parts = sid.split(":"); // ext:browser:tabId:frameId
    const tabId = parts.length >= 3 ? parseInt(parts[2], 10) : NaN;
    const frameId = parts.length >= 4 ? parseInt(parts[3], 10) : 0;
    if (Number.isNaN(tabId)) continue;

    if (cmd.action === "focus_tab") {
      try {
        api.tabs.update(tabId, { active: true }, (tab) => {
          if (tab && tab.windowId !== undefined && api.windows) {
            api.windows.update(tab.windowId, { focused: true });
          }
        });
      } catch (_) {}
      continue;
    }

    try {
      const sendOpts = Number.isInteger(frameId) ? { frameId } : undefined;
      const payload = {
        type: "CLIPSHARE_MEDIA_COMMAND",
        action: cmd.action,
        value: cmd.value,
        position: cmd.position
      };
      if (sendOpts) {
        api.tabs.sendMessage(tabId, payload, sendOpts, () => void api.runtime.lastError);
      } else {
        api.tabs.sendMessage(tabId, payload, () => void api.runtime.lastError);
      }
    } catch (_) {}
  }
}

async function startCommandLongPoll() {
  if (longPollRunning) return;
  longPollRunning = true;
  await restoreStoredSessions();
  const clientId = await getClientId();

  let failStreak = 0;
  while (longPollRunning) {
    const endpoint = await resolveDesktopEndpoint();
    if (!endpoint) {
      failStreak = Math.min(failStreak + 1, 4);
      await new Promise((r) => setTimeout(r, 1500 + failStreak * 500));
      continue;
    }
    if (failStreak > 0 && tabSessions.size > 0) {
      // Desktop app restarted or reconnected: immediately re-sync open browser sessions
      pushSessionsToDesktop();
    }
    failStreak = 0;

    const controller = new AbortController();
    const abortTimeout = setTimeout(() => controller.abort(), 19000);
    try {
      const url = `${endpoint}/api/media/browser-commands?clientId=${encodeURIComponent(clientId)}&waitMs=15000`;
      const res = await fetch(url, { signal: controller.signal, cache: "no-store", headers: { "X-ClipShare-Extension": "1" } });
      clearTimeout(abortTimeout);
      if (res.ok) {
        const data = await res.json();
        if (data && Array.isArray(data.commands) && data.commands.length > 0) {
          await handleIncomingCommands(data.commands);
        }
      } else {
        failStreak += 1;
        await new Promise((r) => setTimeout(r, 1200));
      }
    } catch (_) {
      clearTimeout(abortTimeout);
      failStreak += 1;
      await new Promise((r) => setTimeout(r, 1200));
    }
  }
}

function injectIntoExistingTabs() {
  try {
    api.tabs.query({}, (tabs) => {
      if (!Array.isArray(tabs)) return;
      for (const tab of tabs) {
        if (!tab.id || !tab.url) continue;
        if (!/^https?:\/\//i.test(tab.url)) continue;
        if (api.scripting && api.scripting.executeScript) {
          api.scripting.executeScript(
            { target: { tabId: tab.id, allFrames: true }, files: ["content.js"] },
            () => {
              void api.runtime.lastError;
              api.tabs.sendMessage(tab.id, { type: "CLIPSHARE_PING_MEDIA" }, () => void api.runtime.lastError);
            }
          );
        } else {
          api.tabs.sendMessage(tab.id, { type: "CLIPSHARE_PING_MEDIA" }, () => void api.runtime.lastError);
        }
      }
    });
  } catch (_) {}
}

api.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg) return false;
  if (msg.type === "CLIPSHARE_MEDIA_STATE" && sender && sender.tab) {
    const tabId = sender.tab.id;
    const frameId = typeof sender.frameId === "number" ? sender.frameId : 0;
    const key = `${tabId}:${frameId}`;
    const payload = msg.payload || {};
    if (payload.isBrave) {
      observedIsBrave = true;
      cachedBrowserName = "Brave";
    }

    restoreStoredSessions().then(() => {
      if (!payload.hasMedia || payload.status === "Ended") {
        if (tabSessions.has(key)) {
          tabSessions.delete(key);
          persistSessions();
          schedulePush(true);
        }
      } else {
        tabSessions.set(key, {
          ...payload,
          tabId,
          frameId,
          tabUrl: payload.tabUrl || sender.tab.url || "",
          seenAt: Date.now()
        });
        persistSessions();
        schedulePush(false);
      }
    });
    return false;
  }

  if (msg.type === "CLIPSHARE_POPUP_STATUS") {
    Promise.all([restoreStoredSessions(), resolveDesktopEndpoint(), getBrowserName()]).then(([, endpoint, browserName]) => {
      sendResponse({
        connected: Boolean(endpoint),
        endpoint: endpoint || activeBaseUrl,
        browserName,
        sessions: Array.from(tabSessions.values())
      });
    });
    return true;
  }

  return false;
});

api.tabs.onRemoved.addListener((tabId) => {
  restoreStoredSessions().then(() => {
    let removed = false;
    for (const key of Array.from(tabSessions.keys())) {
      if (key.startsWith(`${tabId}:`)) {
        tabSessions.delete(key);
        removed = true;
      }
    }
    if (removed) {
      persistSessions();
      schedulePush(true);
    }
  });
});

api.tabs.onActivated.addListener(() => {
  restoreStoredSessions().then(() => {
    if (tabSessions.size > 0) {
      schedulePush(false);
    }
  });
});

api.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  if (changeInfo.status === "complete" && tab && tab.url && /^https?:\/\//i.test(tab.url)) {
    api.tabs.sendMessage(tabId, { type: "CLIPSHARE_PING_MEDIA" }, () => void api.runtime.lastError);
  }
});

if (api.runtime.onInstalled) {
  api.runtime.onInstalled.addListener(() => injectIntoExistingTabs());
}
if (api.runtime.onStartup) {
  api.runtime.onStartup.addListener(() => injectIntoExistingTabs());
}

if (api.alarms) {
  api.alarms.create("clipshare-media-keepalive", { periodInMinutes: 0.5 });
  api.alarms.onAlarm.addListener((alarm) => {
    if (alarm && alarm.name === "clipshare-media-keepalive") {
      startCommandLongPoll();
      restoreStoredSessions().then(() => {
        if (tabSessions.size > 0) pushSessionsToDesktop();
      });
    }
  });
}

setInterval(() => {
  if (tabSessions.size > 0) {
    pushSessionsToDesktop();
  }
}, 5000);

injectIntoExistingTabs();
startCommandLongPoll();
