// Runs in the page's MAIN world at document_start.
// Passively observes Microsoft Teams / Assignments JSON responses (fetch & XHR)
// without modifying requests or responses, forwarding extracted assignment data
// to the isolated Rowe scraper via window.postMessage.

(() => {
  if (window.__ROWE_TEAMS_INTERCEPTOR_INSTALLED__) return;
  window.__ROWE_TEAMS_INTERCEPTOR_INSTALLED__ = true;

  const classMap = new Map(); // classId -> displayName

  function looksRelevantUrl(url) {
    if (!url || typeof url !== "string") return false;
    const lower = url.toLowerCase();
    return (
      lower.includes("assignments.onenote.com") ||
      lower.includes("/education/") ||
      lower.includes("/assignments") ||
      lower.includes("/submissions") ||
      lower.includes("/edu/classes") ||
      lower.includes("getassignments") ||
      lower.includes("studentassignments")
    );
  }

  function recordClassesFromPayload(data) {
    if (!data || typeof data !== "object") return;
    const candidates = Array.isArray(data)
      ? data
      : Array.isArray(data.value)
        ? data.value
        : Array.isArray(data.classes)
          ? data.classes
          : [];

    for (const item of candidates) {
      if (!item || typeof item !== "object") continue;
      const id = item.id || item.classId || item.groupId;
      const name = item.displayName || item.name || item.className;
      // Classes usually don't have dueDateTime, or have classCode / externalName
      if (id && name && !item.dueDateTime && !item.dueDate) {
        classMap.set(String(id), String(name).trim());
      }
      if (item.classId && item.className) {
        classMap.set(String(item.classId), String(item.className).trim());
      }
      if (item.class && item.class.id && item.class.displayName) {
        classMap.set(String(item.class.id), String(item.class.displayName).trim());
      }
    }
  }

  function normalizeApiStatus(item) {
    const rawStatus = String(
      item.submissionStatus ||
        item.userSubmissionStatus ||
        (item.submission && item.submission.status) ||
        item.status ||
        ""
    ).toLowerCase();

    if (
      item.isCompleted === true ||
      item.submittedDateTime ||
      (item.submission && (item.submission.submittedDateTime || item.submission.returnedDateTime)) ||
      rawStatus.includes("submitted") ||
      rawStatus.includes("turnedin") ||
      rawStatus.includes("turned_in") ||
      rawStatus.includes("returned") ||
      rawStatus.includes("completed") ||
      rawStatus.includes("graded")
    ) {
      return "completed";
    }

    const dueRaw = item.dueDateTime || item.dueDate;
    if (dueRaw) {
      const dueMs = Date.parse(dueRaw);
      if (!Number.isNaN(dueMs) && dueMs < Date.now()) {
        return "past_due";
      }
    }

    if (rawStatus.includes("past") || rawStatus.includes("overdue") || rawStatus.includes("missing")) {
      return "past_due";
    }
    return "forthcoming";
  }

  function extractAssignmentsFromObject(node, out, seen, depth = 0) {
    if (!node || typeof node !== "object" || depth > 5) return;

    if (Array.isArray(node)) {
      for (const el of node) {
        extractAssignmentsFromObject(el, out, seen, depth + 1);
      }
      return;
    }

    // Check if this node itself is an Assignment object
    const title = node.displayName || node.title || node.assignmentName;
    const dueRaw = node.dueDateTime || node.dueDate;
    const id = node.id || node.assignmentId;

    if (title && typeof title === "string" && (dueRaw || node.assignDateTime || node.grading)) {
      const cleanTitle = title.trim();
      const dedupKey = id ? String(id) : `${cleanTitle}|${dueRaw || ""}`;
      if (cleanTitle && !seen.has(dedupKey)) {
        seen.add(dedupKey);
        const classId = node.classId || (node.class && node.class.id) || "";
        const courseName =
          node.className ||
          node.courseName ||
          (node.class && (node.class.displayName || node.class.name)) ||
          (classId ? classMap.get(String(classId)) || "" : "");

        let points = "";
        const maxPts =
          (node.grading && (node.grading.maxPoints ?? node.grading.points)) ??
          node.maxPoints ??
          node.points;
        if (typeof maxPts === "number" && maxPts > 0) {
          points = `${maxPts} points`;
        } else if (typeof maxPts === "string" && maxPts.trim()) {
          points = maxPts.trim();
        }

        let dueAt = "";
        let dueDate = "";
        let dueTime = "";
        if (typeof dueRaw === "string" && dueRaw.trim()) {
          const parsed = new Date(dueRaw);
          if (!Number.isNaN(parsed.getTime())) {
            dueAt = parsed.toISOString();
            const yyyy = parsed.getFullYear();
            const mm = String(parsed.getMonth() + 1).padStart(2, "0");
            const dd = String(parsed.getDate()).padStart(2, "0");
            const hh = String(parsed.getHours()).padStart(2, "0");
            const min = String(parsed.getMinutes()).padStart(2, "0");
            dueDate = `${yyyy}-${mm}-${dd}`;
            dueTime = `${hh}:${min}`;
          }
        }

        const status = normalizeApiStatus(node);
        // Ignore drafts or unpublished assignments
        if (String(node.status || "").toLowerCase() !== "draft") {
          out.push({
            externalId: id ? `teams:${id}` : "",
            title: cleanTitle,
            courseName: String(courseName || "").trim(),
            dueAt,
            dueDate,
            dueTime,
            points,
            status,
            url: node.webUrl || "https://teams.cloud.microsoft/",
          });
        }
      }
      return;
    }

    // Recurse into common wrapper keys
    const keys = ["value", "assignments", "items", "data", "results", "records", "upcomingAssignments", "pastDueAssignments", "completedAssignments"];
    for (const key of keys) {
      if (node[key] && typeof node[key] === "object") {
        extractAssignmentsFromObject(node[key], out, seen, depth + 1);
      }
    }
  }

  function processPayload(url, text) {
    if (!text || text.length < 2) return;
    const trimmed = text.trim();
    if (!trimmed.startsWith("{") && !trimmed.startsWith("[")) return;
    let parsed;
    try {
      parsed = JSON.parse(trimmed);
    } catch {
      return;
    }
    recordClassesFromPayload(parsed);
    const extracted = [];
    const seen = new Set();
    extractAssignmentsFromObject(parsed, extracted, seen, 0);
    if (extracted.length > 0) {
      window.postMessage(
        {
          __roweTeamsEvent: "api_assignments",
          url,
          assignments: extracted,
        },
        "*"
      );
    }
  }

  // Passive fetch wrapper
  const origFetch = window.fetch;
  if (typeof origFetch === "function") {
    window.fetch = function (...args) {
      const req = args[0];
      const url = typeof req === "string" ? req : req && req.url ? req.url : "";
      const promise = origFetch.apply(this, args);
      if (looksRelevantUrl(url)) {
        promise
          .then((resp) => {
            try {
              if (!resp || !resp.ok) return;
              const ct = (resp.headers && resp.headers.get("content-type")) || "";
              if (!ct.includes("json")) return;
              resp
                .clone()
                .text()
                .then((txt) => processPayload(url, txt))
                .catch(() => {});
            } catch {}
          })
          .catch(() => {});
      }
      return promise;
    };
  }

  // Passive XMLHttpRequest wrapper
  const origOpen = XMLHttpRequest.prototype.open;
  const origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (method, url, ...rest) {
    this.__roweUrl = typeof url === "string" ? url : String(url || "");
    return origOpen.call(this, method, url, ...rest);
  };
  XMLHttpRequest.prototype.send = function (...args) {
    if (looksRelevantUrl(this.__roweUrl)) {
      this.addEventListener("load", function () {
        try {
          if (this.status >= 200 && this.status < 300 && typeof this.responseText === "string") {
            processPayload(this.__roweUrl, this.responseText);
          }
        } catch {}
      });
    }
    return origSend.apply(this, args);
  };
})();
