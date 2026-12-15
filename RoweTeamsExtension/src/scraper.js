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
    "all classes", "drafts", "grades",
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

    // Format 1: "5 Jan 2027", "5 Jan 2027 Tuesday", "5 January 2027"
    let m = text.match(/^(\d{1,2})\s+([A-Za-z]{3,9})(?:,?\s+(\d{4}))?(?:\s+[A-Za-z]+)?$/);
    if (m) {
      const day = parseInt(m[1], 10);
      const monthIdx = MONTHS[m[2].toLowerCase()];
      const year = m[3] ? parseInt(m[3], 10) : inferYear(monthIdx, day);
      if (monthIdx !== undefined && day >= 1 && day <= 31) {
        return { year, monthIdx, day };
      }
    }

    // Format 2: "Jan 5, 2027", "Jan 5 2027 Tuesday", "Tuesday, Jan 5, 2027"
    m = text.match(/^(?:[A-Za-z]+,?\s+)?([A-Za-z]{3,9})\s+(\d{1,2})(?:,?\s+(\d{4}))?(?:\s+[A-Za-z]+)?$/);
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
    return /^(\d+(?:\.\d+)?\s*(?:points?|pts?)|no points)$/i.test((line || "").trim());
  }

  function looksLikeDueLine(line) {
    const s = (line || "").trim();
    if (!s || s.length > 100) return false;
    return /^due\b/i.test(s) || /\bdue\s+at\s+\d/i.test(s) || /^turned in\b/i.test(s) || /^submitted\b/i.test(s);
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

  // Collect ordered visible text lines traversing open Shadow DOM as well as normal DOM
  function collectOrderedLines(root) {
    const lines = [];
    const BLOCK_TAGS = new Set([
      "DIV", "P", "LI", "TR", "SECTION", "ARTICLE", "HEADER", "FOOTER", "MAIN",
      "H1", "H2", "H3", "H4", "H5", "H6", "BUTTON", "A", "BR",
    ]);

    let current = "";
    function flush() {
      const cleaned = current.replace(/\s+/g, " ").trim();
      if (cleaned) lines.push(cleaned);
      current = "";
    }

    function walk(node) {
      if (!node) return;
      if (node.nodeType === Node.TEXT_NODE) {
        const val = (node.nodeValue || "").replace(/\s+/g, " ");
        if (val.trim()) {
          current += (current && !current.endsWith(" ") ? " " : "") + val.trim();
        }
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE && node.nodeType !== Node.DOCUMENT_FRAGMENT_NODE) {
        return;
      }
      if (node.nodeType === Node.ELEMENT_NODE) {
        const tag = node.tagName;
        if (tag === "SCRIPT" || tag === "STYLE" || tag === "NOSCRIPT" || tag === "SVG") return;
        const style = window.getComputedStyle(node);
        if (style.display === "none" || style.visibility === "hidden") return;
        if (tag === "BR") {
          flush();
          return;
        }
        const isBlock = BLOCK_TAGS.has(tag) || style.display === "block" || style.display === "flex" || style.display === "grid" || style.display === "list-item";
        if (isBlock) flush();

        if (node.shadowRoot) {
          for (const child of node.shadowRoot.childNodes) walk(child);
        }
        for (const child of node.childNodes) walk(child);

        if (isBlock) flush();
      } else {
        for (const child of node.childNodes) walk(child);
      }
    }

    walk(root);
    flush();
    return lines;
  }

  function detectActiveTabStatus() {
    const tabEls = queryAllDeep(
      document.body,
      (el) =>
        el.getAttribute("role") === "tab" ||
        el.hasAttribute("aria-selected") ||
        el.hasAttribute("aria-pressed")
    );
    for (const el of tabEls) {
      const selected =
        el.getAttribute("aria-selected") === "true" ||
        el.getAttribute("aria-pressed") === "true";
      if (!selected) continue;
      const txt = (el.textContent || "").trim().toLowerCase();
      if (txt.includes("completed") || txt.includes("turned in") || txt.includes("graded")) {
        return "completed";
      }
      if (txt.includes("past due") || txt.includes("overdue") || txt.includes("missing")) {
        return "past_due";
      }
      if (txt.includes("forthcoming") || txt.includes("upcoming") || txt.includes("assigned")) {
        return "forthcoming";
      }
    }
    return "forthcoming";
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

      // Look forward up to 3 lines for course name and points
      let courseName = "";
      let points = "";
      for (let fwd = 1; fwd <= 3 && i + fwd < lines.length; fwd++) {
        const cand = lines[i + fwd];
        if (looksLikeDueLine(cand) || parseDateHeaderText(cand) !== null) break;
        if (looksLikeAvatarInitials(cand)) break; // Start of next card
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

      // Check inline date on due line if present, else use section date header
      let dateObj = currentDate;
      const inlineDateMatch = line.match(
        /\b(\d{1,2}\s+[A-Za-z]{3,9}(?:\s+\d{4})?|[A-Za-z]{3,9}\s+\d{1,2}(?:,?\s+\d{4})?|today|tomorrow|yesterday)\b/i
      );
      if (inlineDateMatch) {
        const parsedInline = parseDateHeaderText(inlineDateMatch[1]);
        if (parsedInline) dateObj = parsedInline;
      }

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
      if (/^turned in\b|^submitted\b/i.test(line)) {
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
      return { assignments: [], frameUrl: window.location.href, lineCount: 0 };
    }

    const lines = collectOrderedLines(document.body);
    const activeStatus = detectActiveTabStatus();
    const domItems = scrapeAssignmentsFromTextLines(lines, activeStatus);

    const merged = new Map();
    const apiByTitleCourse = new Map();

    for (const [k, item] of apiCapturedByKey.entries()) {
      merged.set(k, item);
      const tc = `${(item.courseName || "").trim().toLowerCase()}|${(item.title || "").trim().toLowerCase()}`;
      apiByTitleCourse.set(tc, item);
    }

    for (const domItem of domItems) {
      const tc = `${(domItem.courseName || "").trim().toLowerCase()}|${(domItem.title || "").trim().toLowerCase()}`;
      if (apiByTitleCourse.has(tc)) {
        const existing = apiByTitleCourse.get(tc);
        if (!existing.courseName && domItem.courseName) existing.courseName = domItem.courseName;
        if (!existing.points && domItem.points) existing.points = domItem.points;
        continue;
      }
      const key = assignmentKey(domItem);
      if (!merged.has(key)) {
        merged.set(key, domItem);
      }
    }

    return {
      assignments: Array.from(merged.values()),
      todayDate: toLocalIsoDate(new Date()),
      frameUrl: window.location.href,
      lineCount: lines.length,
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
