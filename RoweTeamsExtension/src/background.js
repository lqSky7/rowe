// Rowe — Teams Deadlines MV3 Background Service Worker
// Handles Rowe authentication (Account JWT with silent refresh OR API Connection Token),
// deduplicated syncing to RoweServer, periodic tab polling via chrome.alarms, and badge updates.

const DEFAULT_SERVER_URL = "https://rowe.traverses.dpdns.org";
const ALARM_NAME = "rowe-teams-periodic-scan";

const TEAMS_URL_PATTERNS = [
  "https://*.cloud.microsoft/*",
  "https://*.teams.microsoft.com/*",
  "https://*.onenote.com/*",
  "https://*.office.com/*",
];

function normalizeBaseUrl(raw) {
  let u = (raw || DEFAULT_SERVER_URL).trim();
  if (!u) u = DEFAULT_SERVER_URL;
  if (!/^https?:\/\//i.test(u)) u = "https://" + u;
  return u.replace(/\/+$/, "");
}

function getLocalTodayKey() {
  const now = new Date();
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, "0");
  const d = String(now.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

function daysUntilDeadline(dueDateStr, dueAtStr) {
  let dueDay = null;
  if (dueDateStr && /^\d{4}-\d{2}-\d{2}$/.test(dueDateStr)) {
    const [y, m, d] = dueDateStr.split("-").map(Number);
    dueDay = new Date(y, m - 1, d);
  } else if (dueAtStr) {
    const parsed = new Date(dueAtStr);
    if (!Number.isNaN(parsed.getTime())) {
      dueDay = new Date(parsed.getFullYear(), parsed.getMonth(), parsed.getDate());
    }
  }
  if (!dueDay) return null;
  const now = new Date();
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  return Math.round((dueDay.getTime() - today.getTime()) / 86400000);
}

async function loadState() {
  const data = await chrome.storage.local.get([
    "serverUrl",
    "authMode",
    "accessToken",
    "refreshToken",
    "user",
    "connectionUrl",
    "connectionToken",
    "autoSyncEnabled",
    "autoPinWithinDays",
    "cachedAssignments",
    "lastSyncAt",
    "lastSyncSummary",
    "lastSyncError",
    "lastSyncedFingerprint",
    "lastScanDiag",
  ]);
  return {
    serverUrl: normalizeBaseUrl(data.serverUrl || DEFAULT_SERVER_URL),
    authMode: data.authMode || "account",
    accessToken: data.accessToken || "",
    refreshToken: data.refreshToken || "",
    user: data.user || null,
    connectionUrl: (data.connectionUrl || "").trim().replace(/\/+$/, ""),
    connectionToken: (data.connectionToken || "").trim(),
    autoSyncEnabled: data.autoSyncEnabled !== false,
    autoPinWithinDays: Number(data.autoPinWithinDays) > 0 ? Number(data.autoPinWithinDays) : 3,
    cachedAssignments: data.cachedAssignments && typeof data.cachedAssignments === "object" ? data.cachedAssignments : {},
    lastSyncAt: data.lastSyncAt || null,
    lastSyncSummary: data.lastSyncSummary || null,
    lastSyncError: data.lastSyncError || null,
    lastSyncedFingerprint: data.lastSyncedFingerprint || "",
    lastScanDiag: data.lastScanDiag || null,
  };
}

function isAuthenticated(state) {
  if (state.authMode === "connection") {
    return Boolean(state.connectionUrl);
  }
  return Boolean(state.accessToken);
}

async function updateBadge(cachedAssignments, thresholdDays = 3) {
  const items = Object.values(cachedAssignments || {});
  let urgentCount = 0;
  for (const item of items) {
    if (item.status === "completed") continue;
    const days = daysUntilDeadline(item.dueDate, item.dueAt);
    if (item.status === "past_due" || (days !== null && days < thresholdDays)) {
      urgentCount++;
    }
  }
  try {
    if (urgentCount > 0) {
      await chrome.action.setBadgeText({ text: String(urgentCount) });
      await chrome.action.setBadgeBackgroundColor({ color: "#6264A7" });
    } else {
      await chrome.action.setBadgeText({ text: "" });
    }
  } catch {}
}

async function loginWithAccount(serverUrl, email, password) {
  const base = normalizeBaseUrl(serverUrl);
  const resp = await fetch(`${base}/api/v1/auth/login`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email: email.trim(), password }),
  });
  const body = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    throw new Error(body.error || `Sign-in failed (${resp.status})`);
  }
  await chrome.storage.local.set({
    serverUrl: base,
    authMode: "account",
    accessToken: body.accessToken,
    refreshToken: body.refreshToken || "",
    user: body.user || { email: email.trim() },
    lastSyncError: null,
  });
  return body;
}

async function refreshAccessToken(state) {
  if (!state.refreshToken) return null;
  const resp = await fetch(`${state.serverUrl}/api/v1/auth/refresh`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ refreshToken: state.refreshToken }),
  });
  if (!resp.ok) return null;
  const body = await resp.json().catch(() => null);
  if (!body || !body.accessToken) return null;
  await chrome.storage.local.set({
    accessToken: body.accessToken,
    refreshToken: body.refreshToken || state.refreshToken,
    user: body.user || state.user,
  });
  return body.accessToken;
}

async function saveConnectionAuth(connectionUrl, connectionToken) {
  const cleanUrl = connectionUrl.trim().replace(/\/+$/, "");
  if (!cleanUrl) throw new Error("Connection URL is required");
  const headers = { Accept: "application/json" };
  if (connectionToken.trim()) {
    headers["Authorization"] = `Bearer ${connectionToken.trim()}`;
  }
  const resp = await fetch(cleanUrl, { method: "GET", headers });
  const body = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    throw new Error(body.error || `Connection check failed (${resp.status})`);
  }
  await chrome.storage.local.set({
    authMode: "connection",
    connectionUrl: cleanUrl,
    connectionToken: connectionToken.trim(),
    user: { displayName: body.name || "API Connection", email: body.documentScope || "API" },
    lastSyncError: null,
  });
  return body;
}

async function postTeamsSync(state, assignments, todayDate) {
  const payload = {
    assignments,
    todayDate: todayDate || getLocalTodayKey(),
    autoPinWithinDays: state.autoPinWithinDays,
  };

  if (state.authMode === "connection") {
    const endpoint = `${state.connectionUrl}/integrations/teams/sync`;
    const headers = {
      "Content-Type": "application/json",
      "X-Rowe-Device-Id": "teams-chrome-extension",
    };
    if (state.connectionToken) {
      headers["Authorization"] = `Bearer ${state.connectionToken}`;
    }
    const resp = await fetch(endpoint, {
      method: "POST",
      headers,
      body: JSON.stringify(payload),
    });
    const body = await resp.json().catch(() => ({}));
    if (!resp.ok) {
      throw new Error(body.error || `Sync failed (${resp.status})`);
    }
    return body;
  }

  // Account JWT mode with automatic 401 refresh retry
  const endpoint = `${state.serverUrl}/api/v1/integrations/teams/sync`;
  let token = state.accessToken;
  let resp = await fetch(endpoint, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${token}`,
      "X-Rowe-Device-Id": "teams-chrome-extension",
    },
    body: JSON.stringify(payload),
  });

  if (resp.status === 401 && state.refreshToken) {
    const refreshed = await refreshAccessToken(state);
    if (refreshed) {
      token = refreshed;
      resp = await fetch(endpoint, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${token}`,
          "X-Rowe-Device-Id": "teams-chrome-extension",
        },
        body: JSON.stringify(payload),
      });
    }
  }

  const body = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    throw new Error(body.error || `Sync failed (${resp.status})`);
  }
  return body;
}

function assignmentCacheKey(a) {
  if (a.externalId) return a.externalId.toLowerCase();
  return `tc:${(a.courseName || "").trim().toLowerCase()}|${(a.title || "").trim().toLowerCase()}`;
}

function assignmentTitleKey(a) {
  return (a.title || "").trim().toLowerCase();
}

function assignmentTitleCourseKey(a) {
  return `${(a.courseName || "").trim().toLowerCase()}|${assignmentTitleKey(a)}`;
}

async function handleCapturedAssignments(incoming, todayDate, force = false) {
  const state = await loadState();
  const cache = { ...state.cachedAssignments };
  const nowIso = new Date().toISOString();

  // Build reverse lookup so an incoming item with/without externalId updates any existing entry cleanly
  const findExistingCacheKey = (item) => {
    const primary = assignmentCacheKey(item);
    if (cache[primary]) return primary;
    const tc = assignmentTitleCourseKey(item);
    const tOnly = assignmentTitleKey(item);
    for (const [k, existing] of Object.entries(cache)) {
      if (assignmentTitleCourseKey(existing) === tc) return k;
      if (tOnly && assignmentTitleKey(existing) === tOnly && (!item.courseName || !existing.courseName)) {
        return k;
      }
    }
    return primary;
  };

  for (const item of incoming || []) {
    if (!item || !item.title || !item.title.trim()) continue;
    const existingKey = findExistingCacheKey(item);
    const prev = cache[existingKey] || {};
    const targetKey = item.externalId ? assignmentCacheKey(item) : existingKey;
    if (targetKey !== existingKey) {
      delete cache[existingKey];
    }
    // Completed ALWAYS wins so a turned-in assignment never reverts to forthcoming
    const mergedStatus =
      item.status === "completed" || prev.status === "completed"
        ? "completed"
        : item.status || prev.status || "forthcoming";
    cache[targetKey] = {
      ...prev,
      ...item,
      status: mergedStatus,
      courseName: item.courseName || prev.courseName || "",
      points: item.points || prev.points || "",
      dueAt: item.dueAt || prev.dueAt || "",
      dueDate: item.dueDate || prev.dueDate || "",
      dueTime: item.dueTime || prev.dueTime || "",
      seenAt: nowIso,
    };
  }

  await chrome.storage.local.set({ cachedAssignments: cache });
  await updateBadge(cache, state.autoPinWithinDays);

  if (!isAuthenticated(state)) {
    return { ok: false, reason: "not_signed_in", cachedCount: Object.keys(cache).length };
  }
  if (!state.autoSyncEnabled && !force) {
    return { ok: true, skipped: "auto_sync_disabled" };
  }

  const allAssignments = Object.values(cache);
  if (allAssignments.length === 0) {
    return { ok: true, skipped: "no_assignments" };
  }

  const fingerprint = JSON.stringify(
    allAssignments
      .map((a) => `${a.externalId || ""}|${a.title}|${a.courseName || ""}|${a.dueAt || ""}|${a.dueDate || ""}|${a.status}`)
      .sort()
  );

  // Avoid redundant server calls if nothing changed within the last 10 minutes
  const lastSyncMs = state.lastSyncAt ? Date.parse(state.lastSyncAt) : 0;
  if (!force && fingerprint === state.lastSyncedFingerprint && Date.now() - lastSyncMs < 10 * 60 * 1000) {
    return { ok: true, skipped: "unchanged" };
  }

  try {
    const result = await postTeamsSync(state, allAssignments, todayDate);
    await chrome.storage.local.set({
      lastSyncAt: new Date().toISOString(),
      lastSyncSummary: {
        created: result.created || 0,
        updated: result.updated || 0,
        completed: result.completed || 0,
        unchanged: result.unchanged || 0,
      },
      lastSyncError: null,
      lastSyncedFingerprint: fingerprint,
    });
    return { ok: true, result };
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    await chrome.storage.local.set({ lastSyncError: message });
    return { ok: false, error: message };
  }
}

async function scrapeAllOpenTeamsTabs() {
  const captured = [];
  let scannedTabs = 0;
  let scannedFrames = 0;
  const frameDiagnostics = [];

  try {
    const matchedTabs = await chrome.tabs.query({ url: TEAMS_URL_PATTERNS });
    const activeTabs = await chrome.tabs.query({ active: true, currentWindow: true });
    const tabsById = new Map();
    for (const t of [...matchedTabs, ...activeTabs]) {
      if (!t || !t.id || !t.url) continue;
      if (/microsoft|teams|onenote|office|sharepoint/i.test(t.url)) {
        tabsById.set(t.id, t);
      }
    }

    for (const tab of tabsById.values()) {
      scannedTabs++;
      try {
        await chrome.scripting.executeScript({
          target: { tabId: tab.id, allFrames: true },
          files: ["src/scraper.js"],
        });
      } catch (e) {
        frameDiagnostics.push(`injectErr:${String(e?.message || e).slice(0, 60)}`);
      }

      try {
        const frameResults = await chrome.scripting.executeScript({
          target: { tabId: tab.id, allFrames: true },
          func: () => {
            if (typeof window.__roweScrapeTeamsAssignments === "function") {
              return window.__roweScrapeTeamsAssignments();
            }
            return { frameUrl: window.location.href, noScraper: true };
          },
        });
        for (const frame of frameResults || []) {
          scannedFrames++;
          const res = frame && frame.result;
          if (!res) continue;
          let host = "";
          try {
            host = new URL(res.frameUrl).host;
          } catch {
            host = String(res.frameUrl || "").slice(0, 40);
          }
          frameDiagnostics.push(
            `${host}(view=${res.isAssignmentsView ? res.activeStatus : "no"},ln=${res.lineCount || 0},n=${res.assignments?.length || 0})`
          );
          if (Array.isArray(res.assignments) && res.assignments.length > 0) {
            captured.push(...res.assignments);
          }
        }
      } catch (e) {
        frameDiagnostics.push(`execErr:${String(e?.message || e).slice(0, 60)}`);
      }
    }
  } catch {}

  const diagText = `Tabs:${scannedTabs} Frames:${scannedFrames} · ${frameDiagnostics.slice(0, 5).join(", ")}`;
  await chrome.storage.local.set({ lastScanDiag: diagText });

  return { captured, scannedTabs, scannedFrames, diagText };
}

// Install/startup: register periodic alarm, drop stale cache from pre-1.0.2, & scan open Teams tabs
chrome.runtime.onInstalled.addListener(async () => {
  chrome.alarms.create(ALARM_NAME, { periodInMinutes: 15 });
  await chrome.storage.local.set({ cachedAssignments: {}, lastSyncedFingerprint: "" });
  const { captured } = await scrapeAllOpenTeamsTabs();
  if (captured.length > 0) {
    await handleCapturedAssignments(captured, getLocalTodayKey(), false);
  }
});
chrome.runtime.onStartup.addListener(async () => {
  chrome.alarms.create(ALARM_NAME, { periodInMinutes: 15 });
  const state = await loadState();
  await updateBadge(state.cachedAssignments, state.autoPinWithinDays);
});

chrome.alarms.onAlarm.addListener(async (alarm) => {
  if (alarm.name === ALARM_NAME) {
    const state = await loadState();
    await updateBadge(state.cachedAssignments, state.autoPinWithinDays);
    if (state.autoSyncEnabled && isAuthenticated(state)) {
      const { captured } = await scrapeAllOpenTeamsTabs();
      if (captured.length > 0) {
        await handleCapturedAssignments(captured, getLocalTodayKey(), false);
      }
    }
  }
});

// Message router for content scripts & popup
chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  (async () => {
    try {
      switch (msg?.type) {
        case "ROWE_ASSIGNMENTS_CAPTURED": {
          const res = await handleCapturedAssignments(msg.assignments, msg.todayDate, Boolean(msg.force));
          sendResponse(res);
          return;
        }
        case "ROWE_GET_STATE": {
          const state = await loadState();
          sendResponse({ ok: true, state: { ...state, isAuthenticated: isAuthenticated(state) } });
          return;
        }
        case "ROWE_LOGIN_ACCOUNT": {
          const body = await loginWithAccount(msg.serverUrl, msg.email, msg.password);
          const { captured } = await scrapeAllOpenTeamsTabs();
          const syncRes = await handleCapturedAssignments(captured, getLocalTodayKey(), true);
          sendResponse({ ok: true, user: body.user, syncRes });
          return;
        }
        case "ROWE_SAVE_CONNECTION": {
          const body = await saveConnectionAuth(msg.connectionUrl, msg.connectionToken || "");
          const { captured } = await scrapeAllOpenTeamsTabs();
          const syncRes = await handleCapturedAssignments(captured, getLocalTodayKey(), true);
          sendResponse({ ok: true, manifest: body, syncRes });
          return;
        }
        case "ROWE_SIGN_OUT": {
          await chrome.storage.local.remove([
            "accessToken",
            "refreshToken",
            "user",
            "connectionUrl",
            "connectionToken",
            "lastSyncedFingerprint",
            "lastSyncError",
          ]);
          sendResponse({ ok: true });
          return;
        }
        case "ROWE_UPDATE_SETTINGS": {
          const patch = {};
          if (typeof msg.autoSyncEnabled === "boolean") patch.autoSyncEnabled = msg.autoSyncEnabled;
          if (Number(msg.autoPinWithinDays) > 0) patch.autoPinWithinDays = Number(msg.autoPinWithinDays);
          await chrome.storage.local.set(patch);
          const state = await loadState();
          await updateBadge(state.cachedAssignments, state.autoPinWithinDays);
          sendResponse({ ok: true });
          return;
        }
        case "ROWE_SYNC_NOW": {
          const { captured, scannedTabs, scannedFrames } = await scrapeAllOpenTeamsTabs();
          const res = await handleCapturedAssignments(captured, getLocalTodayKey(), true);
          sendResponse({ ok: res.ok !== false, capturedCount: captured.length, scannedTabs, scannedFrames, ...res });
          return;
        }
        case "ROWE_CLEAR_CACHE": {
          await chrome.storage.local.set({ cachedAssignments: {}, lastSyncedFingerprint: "" });
          await updateBadge({}, 3);
          sendResponse({ ok: true });
          return;
        }
        default:
          sendResponse({ ok: false, error: "unknown message type" });
      }
    } catch (err) {
      sendResponse({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  })();
  return true;
});
