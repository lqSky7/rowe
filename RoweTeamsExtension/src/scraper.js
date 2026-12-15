// Runs in ISOLATED world across all frames on Teams & Assignments origins.
// Combines:
//  1) Passive API captures from MAIN-world interceptor.js
//  2) Shadow-DOM-aware card scraper
//  3) Resilient ordered text-line parser tailored to Teams Assignments UI
//     (Forthcoming / Past due / Completed, "5 Jan 2027" + "Tuesday", "Due at 23:59", course, points).

(() => {
  if (window.__ROWE_TEAMS_SCRAPER_INSTALLED__) return;
  window.__ROWE_TEAMS_SCRAPER_INSTALLED__ = true;

  const MONTHS = {
    jan: 0, january: 0,
    feb: 1, february: 1,
    mar: 2, march: 2,
    apr: 3, april: 3,
    may: 4,
    jun: 5, june: 5,
    jul: 6, july: 6,
    aug: 7, august: 7,
    sep: 8, sept: 8, september: 8,
    oct: 9, october: 9,
    nov: 10, november: 10,
    dec: 11, december: 11,
  };

  const WEEKDAYS = new Set([
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun",
  ]);

  const UI_NOISE_LINES = new Set([
    "forthcoming", "upcoming", "assigned", "past due", "completed", "returned",
    "load previous", "load more", "filter", "search", "assignments", "activity",
    "chat", "teams", "calendar", "calls", "onedrive", "copilot", "apps",
    "all classes", "drafts", "grades", "view assignment",
  ]);

  const apiCapturedByKey = new Map();
  let lastDispatchedHash = "";
  let debounceTimer = null;

  function pad2(n) {
    return String(n).padStart(2, "0");
  }

  function toLocalIsoDate(d) {
    return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`;
  }

  function toLocalIsoDateTime(year, monthIdx, day, hour = 23, minute = 59) {
    const dt = new Date(year, monthIdx, day, hour, minute, 0, 0);
    const tzOffsetMin = -dt.getTimezoneOffset();
    const sign = tzOffsetMin >= 0 ? "+" : "-";
    const absOff = Math.abs(tzOffsetMin);
    const offH = pad2(Math.floor(absOff / 60));
    const offM = pad2(absOff % 60);
    return {
      dueAt: `${dt.getFullYear()}-${pad2(dt.getMonth() + 1)}-${pad2(dt.getDate())}T${pad2(dt.getHours())}:${pad2(dt.getMinutes())}:00${sign}${offH}:${offM}`,
      dueDate: `${dt.getFullYear()}-${pad2(dt.getMonth() + 1)}-${pad2(dt.getDate())}`,
      dueTime: `${pad2(dt.getHours())}:${pad2(dt.getMinutes())}`,
    };
  }

  function inferYear(monthIdx, day) {
    const now = new Date();
    const y = now.getFullYear();
    const candidate = new Date(y, monthIdx, day);
    const diffDays = (candidate - now) / 86400000;
    if (diffDays < -180) return y + 1;
    return y;
  }

  function parseDateHeaderText(raw) {
    const text = (raw || "").replace(/\s+/g, " ").trim();
    if (!text || text.length > 64) return null;
    const lower = text.toLowerCase();

    const now = new Date();
    if (/^today(?:\s+[a-z]+)?$/.test(lower)) {
      return { year: now.getFullYear(), monthIdx: now.getMonth(), day: now.getDate() };
    }
    if (/^tomorrow(?:\s+[a-z]+)?$/.test(lower)) {
      const t = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
      return { year: t.getFullYear(), monthIdx: t.getMonth(), day: t.getDate() };
    }
    if (/^yesterday(?:\s+[a-z]+)?$/.test(lower)) {
      const y = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
      return { year: y.getFullYear(), monthIdx: y.getMonth(), day: y.getDate() };
    }

    // Format 1: "5 Jan 2027", "5 Jan 2027 Tuesday", "5 Jan 2027, Tuesday", "5 January 2027"
    let m = text.match(/^(\d{1,2})\s+([A-Za-z]{3,9})(?:,?\s+(\d{4}))?(?:\s*,?\s*[A-Za-z]+)?$/);
    if (m) {
      const day = parseInt(m[1], 10);
      const monthIdx = MONTHS[m[2].toLowerCase()];
      const year = m[3] ? parseInt(m[3], 10) : inferYear(monthIdx, day);
      if (monthIdx !== undefined && day >= 1 && day <= 31) {
        return { year, monthIdx, day };
      }
    }

    // Format 2: "Jan 5, 2027", "Jan 5 2027 Tuesday", "Tuesday, Jan 5, 2027"
    m = text.match(/^(?:[A-Za-z]+,?\s+)?([A-Za-z]{3,9})\s+(\d{1,2})(?:,?\s+(\d{4}))?(?:\s*,?\s*[A-Za-z]+)?$/);
    if (m) {
      const monthIdx = MONTHS[m[1].toLowerCase()];
      const day = parseInt(m[2], 10);
      const year = m[3] ? parseInt(m[3], 10) : inferYear(monthIdx, day);
      if (monthIdx !== undefined && day >= 1 && day <= 31) {
        return { year, monthIdx, day };
      }
    }

    return null;
  }

  function parseTimeFromLine(line) {
    const text = (line || "").trim();
    let m = text.match(/(\d{1,2}):(\d{2})\s*(am|pm)\b/i);
    if (m) {
      let h = parseInt(m[1], 10);
      const min = parseInt(m[2], 10);
      const ampm = m[3].toLowerCase();
      if (ampm === "pm" && h < 12) h += 12;
      if (ampm === "am" && h === 12) h = 0;
      if (h >= 0 && h <= 23 && min >= 0 && min <= 59) return { hour: h, minute: min };
    }
    m = text.match(/\b(\d{1,2}):(\d{2})\b/);
    if (m) {
      const h = parseInt(m[1], 10);
      const min = parseInt(m[2], 10);
      if (h >= 0 && h <= 23 && min >= 0 && min <= 59) return { hour: h, minute: min };
    }
    return { hour: 23, minute: 59 };
  }

  function looksLikePointsLine(line) {
    return /^(\d+(?:\.\d+)?(?:\s*\/\s*\d+(?:\.\d+)?)?\s*(?:points?|pts?)|no points)$/i.test((line || "").trim());
  }

  function looksLikeCompletedLine(line) {
    const s = (line || "").trim();
    if (!s) return false;
    // Graded score e.g. "10/10 points", "8 / 10", or explicit turned-in/returned markers
    if (/^\d+(?:\.\d+)?\s*\/\s*\d+(?:\.\d+)?(?:\s*(?:points?|pts?))?$/i.test(s)) return true;
    if (/^(turned in|handed in|submitted|returned|graded|completed)\b/i.test(s)) return true;
    if (/\b(turned in|handed in|returned)\b/i.test(s)) return true;
    return false;
  }

  function looksLikeDueLine(line) {
    const s = (line || "").trim();
    if (!s || s.length > 100) return false;
    return /^due\b/i.test(s) || /\bdue\s+at\s+\d/i.test(s) || /^turned in\b/i.test(s) || /^handed in\b/i.test(s) || /^submitted\b/i.test(s);
  }

  function looksLikeAvatarInitials(line) {
    return /^[A-Z0-9]{1,3}$/.test((line || "").trim());
  }

  function isNoiseLine(line) {
    const s = (line || "").trim();
    if (!s) return true;
    const lower = s.toLowerCase();
    if (UI_NOISE_LINES.has(lower)) return true;
    if (WEEKDAYS.has(lower)) return true;
    if (looksLikeAvatarInitials(s)) return true;
    if (looksLikePointsLine(s)) return true;
    if (parseDateHeaderText(s) !== null) return true;
    return false;
  }

  // Deep-query elements including inside open Shadow DOM trees
  function queryAllDeep(root, predicate, out = []) {
    if (!root) return out;
    const stack = [root];
    while (stack.length > 0) {
      const node = stack.pop();
      if (!node) continue;
      if (node.nodeType === Node.ELEMENT_NODE) {
        if (predicate(node)) out.push(node);
        if (node.shadowRoot) {
          stack.push(node.shadowRoot);
        }
      }
      const children = node.children;
      if (children && children.length > 0) {
        for (let i = children.length - 1; i >= 0; i--) {
          stack.push(children[i]);
        }
      }
    }
    return out;
  }

  // Collect visually laid-out lines using native innerText (which respects flex/grid/inline-flex
  // stacking) PLUS any open Shadow DOM subtrees.
  function collectOrderedLines(root) {
    const lines = [];
    const seenShadow = new Set();

    function pushText(raw) {
      if (!raw || typeof raw !== "string") return;
      for (const part of raw.split(/\r?\n/)) {
        const cleaned = part.replace(/\s+/g, " ").trim();
        if (cleaned) lines.push(cleaned);
      }
    }

    if (root && typeof root.innerText === "string" && root.innerText.trim().length > 0) {
      pushText(root.innerText);
    }

    // Also inspect open Shadow DOM trees (not included in host.innerText in Chromium)
    const shadowHosts = queryAllDeep(root, (el) => Boolean(el.shadowRoot));
    for (const host of shadowHosts) {
      const sr = host.shadowRoot;
      if (!sr || seenShadow.has(sr)) continue;
      seenShadow.add(sr);
      for (const child of sr.children || []) {
        if (typeof child.innerText === "string") {
          pushText(child.innerText);
        } else if (typeof child.textContent === "string") {
          pushText(child.textContent);
        }
      }
    }

    // Fallback for test environments without innerText
    if (lines.length === 0 && root) {
      const stack = [root];
      while (stack.length > 0) {
        const node = stack.pop();
        if (!node) continue;
        if (node.nodeType === Node.TEXT_NODE) {
          pushText(node.nodeValue || "");
        } else if (node.childNodes && node.childNodes.length > 0) {
          for (let i = node.childNodes.length - 1; i >= 0; i--) {
            stack.push(node.childNodes[i]);
          }
        }
      }
    }

    return lines;
  }

  function tabStatusFromText(raw) {
    const txt = (raw || "").trim().toLowerCase();
    if (!txt || txt.length > 36) return "";
    if (txt === "completed" || txt.startsWith("completed ") || txt.includes("turned in") || txt.includes("handed in")) {
      return "completed";
    }
    if (txt === "past due" || txt.startsWith("past due ") || txt === "overdue" || txt === "missing") {
      return "past_due";
    }
    if (txt === "forthcoming" || txt.startsWith("forthcoming ") || txt === "upcoming" || txt.startsWith("upcoming ") || txt === "assigned") {
      return "forthcoming";
    }
    return "";
  }

  // Returns { isAssignmentsView, activeStatus } so we NEVER scrape Teams Channel Chat
  // or Activity feed "View assignment" Adaptive Cards (which never reflect completion state).
  function detectAssignmentsViewAndTab(lines) {
    const hrefLower = (window.location.href || "").toLowerCase();
    const isDedicatedAssignmentsHost =
      hrefLower.includes("assignments.onenote.com") ||
      hrefLower.includes("assignments.teams.microsoft.com") ||
      hrefLower.includes("assignments.office.com") ||
      hrefLower.includes("edu.microsoft.com");

    // Check standalone lines first (works regardless of whether tabs are <button>, <div>, <span>, or custom web components!)
    const lineStatuses = new Set();
    for (const ln of lines || []) {
      const s = tabStatusFromText(ln);
      if (s) lineStatuses.add(s);
    }

    // Find all candidate tab elements (Forthcoming / Past due / Completed) across DOM & Shadow DOM
    const candidates = queryAllDeep(document.body, (el) => {
      if (el.children && el.children.length > 4) return false;
      const txt = (el.textContent || "").trim();
      return tabStatusFromText(txt) !== "";
    });

    const foundStatuses = new Set([
      ...lineStatuses,
      ...candidates.map((el) => tabStatusFromText(el.textContent)).filter(Boolean),
    ]);

    // Require at least 2 of the Assignments tab bar tabs (e.g. Forthcoming + Past due / Completed) OR dedicated assignments host
    const isAssignmentsView = foundStatuses.size >= 2 || isDedicatedAssignmentsHost;
    if (!isAssignmentsView) {
      return { isAssignmentsView: false, activeStatus: "forthcoming" };
    }

    if (hrefLower.includes("tab=completed") || hrefLower.includes("/completed")) {
      return { isAssignmentsView: true, activeStatus: "completed" };
    }
    if (hrefLower.includes("tab=pastdue") || hrefLower.includes("past_due") || hrefLower.includes("/pastdue")) {
      return { isAssignmentsView: true, activeStatus: "past_due" };
    }

    // Explicit ARIA / data selection attributes
    for (const el of candidates) {
      const status = tabStatusFromText(el.textContent);
      if (!status) continue;
      if (
        el.getAttribute("aria-selected") === "true" ||
        el.getAttribute("aria-pressed") === "true" ||
        el.getAttribute("aria-current") === "page" ||
        el.getAttribute("aria-current") === "true" ||
        el.getAttribute("data-selected") === "true" ||
        el.getAttribute("data-active") === "true"
      ) {
        return { isAssignmentsView: true, activeStatus: status };
      }
    }

    // Fluent UI roving tabindex (only active tab has tabindex="0" while sibling tabs have tabindex="-1")
    const hasNegativeSibling = candidates.some((el) => el.getAttribute("tabindex") === "-1");
    if (hasNegativeSibling) {
      for (const el of candidates) {
        if (el.getAttribute("tabindex") === "0") {
          const status = tabStatusFromText(el.textContent);
          if (status) return { isAssignmentsView: true, activeStatus: status };
        }
      }
    }

    // Class name or visual active underline / fontWeight comparison among the 3 tabs
    let bestStatus = "";
    let bestScore = 0;
    for (const el of candidates) {
      const status = tabStatusFromText(el.textContent);
      if (!status) continue;
      let score = 0;
      const cls = String(el.className || "").toLowerCase();
      if (cls.includes("selected") || cls.includes("active") || cls.includes("current")) score += 5;
      try {
        const st = window.getComputedStyle(el);
        const bw = parseFloat(st.borderBottomWidth || "0");
        if (bw >= 1.5 && st.borderBottomStyle !== "none") score += 4;
        const fw = parseInt(st.fontWeight || "400", 10);
        if (fw >= 600) score += 2;
      } catch {}
      if (score > bestScore) {
        bestScore = score;
        bestStatus = status;
      }
    }
    if (bestStatus) return { isAssignmentsView: true, activeStatus: bestStatus };

    const completedCheckmarks = queryAllDeep(document.body, (el) => {
      const label = (el.getAttribute("aria-label") || el.getAttribute("title") || "").toLowerCase();
      return label.includes("turned in") || label.includes("handed in") || label.includes("completed assignment");
    });
    if (completedCheckmarks.length > 0) return { isAssignmentsView: true, activeStatus: "completed" };

    return { isAssignmentsView: true, activeStatus: "forthcoming" };
  }

  // Primary universal DOM parser: walks ordered visible text lines (including Shadow DOM).
  // Handles exact Teams layout:
  //   5 Jan 2027 [Tuesday]
  //   [WP]
  //   Lab -2 HTML Functions updation
  //   Due at 23:59
  //   Web Programming Lab L29+L30+L39+L40
  //   10 points
  function scrapeAssignmentsFromTextLines(lines, activeStatus) {
    const results = [];
    let currentDate = null;

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];

      // Update current date header when encountering "5 Jan 2027" or "5 Jan 2027 Tuesday"
      const parsedDate = parseDateHeaderText(line);
      if (parsedDate) {
        currentDate = parsedDate;
        continue;
      }

      if (!looksLikeDueLine(line)) continue;

      // Look backward up to 3 lines for the assignment title (skipping 2-letter course badge like "WP" or weekday)
      let title = "";
      for (let back = 1; back <= 3 && i - back >= 0; back++) {
        const cand = lines[i - back];
        if (looksLikeDueLine(cand)) break;
        if (isNoiseLine(cand)) continue;
        title = cand;
        break;
      }
      if (!title || title.length < 2 || title.length > 260) continue;

      // Look forward up to 3 lines for course name, points, and completed/graded markers
      let courseName = "";
      let points = "";
      let isChannelChatCard = false;
      let cardLooksCompleted = looksLikeCompletedLine(line);
      for (let fwd = 1; fwd <= 3 && i + fwd < lines.length; fwd++) {
        const cand = lines[i + fwd];
        if (cand.trim().toLowerCase() === "view assignment") {
          isChannelChatCard = true;
          break;
        }
        if (looksLikeDueLine(cand) || parseDateHeaderText(cand) !== null) break;
        if (looksLikeAvatarInitials(cand)) break; // Start of next card
        if (looksLikeCompletedLine(cand)) {
          cardLooksCompleted = true;
          if (looksLikePointsLine(cand)) points = cand;
          continue;
        }
        if (looksLikePointsLine(cand)) {
          points = cand;
          continue;
        }
        if (WEEKDAYS.has(cand.toLowerCase()) || UI_NOISE_LINES.has(cand.toLowerCase())) {
          continue;
        }
        if (!courseName) {
          // Verify this isn't the title of the NEXT card (if the line right after it is another "Due ...")
          if (i + fwd + 1 < lines.length && looksLikeDueLine(lines[i + fwd + 1])) {
            break;
          }
          courseName = cand;
        }
      }

      // Never scrape Teams Channel Post Adaptive Cards ("View assignment") which never update on submission
      if (isChannelChatCard) continue;

      // Check inline date on due line if present, else use section date header
      let dateObj = currentDate;
      const inlineDateMatch = line.match(
        /\b(\d{1,2}\s+[A-Za-z]{3,9}(?:\s+\d{4})?|[A-Za-z]{3,9}\s+\d{1,2}(?:,?\s+\d{4})?|today|tomorrow|yesterday)\b/i
      );
      if (inlineDateMatch) {
        const parsedInline = parseDateHeaderText(inlineDateMatch[1]);
        if (parsedInline) dateObj = parsedInline;
      }

      // Real Assignments tab cards ALWAYS have a due date (either from section header or inline)
      if (!dateObj) continue;

      const { hour, minute } = parseTimeFromLine(line);
      let dueAt = "";
      let dueDate = "";
      let dueTime = `${pad2(hour)}:${pad2(minute)}`;
      if (dateObj) {
        const dt = toLocalIsoDateTime(dateObj.year, dateObj.monthIdx, dateObj.day, hour, minute);
        dueAt = dt.dueAt;
        dueDate = dt.dueDate;
        dueTime = dt.dueTime;
      }

      let status = activeStatus;
      if (cardLooksCompleted) {
        status = "completed";
      }

      results.push({
        externalId: "",
        title,
        courseName,
        dueAt,
        dueDate,
        dueTime,
        points,
        status,
        url: "https://teams.cloud.microsoft/",
      });
    }

    return results;
  }

  function scrapeCurrentFrame() {
    if (!document.body) {
      return { assignments: [], frameUrl: window.location.href, lineCount: 0, isAssignmentsView: false, activeStatus: "" };
    }

    const lines = collectOrderedLines(document.body);
    const { isAssignmentsView, activeStatus } = detectAssignmentsViewAndTab(lines);
    const domItems = isAssignmentsView ? scrapeAssignmentsFromTextLines(lines, activeStatus) : [];

    const merged = new Map();
    const apiByTitleCourse = new Map();
    const apiByTitleOnly = new Map();

    // Index API-captured items; only proactively include API items that are
    // explicitly completed OR explicitly confirmedActive (never unverified mixed-list items!)
    for (const [k, item] of apiCapturedByKey.entries()) {
      const tc = `${(item.courseName || "").trim().toLowerCase()}|${(item.title || "").trim().toLowerCase()}`;
      const tOnly = (item.title || "").trim().toLowerCase();
      apiByTitleCourse.set(tc, item);
      if (tOnly && !apiByTitleOnly.has(tOnly)) apiByTitleOnly.set(tOnly, item);
      if (item.status === "completed" || item.confirmedActive === true) {
        merged.set(k, { ...item });
      }
    }

    // Merge DOM-visible assignments (authoritative for whichever tab the user is viewing!)
    for (const domItem of domItems) {
      const tc = `${(domItem.courseName || "").trim().toLowerCase()}|${(domItem.title || "").trim().toLowerCase()}`;
      const tOnly = (domItem.title || "").trim().toLowerCase();
      const apiMatch = apiByTitleCourse.get(tc) || apiByTitleOnly.get(tOnly);

      if (apiMatch) {
        const key = assignmentKey(apiMatch);
        const existing = merged.get(key) || { ...apiMatch };
        if (!existing.courseName && domItem.courseName) existing.courseName = domItem.courseName;
        if (!existing.points && domItem.points) existing.points = domItem.points;
        if (!existing.dueAt && domItem.dueAt) {
          existing.dueAt = domItem.dueAt;
          existing.dueDate = domItem.dueDate;
          existing.dueTime = domItem.dueTime;
        }
        // Completed ALWAYS wins over forthcoming/past_due
        if (domItem.status === "completed" || existing.status === "completed") {
          existing.status = "completed";
        } else {
          existing.status = domItem.status;
        }
        merged.set(key, existing);
      } else {
        const key = assignmentKey(domItem);
        const prev = merged.get(key);
        if (prev && (prev.status === "completed" || domItem.status === "completed")) {
          merged.set(key, { ...prev, ...domItem, status: "completed" });
        } else {
          merged.set(key, domItem);
        }
      }
    }

    return {
      assignments: Array.from(merged.values()),
      todayDate: toLocalIsoDate(new Date()),
      frameUrl: window.location.href,
      lineCount: lines.length,
      isAssignmentsView,
      activeStatus,
    };
  }

  function assignmentKey(a) {
    if (a.externalId) return a.externalId.toLowerCase();
    return `${(a.courseName || "").trim().toLowerCase()}|${(a.title || "").trim().toLowerCase()}`;
  }

  function dispatchScraped(force = false) {
    const snap = scrapeCurrentFrame();
    const list = snap.assignments;
    if (list.length === 0 && !force) return snap;

    const fingerprint = JSON.stringify(
      list
        .map((a) => `${a.externalId}|${a.title}|${a.courseName}|${a.dueAt}|${a.dueDate}|${a.status}`)
        .sort()
    );
    if (!force && fingerprint === lastDispatchedHash) return snap;
    lastDispatchedHash = fingerprint;

    if (list.length > 0) {
      try {
        chrome.runtime.sendMessage(
          {
            type: "ROWE_ASSIGNMENTS_CAPTURED",
            assignments: list,
            todayDate: snap.todayDate,
            frameUrl: snap.frameUrl,
            force,
          },
          () => {
            void chrome.runtime.lastError;
          }
        );
      } catch {}
    }
    return snap;
  }

  function scheduleScrape(delayMs = 800) {
    if (debounceTimer) clearTimeout(debounceTimer);
    debounceTimer = setTimeout(() => {
      debounceTimer = null;
      dispatchScraped(false);
    }, delayMs);
  }

  // Expose synchronous entry point for chrome.scripting.executeScript from background.js
  window.__roweScrapeTeamsAssignments = () => scrapeCurrentFrame();

  // Receive intercepted API payloads from MAIN-world interceptor.js
  window.addEventListener("message", (event) => {
    if (event.source !== window || !event.data || event.data.__roweTeamsEvent !== "api_assignments") {
      return;
    }
    const items = Array.isArray(event.data.assignments) ? event.data.assignments : [];
    for (const item of items) {
      apiCapturedByKey.set(assignmentKey(item), item);
    }
    scheduleScrape(350);
  });

  // Listen for manual or alarm-triggered scrape commands
  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg && msg.type === "ROWE_TRIGGER_SCRAPE") {
      const snap = dispatchScraped(true);
      sendResponse({ ok: true, count: snap.assignments.length, assignments: snap.assignments, todayDate: snap.todayDate });
      return true;
    }
    return false;
  });

  // Silent MutationObserver for Teams SPA navigation & lazy-loaded assignment cards
  const observer = new MutationObserver(() => {
    scheduleScrape(900);
  });

  if (document.body) {
    observer.observe(document.body, { childList: true, subtree: true });
  }

  // Initial passive scans
  setTimeout(() => dispatchScraped(false), 1200);
  setTimeout(() => dispatchScraped(false), 3500);
  setInterval(() => dispatchScraped(false), 120000);
})();
