// Runs in ISOLATED world across all frames on teams.cloud.microsoft & assignments.onenote.com.
// Combines passive API captures from interceptor.js with a resilient DOM scraper
// tailored to Microsoft Teams Assignments (Forthcoming / Past due / Completed).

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

  const apiCapturedByKey = new Map(); // normalized key -> assignment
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

  function parseDateHeaderText(raw) {
    const text = (raw || "").replace(/\s+/g, " ").trim();
    if (!text || text.length > 64) return null;
    const lower = text.toLowerCase();

    const now = new Date();
    if (/^today\b/.test(lower)) {
      return { year: now.getFullYear(), monthIdx: now.getMonth(), day: now.getDate() };
    }
    if (/^tomorrow\b/.test(lower)) {
      const t = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
      return { year: t.getFullYear(), monthIdx: t.getMonth(), day: t.getDate() };
    }
    if (/^yesterday\b/.test(lower)) {
      const y = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
      return { year: y.getFullYear(), monthIdx: y.getMonth(), day: y.getDate() };
    }

    // Format 1 (Teams UK/India/Intl, e.g. "5 Jan 2027 Tuesday" or "5 January 2027")
    let m = text.match(/^(\d{1,2})\s+([A-Za-z]{3,9})(?:\s+(\d{4}))?(?:\s+[A-Za-z]+)?$/);
    if (m) {
      const day = parseInt(m[1], 10);
      const monthIdx = MONTHS[m[2].toLowerCase()];
      const year = m[3] ? parseInt(m[3], 10) : inferYear(monthIdx, day);
      if (monthIdx !== undefined && day >= 1 && day <= 31) {
        return { year, monthIdx, day };
      }
    }

    // Format 2 (US, e.g. "Jan 5, 2027 Tuesday" or "January 5 2027" or "Tuesday, Jan 5, 2027")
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

  function inferYear(monthIdx, day) {
    const now = new Date();
    const y = now.getFullYear();
    const candidate = new Date(y, monthIdx, day);
    // If date is more than 6 months in the past, assume next year
    const diffDays = (candidate - now) / 86400000;
    if (diffDays < -180) return y + 1;
    return y;
  }

  function parseTimeFromLine(line) {
    const text = (line || "").trim();
    // 12-hour e.g. "Due at 11:59 PM" or "Due 11:59 pm"
    let m = text.match(/(\d{1,2}):(\d{2})\s*(am|pm)\b/i);
    if (m) {
      let h = parseInt(m[1], 10);
      const min = parseInt(m[2], 10);
      const ampm = m[3].toLowerCase();
      if (ampm === "pm" && h < 12) h += 12;
      if (ampm === "am" && h === 12) h = 0;
      if (h >= 0 && h <= 23 && min >= 0 && min <= 59) return { hour: h, minute: min };
    }
    // 24-hour e.g. "Due at 23:59"
    m = text.match(/\b(\d{1,2}):(\d{2})\b/);
    if (m) {
      const h = parseInt(m[1], 10);
      const min = parseInt(m[2], 10);
      if (h >= 0 && h <= 23 && min >= 0 && min <= 59) return { hour: h, minute: min };
    }
    return { hour: 23, minute: 59 };
  }

  function detectActiveTabStatus() {
    const tabs = document.querySelectorAll('[role="tab"], button[aria-selected], button[aria-pressed]');
    for (const el of tabs) {
      const selected =
        el.getAttribute("aria-selected") === "true" ||
        el.getAttribute("aria-pressed") === "true" ||
        el.className?.toString().toLowerCase().includes("selected") ||
        el.className?.toString().toLowerCase().includes("active");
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

  function isElementVisible(el) {
    if (!el || !el.isConnected) return false;
    const style = window.getComputedStyle(el);
    if (style.display === "none" || style.visibility === "hidden" || style.opacity === "0") {
      return false;
    }
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  }

  function looksLikePointsLine(line) {
    return /^(\d+(?:\.\d+)?\s*(?:points?|pts?)|no points)$/i.test(line.trim());
  }

  function looksLikeDueLine(line) {
    return /\bdue\b/i.test(line) || /\bturned in\b/i.test(line) || /\bsubmitted\b/i.test(line);
  }

  function looksLikeAvatarInitials(line) {
    // e.g. "WP", "CS", "ML" 1-3 uppercase letters/digits
    return /^[A-Z0-9]{1,3}$/.test(line.trim());
  }

  function extractCardData(cardEl, fallbackDateObj, activeStatus) {
    const rawLines = (cardEl.innerText || "")
      .split(/\r?\n/)
      .map((s) => s.trim())
      .filter(Boolean);

    if (rawLines.length < 2) return null;

    let dueLineIdx = rawLines.findIndex((l) => looksLikeDueLine(l));
    if (dueLineIdx === -1) return null;

    const dueLine = rawLines[dueLineIdx];
    let points = "";
    const filteredLines = [];

    for (let i = 0; i < rawLines.length; i++) {
      const line = rawLines[i];
      if (i === dueLineIdx) continue;
      if (looksLikePointsLine(line)) {
        points = line;
        continue;
      }
      if (looksLikeAvatarInitials(line) && i < dueLineIdx) {
        continue;
      }
      filteredLines.push({ idx: i, text: line });
    }

    // Title is typically the line right before the "Due at ..." line (excluding 2-letter course initials badge)
    const beforeDue = filteredLines.filter((x) => x.idx < dueLineIdx);
    const afterDue = filteredLines.filter((x) => x.idx > dueLineIdx);

    const title = beforeDue.length > 0 ? beforeDue[beforeDue.length - 1].text : (afterDue[0]?.text || "");
    if (!title || title.length < 2 || title.length > 260) return null;

    // Course name is typically immediately after the "Due at ..." line
    let courseName = "";
    if (afterDue.length > 0) {
      courseName = afterDue[0].text;
    } else if (beforeDue.length > 1) {
      courseName = beforeDue[0].text;
    }

    // Parse date from dueLine itself if present, else fallback to date section header above the card
    let dateObj = fallbackDateObj;
    const inlineDateMatch = dueLine.match(
      /\b(\d{1,2}\s+[A-Za-z]{3,9}(?:\s+\d{4})?|[A-Za-z]{3,9}\s+\d{1,2}(?:,?\s+\d{4})?|today|tomorrow|yesterday)\b/i
    );
    if (inlineDateMatch) {
      const parsedInline = parseDateHeaderText(inlineDateMatch[1]);
      if (parsedInline) dateObj = parsedInline;
    }

    const { hour, minute } = parseTimeFromLine(dueLine);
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
    if (/\bturned in\b|\bsubmitted\b/i.test(dueLine)) {
      status = "completed";
    } else if (dueAt && status === "forthcoming") {
      const dueMs = Date.parse(dueAt);
      if (!Number.isNaN(dueMs) && dueMs < Date.now() && activeStatus === "past_due") {
        status = "past_due";
      }
    }

    // Try to locate a native assignment ID on data-* attributes if present
    const nativeId =
      cardEl.getAttribute("data-assignment-id") ||
      cardEl.getAttribute("data-tid-assignment-id") ||
      cardEl.dataset?.assignmentId ||
      "";

    const linkEl = cardEl.tagName === "A" ? cardEl : cardEl.querySelector("a[href]");
    const url = (linkEl && linkEl.href) || "https://teams.cloud.microsoft/";

    return {
      externalId: nativeId ? `teams:${nativeId}` : "",
      title,
      courseName,
      dueAt,
      dueDate,
      dueTime,
      points,
      status,
      url,
    };
  }

  function scrapeAssignmentsFromDOM() {
    if (!document.body) return [];

    // Fast sanity check: does this frame contain assignment-like text?
    const bodyText = document.body.innerText || "";
    if (!/\bdue\b/i.test(bodyText) && !/\bforthcoming\b/i.test(bodyText) && !/\bpast due\b/i.test(bodyText)) {
      return [];
    }

    const activeStatus = detectActiveTabStatus();

    // Collect date headers and assignment cards in document order using TreeWalker
    const dateHeaders = [];
    const dueNodes = [];

    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT);
    let el;
    while ((el = walker.nextNode())) {
      if (!isElementVisible(el)) continue;

      // Avoid huge wrapper containers
      const childCount = el.children.length;
      const text = (el.innerText || "").trim();
      if (!text) continue;

      // Date header detection (compact leaf or heading-like container)
      if (text.length <= 48 && childCount <= 3 && !text.includes("\n")) {
        const parsedDate = parseDateHeaderText(text);
        if (parsedDate) {
          const rect = el.getBoundingClientRect();
          // Ignore calendar mini-cells; section headers sit on the left side of the list
          if (rect.height >= 14 && rect.height <= 64) {
            dateHeaders.push({ el, dateObj: parsedDate, top: rect.top });
          }
          continue;
        }
      }

      // Leaf text node containing "Due at 23:59" / "Due ..."
      if (childCount === 0 && text.length <= 96 && looksLikeDueLine(text)) {
        dueNodes.push(el);
      }
    }

    if (dueNodes.length === 0) return [];

    // For each "Due ..." leaf, walk up to its containing assignment card element
    const cardSet = new Set();
    const cards = [];
    for (const dueEl of dueNodes) {
      let cur = dueEl.parentElement;
      let chosenCard = null;
      for (let hops = 0; hops < 7 && cur && cur !== document.body; hops++) {
        const rect = cur.getBoundingClientRect();
        const txt = (cur.innerText || "").trim();
        const lines = txt.split(/\r?\n/).filter((l) => l.trim().length > 0);
        // An assignment card is typically 48–220px tall, wide, and has 2–8 lines
        if (rect.height >= 44 && rect.height <= 240 && rect.width >= 200 && lines.length >= 2 && lines.length <= 10) {
          // Make sure we don't climb into a container holding multiple cards
          const dueCount = (txt.match(/\bdue\b/gi) || []).length;
          if (dueCount <= 2) {
            chosenCard = cur;
            const role = cur.getAttribute("role");
            if (role === "listitem" || role === "button" || cur.tagName === "BUTTON" || cur.tagName === "LI") {
              break;
            }
          } else {
            break;
          }
        }
        cur = cur.parentElement;
      }
      if (chosenCard && !cardSet.has(chosenCard)) {
        cardSet.add(chosenCard);
        cards.push(chosenCard);
      }
    }

    const results = [];
    for (const card of cards) {
      const cardRect = card.getBoundingClientRect();
      // Find the nearest date header positioned visually above this card
      let nearestDate = null;
      let bestTop = -Infinity;
      for (const hdr of dateHeaders) {
        if (hdr.top <= cardRect.top + 6 && hdr.top > bestTop) {
          bestTop = hdr.top;
          nearestDate = hdr.dateObj;
        }
      }
      const extracted = extractCardData(card, nearestDate, activeStatus);
      if (extracted) {
        results.push(extracted);
      }
    }

    return results;
  }

  function assignmentKey(a) {
    if (a.externalId) return a.externalId.toLowerCase();
    return `${(a.courseName || "").trim().toLowerCase()}|${(a.title || "").trim().toLowerCase()}`;
  }

  function mergeAndDispatch(force = false) {
    const domItems = scrapeAssignmentsFromDOM();
    const merged = new Map();

    // Start with API-captured assignments (richer native IDs & exact ISO timestamps)
    for (const [k, item] of apiCapturedByKey.entries()) {
      merged.set(k, item);
    }

    // Merge DOM-scraped items (don't overwrite richer API record for same title+course)
    const apiByTitleCourse = new Map();
    for (const item of apiCapturedByKey.values()) {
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

    const list = Array.from(merged.values());
    if (list.length === 0 && !force) return;

    const fingerprint = JSON.stringify(
      list
        .map((a) => `${a.externalId}|${a.title}|${a.courseName}|${a.dueAt}|${a.dueDate}|${a.status}`)
        .sort()
    );
    if (!force && fingerprint === lastDispatchedHash) return;
    lastDispatchedHash = fingerprint;

    try {
      chrome.runtime.sendMessage(
        {
          type: "ROWE_ASSIGNMENTS_CAPTURED",
          assignments: list,
          todayDate: toLocalIsoDate(new Date()),
          frameUrl: window.location.href,
          force,
        },
        () => {
          void chrome.runtime.lastError;
        }
      );
    } catch {
      // Extension context may be invalidated after reload
    }
  }

  function scheduleScrape(delayMs = 900) {
    if (debounceTimer) clearTimeout(debounceTimer);
    debounceTimer = setTimeout(() => {
      debounceTimer = null;
      mergeAndDispatch(false);
    }, delayMs);
  }

  // Receive intercepted API payloads from MAIN-world interceptor.js
  window.addEventListener("message", (event) => {
    if (event.source !== window || !event.data || event.data.__roweTeamsEvent !== "api_assignments") {
      return;
    }
    const items = Array.isArray(event.data.assignments) ? event.data.assignments : [];
    for (const item of items) {
      const key = assignmentKey(item);
      apiCapturedByKey.set(key, item);
    }
    scheduleScrape(400);
  });

  // Listen for manual or alarm-triggered scrape commands from background/popup
  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg && msg.type === "ROWE_TRIGGER_SCRAPE") {
      mergeAndDispatch(true);
      sendResponse({ ok: true });
      return true;
    }
    return false;
  });

  // Silent MutationObserver for Teams SPA navigation & lazy-loaded assignment cards
  const observer = new MutationObserver(() => {
    scheduleScrape(1100);
  });

  if (document.body) {
    observer.observe(document.body, { childList: true, subtree: true });
  }

  // Initial passive scan after Teams finishes rendering
  setTimeout(() => mergeAndDispatch(false), 1800);
  setTimeout(() => mergeAndDispatch(false), 4500);

  // Periodic gentle re-scan while frame stays open (every 3 min)
  setInterval(() => mergeAndDispatch(false), 180000);
})();
