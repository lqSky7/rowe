package httpapi

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"sort"
	"strings"
	"time"

	"rowe-server/internal/config"
	"rowe-server/internal/crypto"
	"rowe-server/internal/middleware"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

// TeamsIntegrationHandler ingests scraped Microsoft Teams assignments from the Chrome extension
// and reconciles them into persistent, daily-repeating, deadline-aware Rowe tasks that auto-pin
// when under 3 days from their deadline.
type TeamsIntegrationHandler struct {
	store store.Store
	hub   *EventHub
	cfg   config.Config
}

func NewTeamsIntegrationHandler(st store.Store, hub *EventHub, cfg config.Config) *TeamsIntegrationHandler {
	return &TeamsIntegrationHandler{store: st, hub: hub, cfg: cfg}
}

type teamsAssignmentInput struct {
	ExternalID string `json:"externalId"`
	Title      string `json:"title"`
	CourseName string `json:"courseName,omitempty"`
	DueAt      string `json:"dueAt,omitempty"`   // RFC3339 timestamp with time/tz if known
	DueDate    string `json:"dueDate,omitempty"` // YYYY-MM-DD fallback
	DueTime    string `json:"dueTime,omitempty"` // HH:mm optional display/time hint
	Points     string `json:"points,omitempty"`  // e.g. "10 points"
	Status     string `json:"status,omitempty"`  // "forthcoming" | "past_due" | "completed"
	URL        string `json:"url,omitempty"`
}

type teamsSyncRequest struct {
	Assignments       []teamsAssignmentInput `json:"assignments"`
	TodayDate         string                 `json:"todayDate,omitempty"` // Client local YYYY-MM-DD
	AutoPinWithinDays *int                   `json:"autoPinWithinDays,omitempty"`
}

type teamsSyncTaskSummary struct {
	TaskID              string `json:"taskId"`
	ExternalID          string `json:"externalId"`
	Title               string `json:"title"`
	CourseName          string `json:"courseName,omitempty"`
	DeadlineDate        string `json:"deadlineDate,omitempty"`
	ScheduleDate        string `json:"scheduleDate,omitempty"`
	State               string `json:"state"`
	IsEffectivelyPinned bool   `json:"isEffectivelyPinned"`
	Action              string `json:"action"` // "created" | "updated" | "completed" | "unchanged" | "skipped_canceled"
}

type teamsSyncResponse struct {
	OK        bool                   `json:"ok"`
	Created   int                    `json:"created"`
	Updated   int                    `json:"updated"`
	Completed int                    `json:"completed"`
	Unchanged int                    `json:"unchanged"`
	SyncedAt  string                 `json:"syncedAt"`
	Items     []teamsSyncTaskSummary `json:"items"`
}

// Sync handles POST /api/v1/integrations/teams/sync (JWT account auth).
func (h *TeamsIntegrationHandler) Sync(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	h.handleSyncWithPolicy(w, r, fullUserPolicy(userID))
}

// ExtSync handles POST /api/v1/ext/c/{connKey}/integrations/teams/sync (API Connection auth).
func (h *TeamsIntegrationHandler) ExtSync(w http.ResponseWriter, r *http.Request) {
	policy, ok := resolveExternalConnection(r.Context(), h.store, h.cfg, w, r, r.PathValue("connKey"), connKindAPI)
	if !ok {
		return
	}
	if !policy.canWrite() || !policy.canReadTasks() {
		writeError(w, http.StatusForbidden, "connection does not permit syncing Teams tasks")
		return
	}
	if policy.DocumentScope == scopeSelectedFolders {
		writeError(w, http.StatusForbidden, "Selected Folders connections cannot write calendar tasks; use 'All Documents' or 'Tasks Only'")
		return
	}
	h.handleSyncWithPolicy(w, r, policy)
}

// Status handles GET /api/v1/integrations/teams/status (returns current synced Teams tasks).
func (h *TeamsIntegrationHandler) Status(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	args, _ := json.Marshal(map[string]any{
		"source":            "teams",
		"include_completed": false,
	})
	res, isErr := mcpH.toolListTasksPolicy(r.Context(), fullUserPolicy(userID), args)
	if isErr {
		writeError(w, http.StatusInternalServerError, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *TeamsIntegrationHandler) handleSyncWithPolicy(w http.ResponseWriter, r *http.Request, p accessPolicy) {
	var req teamsSyncRequest
	if !decodeJSON(w, r, &req) {
		return
	}

	resp, err := h.syncAssignments(r.Context(), p.UserID, req)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to sync Teams assignments: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func (h *TeamsIntegrationHandler) syncAssignments(ctx context.Context, userID string, req teamsSyncRequest) (*teamsSyncResponse, error) {
	now := time.Now().UTC()
	todayKey, todayStart := resolveDateKey(req.TodayDate)
	todayDocID := taskDayDocPrefix + todayKey

	autoPinDays := 3
	if req.AutoPinWithinDays != nil && *req.AutoPinWithinDays > 0 {
		autoPinDays = *req.AutoPinWithinDays
	}

	docs, err := h.store.ListDocumentsSince(ctx, userID, time.Time{})
	if err != nil {
		return nil, err
	}

	type docHolder struct {
		doc       *model.SyncDocument
		blocks    []roweBlock
		rawBlocks []json.RawMessage
		dirty     bool
	}

	docsByID := make(map[string]*docHolder)
	for i := range docs {
		d := docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked || !strings.HasPrefix(d.ID, taskDayDocPrefix) {
			continue
		}
		docCopy := d
		blocks := decodeRoweBlocks(docCopy.PayloadJSON)
		rawBlocks, _ := decodeRawBlockSlice(docCopy.PayloadJSON)
		docsByID[docCopy.ID] = &docHolder{
			doc:       &docCopy,
			blocks:    blocks,
			rawBlocks: rawBlocks,
		}
	}

	ensureDayHolder := func(dateKey string, dayStart time.Time) *docHolder {
		id := taskDayDocPrefix + dateKey
		if existing, ok := docsByID[id]; ok {
			return existing
		}
		fresh := &model.SyncDocument{
			ID:      id,
			UserID:  userID,
			SpaceID: "default-space",
			Title:   "Tasks · " + dayStart.Format("Jan 2, 2006"),
		}
		holder := &docHolder{doc: fresh}
		docsByID[id] = holder
		return holder
	}

	type existingRef struct {
		docID string
		idx   int
		block roweBlock
	}

	// Build lookup maps of existing Teams tasks across all task-day documents:
	// by externalId AND by normalized (title + courseName) fallback so DOM + Graph API never duplicate.
	pendingByKey := make(map[string][]existingRef)
	canceledByKey := make(map[string]bool)

	indexExistingBlock := func(docID string, idx int, blk roweBlock) {
		if blk.DeletedAt != nil || blk.Task == nil {
			return
		}
		keys := teamsMatchKeys(blk.Task.ExternalID, blk.Content, blk.Task.CourseName, blk.Task.Source)
		if len(keys) == 0 {
			return
		}
		for _, k := range keys {
			switch blk.Task.State {
			case 0:
				pendingByKey[k] = append(pendingByKey[k], existingRef{docID: docID, idx: idx, block: blk})
			case 2:
				canceledByKey[k] = true
			}
		}
	}

	for docID, holder := range docsByID {
		for bi := range holder.blocks {
			blk := &holder.blocks[bi]
			// Auto-clean legacy bogus Teams channel-post cards ("View assignment")
			if blk.DeletedAt == nil && blk.Task != nil &&
				normalizeTaskSource(blk.Task.Source) == "teams" &&
				strings.EqualFold(strings.TrimSpace(blk.Task.CourseName), "view assignment") {
				delAt := now
				blk.DeletedAt = &delAt
				blk.UpdatedAt = now
				if bi < len(holder.rawBlocks) {
					holder.rawBlocks[bi], _ = mergeBlockPatch(holder.rawBlocks[bi], *blk)
				}
				holder.dirty = true
				continue
			}
			indexExistingBlock(docID, bi, *blk)
		}
	}

	out := &teamsSyncResponse{
		OK:       true,
		SyncedAt: now.Format(time.RFC3339),
		Items:    make([]teamsSyncTaskSummary, 0, len(req.Assignments)),
	}

	// Deduplicate incoming assignments by title+course so completed ALWAYS overrides forthcoming
	completedIncomingByTC := make(map[string]bool)
	completedIncomingByTitle := make(map[string]bool)
	for _, raw := range req.Assignments {
		if normalizeTeamsStatus(raw.Status) == "completed" {
			t := strings.ToLower(strings.TrimSpace(raw.Title))
			c := strings.ToLower(strings.TrimSpace(raw.CourseName))
			if t != "" {
				completedIncomingByTC[c+"|"+t] = true
				completedIncomingByTitle[t] = true
			}
		}
	}

	seenIncoming := make(map[string]bool)

	for _, raw := range req.Assignments {
		title := strings.TrimSpace(raw.Title)
		if title == "" {
			continue
		}
		course := strings.TrimSpace(raw.CourseName)
		if strings.EqualFold(course, "view assignment") {
			continue
		}
		extID := normalizeTeamsExternalID(raw.ExternalID, title, course)
		if seenIncoming[extID] {
			continue
		}
		seenIncoming[extID] = true

		status := normalizeTeamsStatus(raw.Status)
		tcNorm := strings.ToLower(course) + "|" + strings.ToLower(title)
		if status != "completed" && (completedIncomingByTC[tcNorm] || (course == "" && completedIncomingByTitle[strings.ToLower(title)])) {
			status = "completed"
		}
		deadlinePtr, deadlineDayPtr := parseTeamsDue(raw.DueAt, raw.DueDate, raw.DueTime)
		notes := buildTeamsAssignmentNotes(course, raw.DueTime, raw.Points)
		extURL := strings.TrimSpace(raw.URL)
		keys := teamsMatchKeys(extID, title, course, "teams")

		// Find any active pending occurrences matching this assignment
		var matched []existingRef
		seenRef := make(map[string]bool)
		isCanceled := false
		for _, k := range keys {
			if canceledByKey[k] {
				isCanceled = true
			}
			for _, ref := range pendingByKey[k] {
				// Guard title-only fallback so two different courses with the same assignment title never collide
				if strings.HasPrefix(k, "t:") && course != "" && ref.block.Task != nil && strings.TrimSpace(ref.block.Task.CourseName) != "" &&
					!strings.EqualFold(strings.TrimSpace(ref.block.Task.CourseName), course) {
					continue
				}
				refKey := ref.docID + "|" + ref.block.ID
				if !seenRef[refKey] {
					seenRef[refKey] = true
					matched = append(matched, ref)
				}
			}
		}

		// Handle Completed on Teams: mark active pending tasks completed and stop daily repetition
		if status == "completed" {
			if len(matched) == 0 {
				out.Unchanged++
				continue
			}
			for _, ref := range matched {
				holder := docsByID[ref.docID]
				if holder == nil || ref.idx >= len(holder.blocks) {
					continue
				}
				blk := &holder.blocks[ref.idx]
				if blk.Task == nil {
					continue
				}
				blk.Task.State = 1
				blk.Task.CheckedDate = &now
				blk.Task.RepeatRule = nil // Turned in on Teams — stop daily nagging
				blk.UpdatedAt = now
				if ref.idx < len(holder.rawBlocks) {
					holder.rawBlocks[ref.idx], _ = mergeBlockPatch(holder.rawBlocks[ref.idx], *blk)
				}
				holder.dirty = true
			}
			out.Completed++
			out.Items = append(out.Items, teamsSyncTaskSummary{
				TaskID:     matched[0].block.ID,
				ExternalID: extID,
				Title:      title,
				CourseName: course,
				State:      "completed",
				Action:     "completed",
			})
			continue
		}

		// Respect explicit user dismissal (canceled in Rowe)
		if isCanceled && len(matched) == 0 {
			out.Unchanged++
			out.Items = append(out.Items, teamsSyncTaskSummary{
				ExternalID: extID,
				Title:      title,
				CourseName: course,
				State:      "canceled",
				Action:     "skipped_canceled",
			})
			continue
		}

		// Compute persistent daily repeat rule until the deadline date
		var repeatRule *roweRepeatRule
		if deadlineDayPtr != nil {
			endDay := *deadlineDayPtr
			if !endDay.Before(todayStart) {
				startCopy := todayStart
				repeatRule = &roweRepeatRule{
					Frequency: "Daily",
					StartDate: &startCopy,
					EndDate:   &endDay,
				}
			} else {
				// Past due: still repeat daily (without stale past endDate) or keep pending rolling over daily until done
				startCopy := todayStart
				repeatRule = &roweRepeatRule{
					Frequency: "Daily",
					StartDate: &startCopy,
				}
			}
		} else {
			startCopy := todayStart
			repeatRule = &roweRepeatRule{
				Frequency: "Daily",
				StartDate: &startCopy,
			}
		}

		autoPinVal := autoPinDays

		if len(matched) > 0 {
			// Update the newest/canonical pending occurrence (preserve user's manual isPinned or tomorrow's schedule)
			sort.Slice(matched, func(i, j int) bool {
				return matched[i].docID > matched[j].docID
			})
			target := matched[0]
			holder := docsByID[target.docID]
			blk := &holder.blocks[target.idx]
			changed := false

			if blk.Content != title {
				blk.Content = title
				changed = true
			}
			if blk.Task.Source != "teams" {
				blk.Task.Source = "teams"
				changed = true
			}
			if blk.Task.ExternalID != extID {
				blk.Task.ExternalID = extID
				changed = true
			}
			if extURL != "" && blk.Task.ExternalURL != extURL {
				blk.Task.ExternalURL = extURL
				changed = true
			}
			if course != "" && blk.Task.CourseName != course {
				blk.Task.CourseName = course
				changed = true
			}
			if notes != "" && blk.Task.Notes == "" {
				blk.Task.Notes = notes
				changed = true
			} else if notes != "" && strings.HasPrefix(blk.Task.Notes, "Teams · ") && blk.Task.Notes != notes {
				blk.Task.Notes = notes
				changed = true
			}
			if deadlinePtr != nil && (blk.Task.DeadlineDate == nil || !blk.Task.DeadlineDate.Equal(*deadlinePtr)) {
				dCopy := *deadlinePtr
				blk.Task.DeadlineDate = &dCopy
				changed = true
			}
			if repeatRule != nil {
				if blk.Task.RepeatRule == nil {
					blk.Task.RepeatRule = repeatRule
					changed = true
				} else if repeatRule.EndDate != nil && (blk.Task.RepeatRule.EndDate == nil || !blk.Task.RepeatRule.EndDate.Equal(*repeatRule.EndDate)) {
					endCopy := *repeatRule.EndDate
					blk.Task.RepeatRule.EndDate = &endCopy
					changed = true
				}
			}
			if blk.Task.AutoPinWithinDays == nil && !blk.Task.IsPinned {
				// Keep user's explicit unpin if they already had a task, otherwise ensure auto-pin if unset on newly migrated task
			}

			action := "unchanged"
			if changed {
				blk.UpdatedAt = now
				if target.idx < len(holder.rawBlocks) {
					holder.rawBlocks[target.idx], _ = mergeBlockPatch(holder.rawBlocks[target.idx], *blk)
				}
				holder.dirty = true
				out.Updated++
				action = "updated"
			} else {
				out.Unchanged++
			}

			schedStr := strings.TrimPrefix(target.docID, taskDayDocPrefix)
			dlStr := ""
			if blk.Task.DeadlineDate != nil {
				dlStr = blk.Task.DeadlineDate.UTC().Format(time.RFC3339)
			}
			out.Items = append(out.Items, teamsSyncTaskSummary{
				TaskID:              blk.ID,
				ExternalID:          extID,
				Title:               blk.Content,
				CourseName:          blk.Task.CourseName,
				DeadlineDate:        dlStr,
				ScheduleDate:        schedStr,
				State:               "pending",
				IsEffectivelyPinned: isTaskEffectivelyPinned(blk.Task, todayStart),
				Action:              action,
			})
			continue
		}

		// Create brand-new persistent Teams task on today's task-day document
		holder := ensureDayHolder(todayKey, todayStart)
		maxOrder := float64(now.UnixNano()) / 1e9
		for _, b := range holder.blocks {
			if b.SortOrder != nil && *b.SortOrder >= maxOrder {
				maxOrder = *b.SortOrder + 1.0
			}
		}

		schedCopy := todayStart
		taskMeta := &roweTaskMeta{
			State:             0,
			ScheduleDate:      &schedCopy,
			DeadlineDate:      deadlinePtr,
			RepeatRule:        repeatRule,
			Notes:             notes,
			IsInbox:           true,
			IsPinned:          status == "past_due",
			AutoPinWithinDays: &autoPinVal,
			Source:            "teams",
			ExternalID:        extID,
			ExternalURL:       extURL,
			CourseName:        course,
		}

		newBlk := roweBlock{
			ID:         deterministicTeamsTaskID(extID, todayDocID),
			DocumentID: todayDocID,
			Kind:       "text",
			Content:    title,
			TextStyle:  "body",
			ListStyle:  "todo",
			Alignment:  "leading",
			Decoration: "none",
			Color:      "Default",
			Task:       taskMeta,
			UpdatedAt:  now,
			SortOrder:  &maxOrder,
		}

		// Revive if an identical ID tombstone existed in today's doc, else append
		replaced := false
		for bi := range holder.blocks {
			if holder.blocks[bi].ID == newBlk.ID {
				holder.blocks[bi] = newBlk
				if bi < len(holder.rawBlocks) {
					holder.rawBlocks[bi] = marshalBlockToRaw(newBlk)
				}
				replaced = true
				break
			}
		}
		if !replaced {
			holder.blocks = append(holder.blocks, newBlk)
			holder.rawBlocks = append(holder.rawBlocks, marshalBlockToRaw(newBlk))
		}
		holder.dirty = true
		indexExistingBlock(todayDocID, len(holder.blocks)-1, newBlk)

		out.Created++
		dlStr := ""
		if deadlinePtr != nil {
			dlStr = deadlinePtr.UTC().Format(time.RFC3339)
		}
		out.Items = append(out.Items, teamsSyncTaskSummary{
			TaskID:              newBlk.ID,
			ExternalID:          extID,
			Title:               newBlk.Content,
			CourseName:          course,
			DeadlineDate:        dlStr,
			ScheduleDate:        todayKey,
			State:               "pending",
			IsEffectivelyPinned: isTaskEffectivelyPinned(taskMeta, todayStart),
			Action:              "created",
		})
	}

	// Persist all modified day documents in a single atomic SQLite batch transaction and publish one SSE wakeup
	dirtyDocs := make([]model.SyncDocument, 0, len(docsByID))
	for _, holder := range docsByID {
		if !holder.dirty {
			continue
		}
		if len(holder.rawBlocks) != len(holder.blocks) {
			holder.rawBlocks = marshalBlocksToRaw(holder.blocks)
		}
		holder.doc.UserID = userID
		holder.doc.IsTrashed = false
		holder.doc.PayloadJSON = encodePayloadWithBlocks(holder.doc.PayloadJSON, holder.rawBlocks, true)
		holder.doc.UpdatedAt = now
		dirtyDocs = append(dirtyDocs, *holder.doc)
	}
	if len(dirtyDocs) > 0 {
		res, err := h.store.UpsertDocumentsBatchWithOptions(ctx, userID, dirtyDocs, store.PushBatchOptions{})
		if err != nil {
			return nil, err
		}
		if h.hub != nil && len(res.ChangedIDs) > 0 {
			evtDocID := ""
			if len(res.ChangedIDs) == 1 {
				evtDocID = res.ChangedIDs[0]
			}
			h.hub.Publish(userID, SyncEvent{
				Type:           "doc.updated",
				DocID:          evtDocID,
				OriginDeviceID: "teams-extension",
				ServerTime:     res.ServerTimeMs,
			})
		}
	}

	return out, nil
}

func normalizeTeamsStatus(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "completed", "turned_in", "turnedin", "submitted", "returned", "graded":
		return "completed"
	case "past_due", "pastdue", "past due", "overdue", "missing":
		return "past_due"
	default:
		return "forthcoming"
	}
}

func normalizeTeamsExternalID(rawID, title, course string) string {
	clean := strings.TrimSpace(rawID)
	if clean != "" {
		if !strings.HasPrefix(strings.ToLower(clean), "teams:") {
			return "teams:" + clean
		}
		return clean
	}
	norm := strings.ToLower(strings.TrimSpace(course)) + "|" + strings.ToLower(strings.TrimSpace(title))
	sum := sha256.Sum256([]byte("teams-assignment|" + norm))
	return "teams:" + hex.EncodeToString(sum[:12])
}

func deterministicTeamsTaskID(externalID, docID string) string {
	sum := sha256.Sum256([]byte("teams-task|" + externalID + "|" + docID))
	return "teams-" + hex.EncodeToString(sum[:12])
}

func teamsMatchKeys(externalID, title, course, source string) []string {
	var keys []string
	if cleanID := strings.TrimSpace(externalID); cleanID != "" {
		keys = append(keys, "id:"+strings.ToLower(cleanID))
	}
	normTitle := strings.ToLower(strings.TrimSpace(title))
	if normTitle != "" && (normalizeTaskSource(source) == "teams" || strings.HasPrefix(strings.ToLower(strings.TrimSpace(externalID)), "teams:")) {
		normCourse := strings.ToLower(strings.TrimSpace(course))
		keys = append(keys, "tc:"+normCourse+"|"+normTitle)
		keys = append(keys, "t:"+normTitle)
	}
	return keys
}

func parseTeamsDue(dueAt, dueDate, dueTime string) (*time.Time, *time.Time) {
	if clean := strings.TrimSpace(dueAt); clean != "" {
		if t, err := time.Parse(time.RFC3339Nano, clean); err == nil {
			u := t.UTC()
			day := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
			return &u, &day
		}
		if t, err := time.Parse(time.RFC3339, clean); err == nil {
			u := t.UTC()
			day := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
			return &u, &day
		}
	}
	if cleanDate := strings.TrimSpace(dueDate); cleanDate != "" {
		if d, err := time.Parse("2006-01-02", cleanDate); err == nil {
			hour, min := 23, 59
			if ct := strings.TrimSpace(dueTime); ct != "" {
				var ph, pm int
				if _, scanErr := fmt.Sscanf(ct, "%d:%d", &ph, &pm); scanErr == nil && ph >= 0 && ph <= 23 && pm >= 0 && pm <= 59 {
					hour, min = ph, pm
				}
			}
			full := time.Date(d.Year(), d.Month(), d.Day(), hour, min, 0, 0, time.UTC)
			day := time.Date(d.Year(), d.Month(), d.Day(), 0, 0, 0, 0, time.UTC)
			return &full, &day
		}
	}
	return nil, nil
}

func buildTeamsAssignmentNotes(course, dueTime, points string) string {
	var parts []string
	if c := strings.TrimSpace(course); c != "" {
		parts = append(parts, c)
	}
	if t := strings.TrimSpace(dueTime); t != "" {
		parts = append(parts, "Due at "+t)
	}
	if p := strings.TrimSpace(points); p != "" {
		parts = append(parts, p)
	}
	if len(parts) == 0 {
		return ""
	}
	return "Teams · " + strings.Join(parts, " · ")
}

// Keep unused crypto import referenced if needed cleanly
var _ = crypto.NewID
