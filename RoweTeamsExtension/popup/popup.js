const authSection = document.getElementById("authSection");
const dashboardSection = document.getElementById("dashboardSection");
const signOutBtn = document.getElementById("signOutBtn");

const tabAccount = document.getElementById("tabAccount");
const tabConnection = document.getElementById("tabConnection");
const accountForm = document.getElementById("accountForm");
const connectionForm = document.getElementById("connectionForm");

const serverUrlInput = document.getElementById("serverUrlInput");
const emailInput = document.getElementById("emailInput");
const passwordInput = document.getElementById("passwordInput");
const accountSubmitBtn = document.getElementById("accountSubmitBtn");

const connUrlInput = document.getElementById("connUrlInput");
const connTokenInput = document.getElementById("connTokenInput");
const connSubmitBtn = document.getElementById("connSubmitBtn");
const authError = document.getElementById("authError");

const accountLabel = document.getElementById("accountLabel");
const syncMeta = document.getElementById("syncMeta");
const syncError = document.getElementById("syncError");
const syncNowBtn = document.getElementById("syncNowBtn");
const openTeamsBtn = document.getElementById("openTeamsBtn");
const assignmentsList = document.getElementById("assignmentsList");
const autoSyncToggle = document.getElementById("autoSyncToggle");
const autoPinInput = document.getElementById("autoPinInput");

function send(msg) {
  return new Promise((resolve) => {
    chrome.runtime.sendMessage(msg, (resp) => resolve(resp || { ok: false }));
  });
}

function showAuthError(text) {
  if (!text) {
    authError.classList.add("hidden");
    authError.textContent = "";
    return;
  }
  authError.textContent = text;
  authError.classList.remove("hidden");
}

function setAuthTab(mode) {
  showAuthError("");
  if (mode === "connection") {
    tabConnection.classList.add("active");
    tabAccount.classList.remove("active");
    connectionForm.classList.remove("hidden");
    accountForm.classList.add("hidden");
  } else {
    tabAccount.classList.add("active");
    tabConnection.classList.remove("active");
    accountForm.classList.remove("hidden");
    connectionForm.classList.add("hidden");
  }
}

tabAccount.addEventListener("click", () => setAuthTab("account"));
tabConnection.addEventListener("click", () => setAuthTab("connection"));

function daysUntil(dueDateStr, dueAtStr) {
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

function formatDueBadge(item) {
  if (item.status === "completed") return "Completed";
  const d = daysUntil(item.dueDate, item.dueAt);
  if (d === null) return item.dueDate || "Upcoming";
  if (d < 0) return `Overdue ${Math.abs(d)}d`;
  if (d === 0) return item.dueTime ? `Today ${item.dueTime}` : "Due today";
  if (d === 1) return "Tomorrow";
  if (d < 7) return `${d}d left`;
  const [y, m, day] = (item.dueDate || "").split("-").map(Number);
  if (y && m && day) {
    const dt = new Date(y, m - 1, day);
    return dt.toLocaleDateString(undefined, { day: "numeric", month: "short" });
  }
  return item.dueDate || "Upcoming";
}

function formatRelativeTime(iso) {
  if (!iso) return "Not synced yet";
  const diffSec = Math.max(0, Math.round((Date.now() - Date.parse(iso)) / 1000));
  if (diffSec < 15) return "Synced just now";
  if (diffSec < 60) return `Synced ${diffSec}s ago`;
  const mins = Math.round(diffSec / 60);
  if (mins < 60) return `Synced ${mins}m ago`;
  const hrs = Math.round(mins / 60);
  return `Synced ${hrs}h ago`;
}

function renderAssignments(state) {
  const items = Object.values(state.cachedAssignments || {})
    .filter((a) => a.status !== "completed")
    .sort((a, b) => {
      const da = daysUntil(a.dueDate, a.dueAt) ?? 9999;
      const db = daysUntil(b.dueDate, b.dueAt) ?? 9999;
      return da - db;
    });

  assignmentsList.innerHTML = "";
  if (items.length === 0) {
    const empty = document.createElement("div");
    empty.className = "empty-state";
    const diag = state.lastScanDiag ? `\n\nScan: ${state.lastScanDiag}` : "";
    empty.style.whiteSpace = "pre-line";
    empty.textContent =
      "No assignments captured yet. Open Assignments in teams.cloud.microsoft and click Sync Now." + diag;
    assignmentsList.appendChild(empty);
    return;
  }

  const threshold = state.autoPinWithinDays || 3;
  for (const item of items) {
    const d = daysUntil(item.dueDate, item.dueAt);
    const isPinned = item.status === "past_due" || (d !== null && d < threshold);

    const card = document.createElement("div");
    card.className = `assignment-item${isPinned ? " pinned" : ""}`;

    const top = document.createElement("div");
    top.className = "assignment-row";

    const title = document.createElement("div");
    title.className = "assignment-title";
    title.textContent = item.title;

    const pill = document.createElement("span");
    pill.className = "due-pill";
    pill.textContent = (isPinned ? "📌 " : "") + formatDueBadge(item);

    top.appendChild(title);
    top.appendChild(pill);
    card.appendChild(top);

    const sub = [item.courseName, item.points].filter(Boolean).join(" · ");
    if (sub) {
      const courseEl = document.createElement("div");
      courseEl.className = "assignment-course";
      courseEl.textContent = sub;
      card.appendChild(courseEl);
    }
    assignmentsList.appendChild(card);
  }
}

async function refreshUI() {
  const resp = await send({ type: "ROWE_GET_STATE" });
  if (!resp.ok || !resp.state) return;
  const s = resp.state;

  serverUrlInput.value = s.serverUrl || "https://rowe.traverses.dpdns.org";
  connUrlInput.value = s.connectionUrl || "";
  autoSyncToggle.checked = s.autoSyncEnabled !== false;
  autoPinInput.value = String(s.autoPinWithinDays || 3);

  if (!s.isAuthenticated) {
    authSection.classList.remove("hidden");
    dashboardSection.classList.add("hidden");
    signOutBtn.classList.add("hidden");
    setAuthTab(s.authMode || "account");
    return;
  }

  authSection.classList.add("hidden");
  dashboardSection.classList.remove("hidden");
  signOutBtn.classList.remove("hidden");

  accountLabel.textContent = s.user?.email || s.user?.displayName || "Connected to Rowe";
  const summary = s.lastSyncSummary;
  const summaryText = summary
    ? ` · ${summary.created} new, ${summary.updated} updated`
    : "";
  syncMeta.textContent = `${formatRelativeTime(s.lastSyncAt)}${summaryText}`;

  if (s.lastSyncError) {
    syncError.textContent = s.lastSyncError;
    syncError.classList.remove("hidden");
  } else {
    syncError.classList.add("hidden");
  }

  renderAssignments(s);
}

accountForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  showAuthError("");
  accountSubmitBtn.disabled = true;
  accountSubmitBtn.textContent = "Signing in…";
  const res = await send({
    type: "ROWE_LOGIN_ACCOUNT",
    serverUrl: serverUrlInput.value,
    email: emailInput.value,
    password: passwordInput.value,
  });
  accountSubmitBtn.disabled = false;
  accountSubmitBtn.textContent = "Sign In to Rowe";
  if (!res.ok) {
    showAuthError(res.error || "Could not sign in to Rowe.");
    return;
  }
  passwordInput.value = "";
  await refreshUI();
});

connectionForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  showAuthError("");
  connSubmitBtn.disabled = true;
  connSubmitBtn.textContent = "Connecting…";
  const res = await send({
    type: "ROWE_SAVE_CONNECTION",
    connectionUrl: connUrlInput.value,
    connectionToken: connTokenInput.value,
  });
  connSubmitBtn.disabled = false;
  connSubmitBtn.textContent = "Connect to Rowe";
  if (!res.ok) {
    showAuthError(res.error || "Could not connect using that API Connection.");
    return;
  }
  await refreshUI();
});

signOutBtn.addEventListener("click", async () => {
  await send({ type: "ROWE_SIGN_OUT" });
  await refreshUI();
});

let syncResetTimer;
let syncInFlight = false;

function setSyncLabel(label, busy = false) {
  syncNowBtn.querySelector(".sync-label").textContent = label;
  syncNowBtn.setAttribute("aria-label", label);
  syncNowBtn.setAttribute("aria-busy", String(busy));
  syncNowBtn.disabled = busy;
  document.getElementById("syncAnnouncement").textContent = label;
}

syncNowBtn.addEventListener("click", async () => {
  if (syncInFlight) return;
  syncInFlight = true;
  clearTimeout(syncResetTimer);
  setSyncLabel("Syncing…", true);
  try {
    const res = await send({ type: "ROWE_SYNC_NOW" });
    await refreshUI();
    if (!res.ok) {
      setSyncLabel("Try again");
      syncError.textContent = res.error || (res.reason === "not_signed_in"
        ? "Sign in to sync." : "Sync could not finish. Try again.");
      syncError.classList.remove("hidden");
    } else if (res.skipped) {
      setSyncLabel(res.skipped === "no_assignments" ? "No items" : res.skipped === "unchanged" ? "Up to date" : "Skipped");
    } else {
      setSyncLabel("Synced");
    }
  } catch {
    setSyncLabel("Try again");
    syncError.textContent = "Could not reach the extension. Try again.";
    syncError.classList.remove("hidden");
  } finally {
    syncInFlight = false;
    syncResetTimer = setTimeout(() => setSyncLabel("Sync Now"), 2200);
  }
});

openTeamsBtn.addEventListener("click", () => {
  chrome.tabs.create({ url: "https://teams.cloud.microsoft/" });
});

autoSyncToggle.addEventListener("change", async () => {
  await send({ type: "ROWE_UPDATE_SETTINGS", autoSyncEnabled: autoSyncToggle.checked });
});

autoPinInput.addEventListener("change", async () => {
  const val = Math.max(1, Math.min(14, parseInt(autoPinInput.value, 10) || 3));
  autoPinInput.value = String(val);
  await send({ type: "ROWE_UPDATE_SETTINGS", autoPinWithinDays: val });
  await refreshUI();
});

refreshUI();
