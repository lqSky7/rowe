package httpapi

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"rowe-server/internal/model"
)

// Single authoritative specification of Rowe app conventions synchronized with RoweCore.
// Updating tool specs or model constants here automatically updates tools/list AND rowe://docs/agent-guide.
var roweAppSchemaVersion = "2026.12"

var supportedRepeatFrequencies = []string{
	"Daily",
	"Weekdays",
	"Weekly",
	"Every 2 Weeks",
	"Monthly",
	"Yearly",
}

var supportedClassPatterns = []string{
	"Stacked Pages",
	"Isometric Grid",
	"Focus Rings",
	"Signal Nodes",
	"Drafting Lines",
	"Blueprint Dots",
}

var supportedClassSurfaces = []string{
	"Adaptive",
	"Paper Ink",
	"Noir Ink",
}

type mcpToolSpec struct {
	Name          string
	Title         string
	Description   string
	Category      string // "meta" | "documents" | "classes" | "pins" | "folders" | "tasks"
	ReadOnly      bool
	Destructive   bool
	Idempotent    bool
	RequiresDocs  bool
	RequiresPins  bool
	RequiresWrite bool
	InputSchema   map[string]any
}

func allMCPToolSpecs() []mcpToolSpec {
	return []mcpToolSpec{
		{
			Name:        "get_workspace_context",
			Title:       "Get Workspace Context",
			Description: "Return caller's active permissions, document scope, current server UTC date, accessible folders, and task/document summary.",
			Category:    "meta",
			ReadOnly:    true,
			Idempotent:  true,
			InputSchema: map[string]any{
				"type":       "object",
				"properties": map[string]any{},
			},
		},
		{
			Name:         "list_folders",
			Title:        "List Folders",
			Description:  "List accessible workspace folders (with folder IDs, names, and document counts).",
			Category:     "folders",
			ReadOnly:     true,
			Idempotent:   true,
			RequiresDocs: true,
			InputSchema: map[string]any{
				"type":       "object",
				"properties": map[string]any{},
			},
		},
		{
			Name:         "list_documents",
			Title:        "List Documents",
			Description:  "List accessible notes, documents, nested subpages, and Class notebooks in Rowe (excludes hidden daily task containers), including parent_document_id and subpage_count.",
			Category:     "documents",
			ReadOnly:     true,
			Idempotent:   true,
			RequiresDocs: true,
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"include_trashed": map[string]any{"type": "boolean", "description": "Include trashed documents (default false)."},
					"classes_only":    map[string]any{"type": "boolean", "description": "Return only Class notebooks (default false)."},
					"folder_id":       map[string]any{"type": "string", "description": "Optional folder ID filter."},
					"query":           map[string]any{"type": "string", "description": "Optional case-insensitive title, course code, or subtitle filter."},
				},
			},
		},
		{
			Name:         "read_document",
			Title:        "Read Document",
			Description:  "Read the full Markdown content of an unlocked accessible Rowe document by document_id or title, including parent_document_id, subpage_count, and structured rowe://doc/ links for nested pages and cards.",
			Category:     "documents",
			ReadOnly:     true,
			Idempotent:   true,
			RequiresDocs: true,
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"document_id": map[string]any{"type": "string", "description": "Document ID to read."},
					"title":       map[string]any{"type": "string", "description": "Case-insensitive title lookup if document_id is omitted."},
				},
			},
		},
		{
			Name:        "search_documents",
			Title:       "Search Workspace",
			Description: "Search across unlocked accessible Rowe documents and/or tasks by keyword. Document hits include parent_document_id and subpage_count.",
			Category:    "meta",
			ReadOnly:    true,
			Idempotent:  true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"query"},
				"properties": map[string]any{
					"query": map[string]any{"type": "string", "description": "Search keyword or phrase."},
				},
			},
		},
		{
			Name:          "create_document",
			Title:         "Create Document",
			Description:   "Create a new Rowe document, nested subpage (via parent_document_id), or Class notebook from a title and Markdown body (optionally in a folder). Syncs immediately to macOS and iOS.",
			Category:      "documents",
			RequiresDocs:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"title"},
				"properties": map[string]any{
					"title":              map[string]any{"type": "string", "description": "Document or Class title."},
					"markdown":           map[string]any{"type": "string", "description": "Markdown body supporting headings (#/##/###), checklists (- [ ]), bullets (- ), code blocks (```lang), quotes (> ), and dividers (---)."},
					"folder_id":          map[string]any{"type": "string", "description": "Optional target folder ID (must be within Selected Folders if scoped)."},
					"parent_document_id": map[string]any{"type": "string", "description": "Optional parent document ID when creating a nested subpage (stored in the payload envelope)."},
					"is_class":           map[string]any{"type": "boolean", "description": "Create as a Class notebook with daily auto page-breaks (default false)."},
					"course_code":        map[string]any{"type": "string", "description": "Optional course code when is_class is true (e.g. CS 301)."},
					"subtitle":           map[string]any{"type": "string", "description": "Optional class schedule or room subtitle when is_class is true."},
				},
			},
		},
		{
			Name:          "update_document",
			Title:         "Update Document",
			Description:   "Update an unlocked document's title and/or append or replace its Markdown blocks while preserving document style/theme.",
			Category:      "documents",
			Idempotent:    true,
			RequiresDocs:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"document_id"},
				"properties": map[string]any{
					"document_id": map[string]any{"type": "string", "description": "ID of the document to update."},
					"title":       map[string]any{"type": "string", "description": "Optional new title."},
					"markdown":    map[string]any{"type": "string", "description": "Markdown content to append or replace."},
					"mode":        map[string]any{"type": "string", "enum": []string{"append", "replace"}, "description": "Whether to append or replace blocks (default append)."},
				},
			},
		},
		{
			Name:          "delete_document",
			Title:         "Trash Document",
			Description:   "Move an accessible Rowe document to Trash (reversible in app).",
			Category:      "documents",
			Destructive:   true,
			Idempotent:    true,
			RequiresDocs:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"document_id"},
				"properties": map[string]any{
					"document_id": map[string]any{"type": "string", "description": "ID of the document to move to Trash."},
				},
			},
		},
		{
			Name:         "list_classes",
			Title:        "List Classes",
			Description:  "List all accessible Class notebooks with course code, subtitle, card styling, and session count.",
			Category:     "classes",
			ReadOnly:     true,
			Idempotent:   true,
			RequiresDocs: true,
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"query":           map[string]any{"type": "string", "description": "Optional case-insensitive filter on title, course code, or subtitle."},
					"include_trashed": map[string]any{"type": "boolean", "description": "Include trashed classes (default false)."},
				},
			},
		},
		{
			Name:          "create_class",
			Title:         "Create Class",
			Description:   "Create a new Class notebook with course code, subtitle, isometric card style, and optional initial lecture notes (with today's date stamp). Syncs live to macOS and iOS Classes tab.",
			Category:      "classes",
			RequiresDocs:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"title"},
				"properties": map[string]any{
					"title":            map[string]any{"type": "string", "description": "Class name (e.g. Distributed Systems)."},
					"course_code":      map[string]any{"type": "string", "description": "Optional course code (e.g. CS 401)."},
					"subtitle":         map[string]any{"type": "string", "description": "Optional schedule, professor, or room subtitle."},
					"pattern":          map[string]any{"type": "string", "enum": supportedClassPatterns, "description": "Isometric card pattern (default 'Stacked Pages')."},
					"surface":          map[string]any{"type": "string", "enum": supportedClassSurfaces, "description": "Card surface theme (default 'Adaptive')."},
					"show_solid_bevel": map[string]any{"type": "boolean", "description": "Show 3D bottom shadow edge on the class card (default true)."},
					"markdown":         map[string]any{"type": "string", "description": "Optional initial lecture notes in Markdown."},
					"folder_id":        map[string]any{"type": "string", "description": "Optional folder ID."},
				},
			},
		},
		{
			Name:          "update_class",
			Title:         "Update Class",
			Description:   "Update a Class notebook's title, course code, subtitle, card pattern/surface/bevel, folder, or convert a regular document to/from a Class.",
			Category:      "classes",
			Idempotent:    true,
			RequiresDocs:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"document_id"},
				"properties": map[string]any{
					"document_id":      map[string]any{"type": "string", "description": "Class (or document) ID to update."},
					"title":            map[string]any{"type": "string", "description": "Optional new class title."},
					"course_code":      map[string]any{"type": "string", "description": "Optional course code (pass empty string to clear)."},
					"subtitle":         map[string]any{"type": "string", "description": "Optional subtitle (pass empty string to clear)."},
					"pattern":          map[string]any{"type": "string", "enum": supportedClassPatterns, "description": "Optional isometric card pattern."},
					"surface":          map[string]any{"type": "string", "enum": supportedClassSurfaces, "description": "Optional card surface theme."},
					"show_solid_bevel": map[string]any{"type": "boolean", "description": "Optional 3D bottom shadow edge toggle."},
					"is_class":         map[string]any{"type": "boolean", "description": "Set true to convert a regular document into a Class, or false to revert to a regular document."},
					"folder_id":        map[string]any{"type": "string", "description": "Optional target folder ID."},
					"is_starred":       map[string]any{"type": "boolean", "description": "Optional starred toggle."},
				},
			},
		},
		{
			Name:          "append_class_notes",
			Title:         "Append Class Notes",
			Description:   "Append lecture notes (Markdown) to a Class notebook. Automatically inserts a Page Break + date header when starting a new day ONLY if the previous page already has content (never inserts empty page breaks).",
			Category:      "classes",
			RequiresDocs:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"document_id", "markdown"},
				"properties": map[string]any{
					"document_id": map[string]any{"type": "string", "description": "Class document ID."},
					"markdown":    map[string]any{"type": "string", "description": "Lecture notes in Markdown to append."},
					"date":        map[string]any{"type": "string", "description": "Optional session date YYYY-MM-DD, 'today', or 'yesterday' (default today)."},
				},
			},
		},
		{
			Name:          "delete_class",
			Title:         "Trash Class",
			Description:   "Move a Class notebook to Trash (reversible in app).",
			Category:      "classes",
			Destructive:   true,
			Idempotent:    true,
			RequiresDocs:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"document_id"},
				"properties": map[string]any{
					"document_id": map[string]any{"type": "string", "description": "Class document ID to move to Trash."},
				},
			},
		},
		{
			Name:         "list_pins",
			Title:        "List Pins",
			Description:  "List Rowe Pinboard items with tags, links, OCR previews, and photo dimensions (never raw base64 blobs).",
			Category:     "pins",
			ReadOnly:     true,
			Idempotent:   true,
			RequiresPins: true,
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"tag":   map[string]any{"type": "string", "description": "Optional tag filter (without #)."},
					"kind":  map[string]any{"type": "string", "enum": []string{"text", "media", "link"}, "description": "Optional kind filter."},
					"query": map[string]any{"type": "string", "description": "Optional search query matching caption, tags, link, or OCR text."},
					"limit": map[string]any{"type": "integer", "description": "Max results (default 50, max 100)."},
				},
			},
		},
		{
			Name:         "read_pin",
			Title:        "Read Pin",
			Description:  "Read full Markdown summary of a Pinboard item including OCR text, link, tags, and photo dimensions.",
			Category:     "pins",
			ReadOnly:     true,
			Idempotent:   true,
			RequiresPins: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"id"},
				"properties": map[string]any{
					"id": map[string]any{"type": "string", "description": "Pin document ID (pin-...)."},
				},
			},
		},
		{
			Name:          "create_pin",
			Title:         "Create Pin",
			Description:   "Create a new Rowe Pinboard item (text, link, and tags) syncing live via SSE to macOS and iOS Pinboards.",
			Category:      "pins",
			RequiresPins:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"text": map[string]any{"type": "string", "description": "Pin text, quote, or caption."},
					"url":  map[string]any{"type": "string", "description": "Optional URL for a Link pin."},
					"tags": map[string]any{"type": "array", "items": map[string]any{"type": "string"}, "description": "Optional manual tags."},
				},
			},
		},
		{
			Name:          "update_pin",
			Title:         "Update Pin",
			Description:   "Update a Pinboard item's text or add/remove tags.",
			Category:      "pins",
			Idempotent:    true,
			RequiresPins:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"id"},
				"properties": map[string]any{
					"id":          map[string]any{"type": "string", "description": "Pin ID to update."},
					"text":        map[string]any{"type": "string", "description": "Optional updated text/caption."},
					"add_tags":    map[string]any{"type": "array", "items": map[string]any{"type": "string"}, "description": "Tags to add."},
					"remove_tags": map[string]any{"type": "array", "items": map[string]any{"type": "string"}, "description": "Tags to remove (dismissing auto-tags)."},
				},
			},
		},
		{
			Name:          "delete_pin",
			Title:         "Trash Pin",
			Description:   "Move a Pinboard item to Trash.",
			Category:      "pins",
			Destructive:   true,
			Idempotent:    true,
			RequiresPins:  true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"id"},
				"properties": map[string]any{
					"id": map[string]any{"type": "string", "description": "Pin ID to trash."},
				},
			},
		},
		{
			Name:        "list_tasks",
			Title:       "List Tasks",
			Description: "List tasks in Rowe. Filter by date (YYYY-MM-DD, 'today', 'tomorrow'), pinned status, or source (e.g. 'teams'), including deadlines, repeat rules, and pin state.",
			Category:    "tasks",
			ReadOnly:    true,
			Idempotent:  true,
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"date":              map[string]any{"type": "string", "description": "Optional date filter: YYYY-MM-DD, 'today', 'tomorrow', or 'yesterday'."},
					"include_completed": map[string]any{"type": "boolean", "description": "Include completed/canceled tasks (default true)."},
					"pinned_only":       map[string]any{"type": "boolean", "description": "Return only effectively pinned tasks (manually pinned or within auto-pin deadline window)."},
					"source":            map[string]any{"type": "string", "enum": []string{"teams"}, "description": "Optional external task source filter (e.g. 'teams')."},
				},
			},
		},
		{
			Name:          "create_task",
			Title:         "Create Task",
			Description:   "Create a new task on a given day (defaults to today) with optional notes, deadline, repeat frequency/end date, pin state, auto-pin deadline window, and source metadata (e.g. Microsoft Teams), syncing live to macOS and iOS.",
			Category:      "tasks",
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"title"},
				"properties": map[string]any{
					"title":                map[string]any{"type": "string", "description": "Task title."},
					"date":                 map[string]any{"type": "string", "description": "Schedule date YYYY-MM-DD, 'today', or 'tomorrow' (default today)."},
					"deadline_date":        map[string]any{"type": "string", "description": "Optional deadline date/time (RFC3339 or YYYY-MM-DD)."},
					"notes":                map[string]any{"type": "string", "description": "Optional task notes."},
					"repeat_frequency":     map[string]any{"type": "string", "enum": supportedRepeatFrequencies, "description": "Optional repeat schedule (e.g. 'Daily', 'Weekdays', 'Weekly', 'Every 2 Weeks', 'Monthly', 'Yearly')."},
					"repeat_end_date":      map[string]any{"type": "string", "description": "Optional inclusive final date YYYY-MM-DD for persistent repeating tasks (stops repeating after this date and keeps deadline fixed)."},
					"is_pinned":            map[string]any{"type": "boolean", "description": "Pin this task to the top of the task list (below habits)."},
					"auto_pin_within_days": map[string]any{"type": "integer", "description": "Automatically pin when fewer than N days remain before deadline_date (e.g. 3)."},
					"source":               map[string]any{"type": "string", "enum": []string{"teams"}, "description": "Optional external origin (e.g. 'teams')."},
					"external_id":          map[string]any{"type": "string", "description": "Optional external deduplication ID."},
					"external_url":         map[string]any{"type": "string", "description": "Optional deep link URL to external item."},
					"course_name":          map[string]any{"type": "string", "description": "Optional course or class label."},
				},
			},
		},
		{
			Name:          "update_task",
			Title:         "Update Task",
			Description:   "Update a task's completion state (pending/completed/canceled), title, notes, schedule date, deadline, repeat schedule/end date, pin state, or source metadata. Completing a repeating task automatically spawns its next pending occurrence (until repeat_end_date if set).",
			Category:      "tasks",
			Idempotent:    true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"task_id"},
				"properties": map[string]any{
					"task_id":              map[string]any{"type": "string", "description": "Task block ID."},
					"title":                map[string]any{"type": "string", "description": "Optional new title."},
					"notes":                map[string]any{"type": "string", "description": "Optional updated notes."},
					"state":                map[string]any{"type": "string", "enum": []string{"pending", "completed", "canceled"}, "description": "New completion state."},
					"schedule_date":        map[string]any{"type": "string", "description": "Optional new schedule date YYYY-MM-DD, 'today', or 'tomorrow'."},
					"deadline_date":        map[string]any{"type": "string", "description": "Optional deadline date/time (RFC3339, YYYY-MM-DD, or 'none' to clear)."},
					"repeat_frequency":     map[string]any{"type": "string", "enum": append([]string{"None"}, supportedRepeatFrequencies...), "description": "Optional repeat frequency ('None' clears repeat)."},
					"repeat_end_date":      map[string]any{"type": "string", "description": "Optional inclusive repeat end date YYYY-MM-DD ('none' clears end date)."},
					"is_pinned":            map[string]any{"type": "boolean", "description": "Pin or unpin this task."},
					"auto_pin_within_days": map[string]any{"type": "integer", "description": "Auto-pin threshold in days before deadline (0 clears)."},
					"source":               map[string]any{"type": "string", "description": "Optional source ('teams' or empty to clear)."},
					"external_id":          map[string]any{"type": "string", "description": "Optional external deduplication ID."},
					"external_url":         map[string]any{"type": "string", "description": "Optional deep link URL."},
					"course_name":          map[string]any{"type": "string", "description": "Optional course/class label."},
				},
			},
		},
		{
			Name:          "delete_task",
			Title:         "Delete Task",
			Description:   "Delete a task (CRDT tombstone) and sync immediately across devices.",
			Category:      "tasks",
			Destructive:   true,
			Idempotent:    true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"task_id"},
				"properties": map[string]any{
					"task_id": map[string]any{"type": "string", "description": "Task block ID to delete."},
				},
			},
		},
		{
			Name:       "list_habits",
			Title:      "List Habit Cards",
			Description: "List daily Habit Cards with their resolved items, completion state, and logged quick note for a given date (default today). Habits do not carry over when skipped.",
			Category:   "tasks",
			ReadOnly:   true,
			Idempotent: true,
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"date":  map[string]any{"type": "string", "description": "Optional date: 'today', 'tomorrow', 'yesterday', or 'YYYY-MM-DD' (default 'today')."},
					"query": map[string]any{"type": "string", "description": "Optional case-insensitive filter on title, items, or notes."},
				},
			},
		},
		{
			Name:          "create_habit",
			Title:         "Create Habit Card",
			Description:   "Create a daily Habit Card supporting Daily, Weekdays (per-day), or calendar-anchored N-Day Cycle rotation. Syncs live to macOS & iOS Tasks timeline.",
			Category:      "tasks",
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"title"},
				"properties": map[string]any{
					"title":             map[string]any{"type": "string", "description": "Habit title (e.g. PM Skincare)."},
					"rotation_mode":     map[string]any{"type": "string", "enum": []string{"Daily", "Weekdays", "Cycle"}, "description": "Rotation mode (default 'Daily')."},
					"daily_content":     map[string]any{"type": "string", "description": "Content/items used when rotation_mode is 'Daily' (or fallback). Newlines separate items."},
					"weekday_entries":   map[string]any{"type": "object", "description": "Map of weekday ('1'=Sunday..'7'=Saturday or 'sun'..'sat') to that day's items when rotation_mode is 'Weekdays'."},
					"cycle_entries":     map[string]any{"type": "array", "items": map[string]any{"type": "string"}, "description": "Ordered Day 1..N content strings when rotation_mode is 'Cycle' (advances by calendar day)."},
					"cycle_anchor_date": map[string]any{"type": "string", "description": "Optional Day 1 anchor date 'YYYY-MM-DD' (default today)."},
				},
			},
		},
		{
			Name:          "update_habit",
			Title:         "Update Habit Card",
			Description:   "Update a Habit Card's title, rotation mode, daily/weekday/cycle items, or cycle anchor date.",
			Category:      "tasks",
			Idempotent:    true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"id"},
				"properties": map[string]any{
					"id":                map[string]any{"type": "string", "description": "Habit Card ID (habit-...)."},
					"title":             map[string]any{"type": "string", "description": "Optional new habit title."},
					"rotation_mode":     map[string]any{"type": "string", "enum": []string{"Daily", "Weekdays", "Cycle"}, "description": "Optional new rotation mode."},
					"daily_content":     map[string]any{"type": "string", "description": "Optional daily content."},
					"weekday_entries":   map[string]any{"type": "object", "description": "Optional weekday map ('1'..'7' or 'sun'..'sat')."},
					"cycle_entries":     map[string]any{"type": "array", "items": map[string]any{"type": "string"}, "description": "Optional N-day cycle entries."},
					"cycle_anchor_date": map[string]any{"type": "string", "description": "Optional Day 1 anchor date 'YYYY-MM-DD'."},
				},
			},
		},
		{
			Name:          "log_habit",
			Title:         "Log Habit Completion & Note",
			Description:   "Mark a Habit Card completed or incomplete for a specific date and optionally attach/update that day's quick note.",
			Category:      "tasks",
			Idempotent:    true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"id"},
				"properties": map[string]any{
					"id":        map[string]any{"type": "string", "description": "Habit Card ID (habit-...)."},
					"date":      map[string]any{"type": "string", "description": "Target date: 'today', 'yesterday', 'tomorrow', or 'YYYY-MM-DD' (default 'today')."},
					"completed": map[string]any{"type": "boolean", "description": "Completion state for that date (default true)."},
					"note":      map[string]any{"type": "string", "description": "Optional quick note for that date's log."},
				},
			},
		},
		{
			Name:          "delete_habit",
			Title:         "Delete Habit Card",
			Description:   "Soft-delete a Habit Card and sync immediately across devices.",
			Category:      "tasks",
			Destructive:   true,
			Idempotent:    true,
			RequiresWrite: true,
			InputSchema: map[string]any{
				"type":     "object",
				"required": []string{"id"},
				"properties": map[string]any{
					"id": map[string]any{"type": "string", "description": "Habit Card ID to delete."},
				},
			},
		},
	}
}

func mcpToolSpecsForPolicy(p accessPolicy) []mcpToolSpec {
	var filtered []mcpToolSpec
	for _, spec := range allMCPToolSpecs() {
		if spec.RequiresWrite && !p.canWrite() {
			continue
		}
		if spec.RequiresDocs && !p.canReadDocuments() {
			continue
		}
		if spec.RequiresPins && !p.canReadPins() {
			continue
		}
		if spec.Category == "tasks" && !p.canReadTasks() {
			continue
		}
		filtered = append(filtered, spec)
	}
	return filtered
}

func mcpToolDefinitionsForPolicy(p accessPolicy) []map[string]any {
	specs := mcpToolSpecsForPolicy(p)
	out := make([]map[string]any, 0, len(specs))
	for _, spec := range specs {
		out = append(out, map[string]any{
			"name":        spec.Name,
			"description": spec.Description,
			"inputSchema": spec.InputSchema,
			"annotations": map[string]any{
				"title":           spec.Title,
				"readOnlyHint":    spec.ReadOnly,
				"destructiveHint": spec.Destructive,
				"idempotentHint":  spec.Idempotent,
				"openWorldHint":   false,
			},
		})
	}
	return out
}

func buildMCPInstructions(p accessPolicy) string {
	connLabel := "OAuth Session (Full Account)"
	permLabel := permReadAndWrite
	scopeLabel := scopeAllDocuments
	if p.Connection != nil {
		connLabel = p.Connection.Name
		permLabel = p.Connection.Permission
		scopeLabel = p.DocumentScope
	}
	return fmt.Sprintf(
		"Rowe Workspace MCP (%s · %s · %s). All writes sync live over SSE to macOS & iOS. "+
			"Call get_workspace_context or read resource rowe://docs/agent-guide before complex edits. "+
			"PIN-locked notes use client-side AES-256-GCM encryption and are unreadable/unwritable here. "+
			"Marking a repeating task completed automatically schedules its next occurrence.",
		connLabel, permLabel, scopeLabel,
	)
}

func mcpResourceDefinitions(p accessPolicy) []map[string]any {
	resources := []map[string]any{
		{
			"uri":         "rowe://docs/agent-guide",
			"name":        "Rowe MCP Agent Guide",
			"description": "Live reference for Rowe MCP tools, Markdown block syntax, repeating task rules, scopes, and encryption boundaries (auto-generated from server schema).",
			"mimeType":    "text/markdown",
		},
		{
			"uri":         "rowe://workspace/overview",
			"name":        "Workspace Overview",
			"description": "Live JSON snapshot of accessible folders, document counts, and today's pending tasks.",
			"mimeType":    "application/json",
		},
	}
	_ = p
	return resources
}

func (h *MCPHandler) buildDynamicAgentGuide(ctx context.Context, p accessPolicy) string {
	var b strings.Builder
	b.WriteString("# Rowe Workspace MCP — Agent Guide\n")
	b.WriteString(fmt.Sprintf("_Schema version `%s` · Today (UTC): `%s`_\n\n", roweAppSchemaVersion, time.Now().UTC().Format("2006-01-02")))

	b.WriteString("## 1. Active Session Scope\n")
	if p.Connection != nil {
		b.WriteString(fmt.Sprintf("- **Connection**: `%s` (`%s`)\n", p.Connection.Name, p.Connection.Kind))
		b.WriteString(fmt.Sprintf("- **Permission**: `%s`\n", p.Connection.Permission))
		b.WriteString(fmt.Sprintf("- **Document Scope**: `%s`\n", p.DocumentScope))
		if p.DocumentScope == scopeSelectedFolders {
			folders, _ := h.store.ListFolders(ctx, p.UserID)
			var allowed []string
			for _, f := range folders {
				if p.SelectedFolderIDs[f.ID] {
					allowed = append(allowed, fmt.Sprintf("`%s` (`%s`)", f.Name, f.ID))
				}
			}
			if len(allowed) > 0 {
				b.WriteString("- **Allowed Folders**: " + strings.Join(allowed, ", ") + "\n")
			} else {
				b.WriteString("- **Allowed Folders**: _(none configured yet)_\n")
			}
		}
	} else {
		b.WriteString("- **Connection**: Authenticated OAuth Session (`Read and Write` · `All Documents`)\n")
	}
	b.WriteString("- **Zero-Knowledge Locked Docs**: Notes locked with a PIN use client-side AES-256-GCM; MCP cannot inspect or edit them.\n")
	b.WriteString("- **Live Sync**: All mutations push immediately via SSE to macOS & iOS.\n\n")

	b.WriteString("## 2. Available Tools\n")
	for _, spec := range mcpToolSpecsForPolicy(p) {
		mode := "write"
		if spec.ReadOnly {
			mode = "read-only"
		} else if spec.Destructive {
			mode = "destructive"
		}
		b.WriteString(fmt.Sprintf("- **`%s`** (%s): %s\n", spec.Name, mode, spec.Description))
	}
	b.WriteString("\n")

	b.WriteString("## 3. Rowe Content & Task Conventions\n")
	b.WriteString("- **Markdown & Media Blocks**: `# Title`, `## Subtitle`, `### Heading`, `- [ ] Pending Task`, `- [x] Done Task`, `- [-] Canceled Task`, `- Bullet`, `> Focus Callout`, `---` Divider, fenced ```` ```lang ```` code blocks, Markdown tables, collections (`objectList`), links, nested subpages/cards (`- [Title](rowe://doc/<id>)`), Photos (`![caption](rowe://image/<id>)`), and Voice Notes (`[Voice Note: title (MM:SS)](rowe://audio/<id>)`).\n")
	b.WriteString("- **Classes**: Use `list_classes`, `create_class`, `update_class`, `append_class_notes`, and `delete_class` to create and manage Class notebooks (including `course_code`, `subtitle`, and card styling). Daily page breaks are only inserted when the previous page already has content — never empty breaks.\n")
	b.WriteString("- **Style/Theme Preservation**: `update_document` updates blocks while keeping the document's existing theme, paper color, font family, and backdrop intact.\n")
	b.WriteString("- **Repeating & Persistent Tasks**: Supported `repeat_frequency` values are `" + strings.Join(supportedRepeatFrequencies, "`, `") + "`. Setting `state: \"completed\"` keeps the completed row on its day and automatically creates the next pending occurrence (stopping after `repeat_end_date` if set, while keeping `deadline_date` fixed).\n")
	b.WriteString("- **Pinned & Teams Tasks**: Tasks with `is_pinned: true` (or within `auto_pin_within_days` of `deadline_date`, e.g. 3 days) appear at the top of the task list directly below Habits with a translucent accent highlight (Teams purple when `source: \"teams\"`, app accent for user-pinned tasks).\n")
	b.WriteString("- **Habit Cards**: Use `list_habits`, `create_habit`, `update_habit`, `log_habit`, and `delete_habit` for daily repeating routines with rotating daily data (`Daily`, `Weekdays`, or calendar-anchored `Cycle`). Skipped habits never carry over to the next day; each day stores its own completion flag and optional quick note.\n")
	b.WriteString("- **Workflow**: Prefer `search_documents` or `list_documents` / `list_tasks(date: \"today\")` first rather than modifying docs blindly.\n")
	return b.String()
}

func (h *MCPHandler) buildWorkspaceOverviewJSON(ctx context.Context, p accessPolicy) string {
	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return `{"error":"could not load workspace"}`
	}
	folders, _ := h.store.ListFolders(ctx, p.UserID)

	accessibleFolders := make([]model.SyncFolder, 0, len(folders))
	if p.canReadDocuments() {
		for _, f := range folders {
			if p.canAccessFolder(f.ID) {
				accessibleFolders = append(accessibleFolders, f)
			}
		}
	}

	todayKey := time.Now().UTC().Format("2006-01-02")
	docCount, classCount, pinCount, habitCount, lockedCount, pendingTasksTotal, todayPending := 0, 0, 0, 0, 0, 0, 0
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed {
			continue
		}
		if strings.HasPrefix(d.ID, taskDayDocPrefix) {
			if p.canAccessTaskContainer(d) {
				for _, blk := range decodeRoweBlocks(d.PayloadJSON) {
					if blk.DeletedAt == nil && (blk.ListStyle == "todo" || blk.Task != nil) {
						st := 0
						if blk.Task != nil {
							st = blk.Task.State
						}
						if st == 0 {
							pendingTasksTotal++
							day := strings.TrimPrefix(d.ID, taskDayDocPrefix)
							if day == todayKey {
								todayPending++
							}
						}
					}
				}
			}
			continue
		}
		if isPinboardDocument(d) {
			if p.canReadPins() {
				pinCount++
			}
			continue
		}
		if isHabitCardDocument(d) {
			if p.canReadTasks() {
				habitCount++
			}
			continue
		}
		if p.canAccessDocument(d) {
			docCount++
			if decodeClassMetadata(d.PayloadJSON).IsClassDocument {
				classCount++
			}
			if d.IsLocked {
				lockedCount++
			}
		}
	}

	out := map[string]any{
		"serverDateUTC":       todayKey,
		"permission":          permLabelForPolicy(p),
		"documentScope":       p.DocumentScope,
		"accessibleDocs":      docCount,
		"accessibleClasses":   classCount,
		"accessiblePins":      pinCount,
		"accessibleHabits":    habitCount,
		"lockedDocsSkipped":   lockedCount,
		"accessibleFolders":   accessibleFolders,
		"pendingTasksTotal":   pendingTasksTotal,
		"pendingTasksToday":   todayPending,
		"repeatFrequencies":   supportedRepeatFrequencies,
		"schemaVersion":       roweAppSchemaVersion,
	}
	b, _ := json.MarshalIndent(out, "", "  ")
	return string(b)
}

func permLabelForPolicy(p accessPolicy) string {
	if p.ReadOnly {
		return permReadOnly
	}
	return permReadAndWrite
}
