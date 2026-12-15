// Runs in the page's MAIN world at document_start.
// Passively observes Microsoft Teams / Assignments JSON responses (fetch & XHR)
// without modifying requests or responses, forwarding extracted assignment data
// to the isolated Rowe scraper via window.postMessage.
//
// IMPORTANT: Microsoft Teams APIs frequently return ALL class assignments (including
// already-submitted/completed ones) where the teacher-level `status` is still "assigned".
// We therefore carefully distinguish:
//   - Explicitly COMPLETED assignments (submitted/turnedIn/returned/graded/earnedPoints/completed URL)
//   - Explicitly ACTIVE assignments (student submission explicitly working/unsubmitted, or upcoming/pastDue URL)
//   - Unconfirmed assignments (no student submission status in payload) -> marked confirmedActive: false
//     so they are ONLY used to enrich DOM-visible Forthcoming/Past due cards, never blindly created as upcoming.

(() => {
  if (window.__ROWE_TEAMS_INTERCEPTOR_INSTALLED__) return;
  window.__ROWE_TEAMS_INTERCEPTOR_INSTALLED__ = true;

  const classMap = new Map(); // classId -> displayName

  function looksRelevantUrl(url) {
    if (!url || typeof url !== "string") return false;
    const lower = url.toLowerCase();
    // Never inspect Teams chat/channel message feeds (which contain old "View assignment" Adaptive Cards)
    if (
      lower.includes("/messages") ||
      lower.includes("/conversations") ||
      lower.includes("/threads") ||
      lower.includes("chatsvc") ||
      lower.includes("/activity")
    ) {
      return false;
    }
    return (
      lower.includes("assignments.onenote.com") ||
      lower.includes("assignments.teams.microsoft.com") ||
      lower.includes("/education/") ||
      lower.includes("/edu/") ||
      lower.includes("getassignments") ||
      lower.includes("studentassignments")
    );
  }

  function inferUrlStatusHint(url) {
    const lower = (url || "").toLowerCase();
    if (
      lower.includes("completed") ||
      lower.includes("turnedin") ||
      lower.includes("turned_in") ||
      lower.includes("submitted") ||
      lower.includes("returned") ||
      lower.includes("graded")
    ) {
      return "completed";
    }
    if (lower.includes("pastdue") || lower.includes("past_due") || lower.includes("overdue") || lower.includes("missing")) {
      return "past_due";
    }
    if (lower.includes("upcoming") || lower.includes("forthcoming") || lower.includes("notstarted") || lower.includes("unsubmitted")) {
      return "forthcoming";
    }
    return "";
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

  function extractSubmissionObj(item) {
    if (!item || typeof item !== "object") return null;
    if (item.submission && typeof item.submission === "object") return item.submission;
    if (item.userSubmission && typeof item.userSubmission === "object") return item.userSubmission;
    if (item.studentSubmission && typeof item.studentSubmission === "object") return item.studentSubmission;
    if (item.mySubmission && typeof item.mySubmission === "object") return item.mySubmission;
    if (Array.isArray(item.submissions) && item.submissions.length > 0 && typeof item.submissions[0] === "object") {
      return item.submissions[0];
    }
    return null;
  }

  function classifyApiStatus(item, contextHint) {
    const sub = extractSubmissionObj(item);

    // 1. Check explicit completion signals on item OR its submission object
    const subStatus = String(
      item.submissionStatus ||
        item.mySubmissionStatus ||
        item.userSubmissionStatus ||
        item.studentSubmissionStatus ||
        item.submissionState ||
        item.userStatus ||
        item.studentStatus ||
        (sub && (sub.status || sub.state || sub.submissionStatus)) ||
        ""
    )
      .trim()
      .toLowerCase();

    const hasCompletedTimestamp = Boolean(
      item.submittedDateTime ||
        item.turnedInDateTime ||
        item.returnedDateTime ||
        item.completedDateTime ||
        (sub && (sub.submittedDateTime || sub.turnedInDateTime || sub.returnedDateTime || sub.completedDateTime))
    );

    const hasCompletedFlag = Boolean(
      item.isCompleted === true ||
        item.isSubmitted === true ||
        item.isTurnedIn === true ||
        item.isReturned === true ||
        item.completed === true ||
        item.submitted === true ||
        item.turnedIn === true ||
        item.returned === true ||
        (sub && (sub.isSubmitted === true || sub.isTurnedIn === true || sub.isReturned === true || sub.isCompleted === true))
    );

    const hasEarnedGrade = Boolean(
      (item.pointsAwarded !== undefined && item.pointsAwarded !== null) ||
        (item.earnedPoints !== undefined && item.earnedPoints !== null) ||
        (sub && sub.outcomes && Array.isArray(sub.outcomes) && sub.outcomes.some((o) => o && (o.points != null || o.feedback != null)))
    );

    const subIndicatesCompleted =
      subStatus.includes("submitted") ||
      subStatus.includes("turnedin") ||
      subStatus.includes("turned_in") ||
      subStatus.includes("handedin") ||
      subStatus.includes("returned") ||
      subStatus.includes("completed") ||
      subStatus.includes("graded") ||
      subStatus.includes("excused");

    if (contextHint === "completed" || hasCompletedTimestamp || hasCompletedFlag || hasEarnedGrade || subIndicatesCompleted) {
      return { status: "completed", confirmedActive: false };
    }

    // 2. Check explicit active (NOT yet submitted) signals
    const subIndicatesActive =
      subStatus === "working" ||
      subStatus === "unsubmitted" ||
      subStatus === "notstarted" ||
      subStatus === "not_started" ||
      subStatus === "inprogress" ||
      subStatus === "in_progress" ||
      subStatus === "reassigned" ||
      subStatus === "viewed" ||
      subStatus === "new" ||
      item.isCompleted === false ||
      item.isSubmitted === false ||
      item.isTurnedIn === false;

    const dueRaw = item.dueDateTime || item.dueDate;
    const isPastDueTime = dueRaw ? !Number.isNaN(Date.parse(dueRaw)) && Date.parse(dueRaw) < Date.now() : false;

    if (contextHint === "past_due") {
      return { status: "past_due", confirmedActive: true };
    }
    if (contextHint === "forthcoming") {
      return { status: isPastDueTime ? "past_due" : "forthcoming", confirmedActive: true };
    }
    if (subIndicatesActive) {
      return { status: isPastDueTime ? "past_due" : "forthcoming", confirmedActive: true };
    }

    // 3. No student submission state and no upcoming/pastDue URL hint -> DO NOT assume forthcoming!
    return { status: isPastDueTime ? "past_due" : "forthcoming", confirmedActive: false };
  }

  function extractAssignmentsFromObject(node, out, seen, contextHint, depth = 0) {
    if (!node || typeof node !== "object" || depth > 5) return;

    if (Array.isArray(node)) {
      for (const el of node) {
        extractAssignmentsFromObject(el, out, seen, contextHint, depth + 1);
      }
      return;
    }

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

        if (String(node.status || "").toLowerCase() !== "draft") {
          const { status, confirmedActive } = classifyApiStatus(node, contextHint);
          out.push({
            externalId: id ? `teams:${id}` : "",
            title: cleanTitle,
            courseName: String(courseName || "").trim(),
            dueAt,
            dueDate,
            dueTime,
            points,
            status,
            confirmedActive,
            url: node.webUrl || "https://teams.cloud.microsoft/",
          });
        }
      }
      return;
    }

    const wrapperKeys = [
      ["completedAssignments", "completed"],
      ["turnedInAssignments", "completed"],
      ["returnedAssignments", "completed"],
      ["pastDueAssignments", "past_due"],
      ["overdueAssignments", "past_due"],
      ["upcomingAssignments", "forthcoming"],
      ["forthcomingAssignments", "forthcoming"],
      ["value", contextHint],
      ["assignments", contextHint],
      ["items", contextHint],
      ["data", contextHint],
      ["results", contextHint],
      ["records", contextHint],
    ];
    for (const [key, nextHint] of wrapperKeys) {
      if (node[key] && typeof node[key] === "object") {
        extractAssignmentsFromObject(node[key], out, seen, nextHint || contextHint, depth + 1);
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
    const urlHint = inferUrlStatusHint(url);
    const extracted = [];
    const seen = new Set();
    extractAssignmentsFromObject(parsed, extracted, seen, urlHint, 0);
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
