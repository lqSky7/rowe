package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"sort"
	"strings"
	"time"

	"rowe-server/internal/config"
	"rowe-server/internal/crypto"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

const taskDayDocPrefix = "tasks-day-"

// MCPHandler implements the Model Context Protocol (MCP) Streamable HTTP transport
// directly on RoweServer so remote AI clients (ChatGPT Web, Claude Web, Cursor, etc.)
// can read and manage the authenticated user's unlocked documents and tasks with
// real-time SSE sync to macOS and iOS.
type MCPHandler struct {
	store store.Store
	hub   *EventHub
	cfg   config.Config
}

func NewMCPHandler(st store.Store, hub *EventHub, cfg config.Config) *MCPHandler {
	return &MCPHandler{store: st, hub: hub, cfg: cfg}
}

type mcpRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      any             `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type mcpResponse struct {
	JSONRPC string    `json:"jsonrpc"`
	ID      any       `json:"id,omitempty"`
	Result  any       `json:"result,omitempty"`
	Error   *mcpError `json:"error,omitempty"`
}

type mcpError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

// Rowe block JSON schema matching RoweCore/Models/Block.swift
type roweTaskMeta struct {
	State        int        `json:"state"`
	ScheduleDate *time.Time `json:"scheduleDate,omitempty"`
	CheckedDate  *time.Time `json:"checkedDate,omitempty"`
	DeadlineDate *time.Time `json:"deadlineDate,omitempty"`
	Notes        string     `json:"notes,omitempty"`
	IsInbox      bool       `json:"isInbox"`
}

type roweBlock struct {
	ID             string        `json:"id"`
	DocumentID     string        `json:"documentId"`
	Kind           string        `json:"kind"`
	Content        string        `json:"content"`
	TextStyle      string        `json:"textStyle"`
	ListStyle      string        `json:"listStyle"`
	IndentLevel    int           `json:"indentLevel"`
	Alignment      string        `json:"alignment"`
	Decoration     string        `json:"decoration"`
	Color          string        `json:"color"`
	CodeLanguage   string        `json:"codeLanguage,omitempty"`
	Task           *roweTaskMeta `json:"task,omitempty"`
	UpdatedAt      time.Time     `json:"updatedAt"`
	DeletedAt      *time.Time    `json:"deletedAt,omitempty"`
	SortOrder      *float64      `json:"sortOrder,omitempty"`
}

func (h *MCPHandler) authenticate(w http.ResponseWriter, r *http.Request) (string, bool) {
	authHeader := r.Header.Get("Authorization")
	if !strings.HasPrefix(authHeader, "Bearer ") {
		origin := requestOrigin(r)
		w.Header().Set("WWW-Authenticate", fmt.Sprintf(`Bearer resource_metadata="%s/.well-known/oauth-protected-resource"`, origin))
		writeError(w, http.StatusUnauthorized, "missing Bearer token")
		return "", false
	}
	token := strings.TrimSpace(strings.TrimPrefix(authHeader, "Bearer "))
	claims, err := crypto.VerifyJWT(h.cfg.JWTSecret, token)
	if err != nil {
		origin := requestOrigin(r)
		w.Header().Set("WWW-Authenticate", fmt.Sprintf(`Bearer error="invalid_token", resource_metadata="%s/.well-known/oauth-protected-resource"`, origin))
		writeError(w, http.StatusUnauthorized, "invalid or expired token")
		return "", false
	}
	return claims.Subject, true
}

// Handle serves POST/GET/DELETE /mcp (MCP Streamable HTTP).
func (h *MCPHandler) Handle(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodOptions {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	userID, ok := h.authenticate(w, r)
	if !ok {
		return
	}

	switch r.Method {
	case http.MethodDelete:
		w.WriteHeader(http.StatusNoContent)
		return
	case http.MethodGet:
		// Streamable HTTP optional GET SSE endpoint for server-initiated notifications
		flusher, ok := w.(http.Flusher)
		if !ok {
			writeError(w, http.StatusMethodNotAllowed, "streaming unsupported")
			return
		}
		rc := http.NewResponseController(w)
		_ = rc.SetWriteDeadline(time.Time{})
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-cache, no-transform")
		w.Header().Set("X-Accel-Buffering", "no")
		w.WriteHeader(http.StatusOK)
		_, _ = fmt.Fprint(w, ": mcp-connected\n\n")
		flusher.Flush()
		ticker := time.NewTicker(15 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-r.Context().Done():
				return
			case <-ticker.C:
				if _, err := fmt.Fprint(w, ": ping\n\n"); err != nil {
					return
				}
				flusher.Flush()
			}
		}
	case http.MethodPost:
		var req mcpRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4*1024*1024)).Decode(&req); err != nil {
			writeJSON(w, http.StatusBadRequest, mcpResponse{
				JSONRPC: "2.0",
				Error:   &mcpError{Code: -32700, Message: "parse error"},
			})
			return
		}
		h.dispatchRPC(w, r, userID, req)
	default:
		w.WriteHeader(http.StatusMethodNotAllowed)
	}
}

func (h *MCPHandler) dispatchRPC(w http.ResponseWriter, r *http.Request, userID string, req mcpRequest) {
	sessionID := r.Header.Get("Mcp-Session-Id")
	if sessionID == "" {
		sessionID = crypto.NewID()
	}
	w.Header().Set("Mcp-Session-Id", sessionID)

	switch req.Method {
	case "initialize":
		writeJSON(w, http.StatusOK, mcpResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"protocolVersion": "2025-03-26",
				"capabilities": map[string]any{
					"tools": map[string]any{"listChanged": false},
				},
				"serverInfo": map[string]any{
					"name":    "Rowe Workspace",
					"version": "1.0.0",
				},
			},
		})
	case "notifications/initialized":
		w.WriteHeader(http.StatusAccepted)
	case "ping":
		writeJSON(w, http.StatusOK, mcpResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result:  map[string]any{},
		})
	case "tools/list":
		writeJSON(w, http.StatusOK, mcpResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"tools": mcpToolDefinitions(),
			},
		})
	case "tools/call":
		var callParams struct {
			Name      string          `json:"name"`
			Arguments json.RawMessage `json:"arguments"`
		}
		if err := json.Unmarshal(req.Params, &callParams); err != nil {
			writeJSON(w, http.StatusOK, mcpResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Error:   &mcpError{Code: -32602, Message: "invalid tools/call params"},
			})
			return
		}
		text, isErr := h.executeTool(r.Context(), userID, callParams.Name, callParams.Arguments)
		writeJSON(w, http.StatusOK, mcpResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"content": []map[string]any{
					{"type": "text", "text": text},
				},
				"isError": isErr,
			},
		})
	default:
		writeJSON(w, http.StatusOK, mcpResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Error:   &mcpError{Code: -32601, Message: "method not found: " + req.Method},
		})
	}
}

func mcpToolDefinitions() []map[string]any {
	return []map[string]any{
		{
			"name":        "list_documents",
			"description": "List all non-trashed notes/documents in the user's Rowe workspace (excluding hidden daily task containers).",
			"inputSchema": map[string]any{
				"type": "object",
				"properties": map[string]any{
					"include_trashed": map[string]any{"type": "boolean", "description": "Include trashed documents (default false)."},
				},
			},
		},
		{
			"name":        "read_document",
			"description": "Read the full Markdown content of an unlocked Rowe document by document_id or title.",
			"inputSchema": map[string]any{
				"type": "object",
				"properties": map[string]any{
					"document_id": map[string]any{"type": "string", "description": "Document ID to read."},
					"title":       map[string]any{"type": "string", "description": "Case-insensitive title lookup if document_id is omitted."},
				},
			},
		},
		{
			"name":        "search_documents",
			"description": "Search across all unlocked Rowe documents and tasks by keyword.",
			"inputSchema": map[string]any{
				"type":     "object",
				"required": []string{"query"},
				"properties": map[string]any{
					"query": map[string]any{"type": "string", "description": "Search keyword or phrase."},
				},
			},
		},
		{
			"name":        "create_document",
			"description": "Create a new Rowe document from a title and Markdown body. Syncs immediately to macOS and iOS.",
			"inputSchema": map[string]any{
				"type":     "object",
				"required": []string{"title"},
				"properties": map[string]any{
					"title":    map[string]any{"type": "string", "description": "Document title."},
					"markdown": map[string]any{"type": "string", "description": "Markdown body content."},
				},
			},
		},
		{
			"name":        "update_document",
			"description": "Update an unlocked Rowe document's title and/or append or replace its Markdown content.",
			"inputSchema": map[string]any{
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
			"name":        "delete_document",
			"description": "Move a Rowe document to Trash.",
			"inputSchema": map[string]any{
				"type":     "object",
				"required": []string{"document_id"},
				"properties": map[string]any{
					"document_id": map[string]any{"type": "string", "description": "ID of the document to trash."},
				},
			},
		},
		{
			"name":        "list_tasks",
			"description": "List tasks in the user's Rowe account. Filter by date (YYYY-MM-DD, 'today', 'tomorrow') or list all tasks.",
			"inputSchema": map[string]any{
				"type": "object",
				"properties": map[string]any{
					"date":              map[string]any{"type": "string", "description": "Optional date filter: YYYY-MM-DD, 'today', or 'tomorrow'."},
					"include_completed": map[string]any{"type": "boolean", "description": "Include completed/canceled tasks (default true)."},
				},
			},
		},
		{
			"name":        "create_task",
			"description": "Create a new task in Rowe on a given day (defaults to today) and sync immediately to macOS and iOS.",
			"inputSchema": map[string]any{
				"type":     "object",
				"required": []string{"title"},
				"properties": map[string]any{
					"title": map[string]any{"type": "string", "description": "Task title."},
					"date":  map[string]any{"type": "string", "description": "Schedule date YYYY-MM-DD, 'today', or 'tomorrow' (default today)."},
					"notes": map[string]any{"type": "string", "description": "Optional task notes."},
				},
			},
		},
		{
			"name":        "update_task",
			"description": "Update a task's completion state (pending/completed/canceled), title, or schedule date (YYYY-MM-DD).",
			"inputSchema": map[string]any{
				"type":     "object",
				"required": []string{"task_id"},
				"properties": map[string]any{
					"task_id":       map[string]any{"type": "string", "description": "Task block ID."},
					"title":         map[string]any{"type": "string", "description": "Optional new title."},
					"state":         map[string]any{"type": "string", "enum": []string{"pending", "completed", "canceled"}, "description": "New completion state."},
					"schedule_date": map[string]any{"type": "string", "description": "Optional new schedule date YYYY-MM-DD."},
				},
			},
		},
		{
			"name":        "delete_task",
			"description": "Delete a task (CRDT tombstone) and sync immediately across devices.",
			"inputSchema": map[string]any{
				"type":     "object",
				"required": []string{"task_id"},
				"properties": map[string]any{
					"task_id": map[string]any{"type": "string", "description": "Task block ID to delete."},
				},
			},
		},
	}
}

func (h *MCPHandler) executeTool(ctx context.Context, userID, name string, rawArgs json.RawMessage) (string, bool) {
	switch name {
	case "list_documents":
		return h.toolListDocuments(ctx, userID, rawArgs)
	case "read_document":
		return h.toolReadDocument(ctx, userID, rawArgs)
	case "search_documents":
		return h.toolSearchDocuments(ctx, userID, rawArgs)
	case "create_document":
		return h.toolCreateDocument(ctx, userID, rawArgs)
	case "update_document":
		return h.toolUpdateDocument(ctx, userID, rawArgs)
	case "delete_document":
		return h.toolDeleteDocument(ctx, userID, rawArgs)
	case "list_tasks":
		return h.toolListTasks(ctx, userID, rawArgs)
	case "create_task":
		return h.toolCreateTask(ctx, userID, rawArgs)
	case "update_task":
		return h.toolUpdateTask(ctx, userID, rawArgs)
	case "delete_task":
		return h.toolDeleteTask(ctx, userID, rawArgs)
	default:
		return "unknown tool: " + name, true
	}
}

// MARK: - Document Tools

func (h *MCPHandler) toolListDocuments(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		IncludeTrashed bool `json:"include_trashed"`
	}
	_ = json.Unmarshal(rawArgs, &args)

	docs, err := h.store.ListDocumentsSince(ctx, userID, time.Time{})
	if err != nil {
		return "failed to list documents: " + err.Error(), true
	}
	type docSummary struct {
		ID        string `json:"id"`
		Title     string `json:"title"`
		IsLocked  bool   `json:"isLocked"`
		IsStarred bool   `json:"isStarred"`
		IsTrashed bool   `json:"isTrashed"`
		UpdatedAt string `json:"updatedAt"`
	}
	var out []docSummary
	for _, d := range docs {
		if d.DeletedAt != nil || strings.HasPrefix(d.ID, taskDayDocPrefix) {
			continue
		}
		if d.IsTrashed && !args.IncludeTrashed {
			continue
		}
		title := d.Title
		if strings.TrimSpace(title) == "" {
			title = "Untitled"
		}
		out = append(out, docSummary{
			ID:        d.ID,
			Title:     title,
			IsLocked:  d.IsLocked,
			IsStarred: d.IsStarred,
			IsTrashed: d.IsTrashed,
			UpdatedAt: d.UpdatedAt.UTC().Format(time.RFC3339),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].UpdatedAt > out[j].UpdatedAt })
	b, _ := json.MarshalIndent(map[string]any{"count": len(out), "documents": out}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolReadDocument(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		DocumentID string `json:"document_id"`
		Title      string `json:"title"`
	}
	_ = json.Unmarshal(rawArgs, &args)

	var doc *model.SyncDocument
	if args.DocumentID != "" {
		d, err := h.store.GetDocument(ctx, userID, args.DocumentID)
		if err != nil {
			if errors.Is(err, store.ErrNotFound) {
				return "document not found", true
			}
			return "failed to load document: " + err.Error(), true
		}
		doc = d
	} else if args.Title != "" {
		docs, err := h.store.ListDocumentsSince(ctx, userID, time.Time{})
		if err != nil {
			return "failed to search documents: " + err.Error(), true
		}
		needle := strings.ToLower(strings.TrimSpace(args.Title))
		for i := range docs {
			d := &docs[i]
			if d.DeletedAt != nil || d.IsTrashed || strings.HasPrefix(d.ID, taskDayDocPrefix) {
				continue
			}
			if strings.ToLower(strings.TrimSpace(d.Title)) == needle || strings.Contains(strings.ToLower(d.Title), needle) {
				doc = d
				break
			}
		}
	}
	if doc == nil {
		return "document not found (provide document_id or title)", true
	}
	if doc.IsLocked {
		return fmt.Sprintf("Document '%s' (%s) is PIN-locked with zero-knowledge encryption and cannot be read by MCP.", doc.Title, doc.ID), true
	}
	blocks := decodeRoweBlocks(doc.PayloadJSON)
	md := renderBlocksToMarkdown(doc.Title, blocks)
	b, _ := json.MarshalIndent(map[string]any{
		"id":        doc.ID,
		"title":     doc.Title,
		"updatedAt": doc.UpdatedAt.UTC().Format(time.RFC3339),
		"markdown":  md,
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolSearchDocuments(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		Query string `json:"query"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	q := strings.ToLower(strings.TrimSpace(args.Query))
	if q == "" {
		return "query is required", true
	}
	docs, err := h.store.ListDocumentsSince(ctx, userID, time.Time{})
	if err != nil {
		return "search failed: " + err.Error(), true
	}
	type hit struct {
		Type       string `json:"type"`
		DocumentID string `json:"documentId"`
		Title      string `json:"title"`
		Snippet    string `json:"snippet"`
	}
	var hits []hit
	for _, d := range docs {
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked {
			continue
		}
		isTaskDay := strings.HasPrefix(d.ID, taskDayDocPrefix)
		blocks := decodeRoweBlocks(d.PayloadJSON)
		if !isTaskDay && strings.Contains(strings.ToLower(d.Title), q) {
			hits = append(hits, hit{Type: "document", DocumentID: d.ID, Title: d.Title, Snippet: d.Title})
			continue
		}
		for _, blk := range blocks {
			if blk.DeletedAt != nil {
				continue
			}
			if strings.Contains(strings.ToLower(blk.Content), q) {
				kind := "document"
				if isTaskDay || blk.ListStyle == "todo" || blk.Task != nil {
					kind = "task"
				}
				hits = append(hits, hit{
					Type:       kind,
					DocumentID: d.ID,
					Title:      d.Title,
					Snippet:    blk.Content,
				})
				if !isTaskDay {
					break
				}
			}
		}
	}
	b, _ := json.MarshalIndent(map[string]any{"query": args.Query, "count": len(hits), "hits": hits}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolCreateDocument(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		Title    string `json:"title"`
		Markdown string `json:"markdown"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.Title) == "" {
		return "title is required", true
	}
	docID := crypto.NewID()
	blocks := parseMarkdownToRoweBlocks(docID, args.Markdown)
	payloadBytes, _ := json.Marshal(blocks)
	now := time.Now().UTC()
	doc := &model.SyncDocument{
		ID:          docID,
		UserID:      userID,
		SpaceID:     "default-space",
		Title:       strings.TrimSpace(args.Title),
		IsLocked:    false,
		PayloadJSON: string(payloadBytes),
		UpdatedAt:   now,
	}
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to create document: " + err.Error(), true
	}
	h.publishDocEvent(userID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":         true,
		"documentId": saved.ID,
		"title":      saved.Title,
		"blockCount": len(blocks),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolUpdateDocument(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		DocumentID string `json:"document_id"`
		Title      string `json:"title"`
		Markdown   string `json:"markdown"`
		Mode       string `json:"mode"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.DocumentID == "" {
		return "document_id is required", true
	}
	doc, err := h.store.GetDocument(ctx, userID, args.DocumentID)
	if err != nil {
		return "document not found", true
	}
	if doc.IsLocked {
		return "cannot update PIN-locked document via MCP", true
	}
	if strings.TrimSpace(args.Title) != "" {
		doc.Title = strings.TrimSpace(args.Title)
	}
	if args.Markdown != "" {
		newBlocks := parseMarkdownToRoweBlocks(doc.ID, args.Markdown)
		if strings.ToLower(args.Mode) == "replace" {
			payloadBytes, _ := json.Marshal(newBlocks)
			doc.PayloadJSON = string(payloadBytes)
		} else {
			existing := decodeRoweBlocks(doc.PayloadJSON)
			merged := append(existing, newBlocks...)
			payloadBytes, _ := json.Marshal(merged)
			doc.PayloadJSON = string(payloadBytes)
		}
	}
	doc.UserID = userID
	doc.UpdatedAt = time.Now().UTC()
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to update document: " + err.Error(), true
	}
	h.publishDocEvent(userID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":         true,
		"documentId": saved.ID,
		"title":      saved.Title,
		"updatedAt":  saved.UpdatedAt.UTC().Format(time.RFC3339),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolDeleteDocument(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		DocumentID string `json:"document_id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.DocumentID == "" {
		return "document_id is required", true
	}
	doc, err := h.store.GetDocument(ctx, userID, args.DocumentID)
	if err != nil {
		return "document not found", true
	}
	doc.IsTrashed = true
	doc.UserID = userID
	doc.UpdatedAt = time.Now().UTC()
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to trash document: " + err.Error(), true
	}
	h.publishDocEvent(userID, doc.ID)
	return fmt.Sprintf(`{"ok":true,"documentId":"%s","trashed":true}`, doc.ID), false
}

// MARK: - Task Tools

func resolveDateKey(raw string) (string, time.Time) {
	now := time.Now().UTC()
	clean := strings.ToLower(strings.TrimSpace(raw))
	switch clean {
	case "", "today":
		d := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
		return d.Format("2006-01-02"), d
	case "tomorrow":
		t := now.AddDate(0, 0, 1)
		d := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
		return d.Format("2006-01-02"), d
	case "yesterday":
		t := now.AddDate(0, 0, -1)
		d := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
		return d.Format("2006-01-02"), d
	default:
		if parsed, err := time.Parse("2006-01-02", clean); err == nil {
			d := time.Date(parsed.Year(), parsed.Month(), parsed.Day(), 0, 0, 0, 0, time.UTC)
			return d.Format("2006-01-02"), d
		}
		d := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
		return d.Format("2006-01-02"), d
	}
}

func taskStateName(state int) string {
	switch state {
	case 1:
		return "completed"
	case 2:
		return "canceled"
	default:
		return "pending"
	}
}

func (h *MCPHandler) toolListTasks(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		Date             string `json:"date"`
		IncludeCompleted *bool  `json:"include_completed"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	includeDone := true
	if args.IncludeCompleted != nil {
		includeDone = *args.IncludeCompleted
	}
	filterDate := ""
	if strings.TrimSpace(args.Date) != "" {
		filterDate, _ = resolveDateKey(args.Date)
	}

	docs, err := h.store.ListDocumentsSince(ctx, userID, time.Time{})
	if err != nil {
		return "failed to list tasks: " + err.Error(), true
	}

	type taskOut struct {
		ID           string `json:"id"`
		DocumentID   string `json:"documentId"`
		Title        string `json:"title"`
		State        string `json:"state"`
		ScheduleDate string `json:"scheduleDate,omitempty"`
		Notes        string `json:"notes,omitempty"`
	}
	var tasks []taskOut
	for _, d := range docs {
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked {
			continue
		}
		blocks := decodeRoweBlocks(d.PayloadJSON)
		for _, blk := range blocks {
			if blk.DeletedAt != nil || (blk.ListStyle != "todo" && blk.Task == nil) {
				continue
			}
			st := 0
			schedStr := ""
			notes := ""
			if blk.Task != nil {
				st = blk.Task.State
				notes = blk.Task.Notes
				if blk.Task.ScheduleDate != nil {
					schedStr = blk.Task.ScheduleDate.UTC().Format("2006-01-02")
				}
			}
			if schedStr == "" && strings.HasPrefix(d.ID, taskDayDocPrefix) {
				schedStr = strings.TrimPrefix(d.ID, taskDayDocPrefix)
			}
			if !includeDone && st != 0 {
				continue
			}
			if filterDate != "" && schedStr != filterDate {
				continue
			}
			tasks = append(tasks, taskOut{
				ID:           blk.ID,
				DocumentID:   d.ID,
				Title:        blk.Content,
				State:        taskStateName(st),
				ScheduleDate: schedStr,
				Notes:        notes,
			})
		}
	}
	b, _ := json.MarshalIndent(map[string]any{"count": len(tasks), "tasks": tasks}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolCreateTask(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		Title string `json:"title"`
		Date  string `json:"date"`
		Notes string `json:"notes"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.Title) == "" {
		return "title is required", true
	}
	dateKey, dayStart := resolveDateKey(args.Date)
	docID := taskDayDocPrefix + dateKey
	now := time.Now().UTC()

	doc, err := h.store.GetDocument(ctx, userID, docID)
	var blocks []roweBlock
	if err == nil && doc != nil {
		blocks = decodeRoweBlocks(doc.PayloadJSON)
	} else {
		doc = &model.SyncDocument{
			ID:      docID,
			UserID:  userID,
			SpaceID: "default-space",
			Title:   "Tasks · " + dayStart.Format("Jan 2, 2006"),
		}
	}

	maxOrder := float64(now.UnixNano()) / 1e9
	for _, b := range blocks {
		if b.SortOrder != nil && *b.SortOrder >= maxOrder {
			maxOrder = *b.SortOrder + 1.0
		}
	}
	newBlock := roweBlock{
		ID:         crypto.NewID(),
		DocumentID: docID,
		Kind:       "text",
		Content:    strings.TrimSpace(args.Title),
		TextStyle:  "body",
		ListStyle:  "todo",
		Alignment:  "leading",
		Decoration: "none",
		Color:      "Default",
		Task: &roweTaskMeta{
			State:        0,
			ScheduleDate: &dayStart,
			Notes:        args.Notes,
			IsInbox:      true,
		},
		UpdatedAt: now,
		SortOrder: &maxOrder,
	}
	blocks = append(blocks, newBlock)
	payloadBytes, _ := json.Marshal(blocks)
	doc.UserID = userID
	doc.IsTrashed = false
	doc.PayloadJSON = string(payloadBytes)
	doc.UpdatedAt = now
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to create task: " + err.Error(), true
	}
	h.publishDocEvent(userID, docID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":           true,
		"taskId":       newBlock.ID,
		"documentId":   docID,
		"title":        newBlock.Content,
		"scheduleDate": dateKey,
		"state":        "pending",
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolUpdateTask(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		TaskID       string `json:"task_id"`
		Title        string `json:"title"`
		State        string `json:"state"`
		ScheduleDate string `json:"schedule_date"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.TaskID == "" {
		return "task_id is required", true
	}
	docs, err := h.store.ListDocumentsSince(ctx, userID, time.Time{})
	if err != nil {
		return "failed to load tasks: " + err.Error(), true
	}
	now := time.Now().UTC()
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked {
			continue
		}
		blocks := decodeRoweBlocks(d.PayloadJSON)
		for bi := range blocks {
			if blocks[bi].ID != args.TaskID || blocks[bi].DeletedAt != nil {
				continue
			}
			if strings.TrimSpace(args.Title) != "" {
				blocks[bi].Content = strings.TrimSpace(args.Title)
			}
			if blocks[bi].Task == nil {
				blocks[bi].Task = &roweTaskMeta{IsInbox: strings.HasPrefix(d.ID, taskDayDocPrefix)}
			}
			switch strings.ToLower(strings.TrimSpace(args.State)) {
			case "pending":
				blocks[bi].Task.State = 0
				blocks[bi].Task.CheckedDate = nil
			case "completed":
				blocks[bi].Task.State = 1
				blocks[bi].Task.CheckedDate = &now
			case "canceled":
				blocks[bi].Task.State = 2
				blocks[bi].Task.CheckedDate = &now
			}
			blocks[bi].UpdatedAt = now

			// Handle cross-day reschedule if requested
			if strings.TrimSpace(args.ScheduleDate) != "" && strings.HasPrefix(d.ID, taskDayDocPrefix) {
				newKey, newDay := resolveDateKey(args.ScheduleDate)
				targetDocID := taskDayDocPrefix + newKey
				blocks[bi].Task.ScheduleDate = &newDay
				if targetDocID != d.ID {
					moved := blocks[bi]
					moved.DocumentID = targetDocID
					blocks[bi].DeletedAt = &now
					blocks[bi].UpdatedAt = now
					oldPayload, _ := json.Marshal(blocks)
					d.UserID = userID
					d.PayloadJSON = string(oldPayload)
					d.UpdatedAt = now
					_, _ = h.store.UpsertDocument(ctx, d)

					targetDoc, tErr := h.store.GetDocument(ctx, userID, targetDocID)
					var targetBlocks []roweBlock
					if tErr == nil && targetDoc != nil {
						targetBlocks = decodeRoweBlocks(targetDoc.PayloadJSON)
					} else {
						targetDoc = &model.SyncDocument{
							ID:      targetDocID,
							UserID:  userID,
							SpaceID: "default-space",
							Title:   "Tasks · " + newDay.Format("Jan 2, 2006"),
						}
					}
					targetBlocks = append(targetBlocks, moved)
					newPayload, _ := json.Marshal(targetBlocks)
					targetDoc.UserID = userID
					targetDoc.PayloadJSON = string(newPayload)
					targetDoc.UpdatedAt = now
					_, _ = h.store.UpsertDocument(ctx, targetDoc)
					h.publishDocEvent(userID, targetDocID)
					return fmt.Sprintf(`{"ok":true,"taskId":"%s","movedTo":"%s","state":"%s"}`, moved.ID, newKey, taskStateName(moved.Task.State)), false
				}
			}

			payloadBytes, _ := json.Marshal(blocks)
			d.UserID = userID
			d.PayloadJSON = string(payloadBytes)
			d.UpdatedAt = now
			if _, err := h.store.UpsertDocument(ctx, d); err != nil {
				return "failed to save task: " + err.Error(), true
			}
			h.publishDocEvent(userID, d.ID)
			return fmt.Sprintf(`{"ok":true,"taskId":"%s","title":%q,"state":"%s"}`, blocks[bi].ID, blocks[bi].Content, taskStateName(blocks[bi].Task.State)), false
		}
	}
	return "task not found", true
}

func (h *MCPHandler) toolDeleteTask(ctx context.Context, userID string, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		TaskID string `json:"task_id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.TaskID == "" {
		return "task_id is required", true
	}
	docs, err := h.store.ListDocumentsSince(ctx, userID, time.Time{})
	if err != nil {
		return "failed to load tasks: " + err.Error(), true
	}
	now := time.Now().UTC()
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked {
			continue
		}
		blocks := decodeRoweBlocks(d.PayloadJSON)
		for bi := range blocks {
			if blocks[bi].ID == args.TaskID && blocks[bi].DeletedAt == nil {
				blocks[bi].DeletedAt = &now
				blocks[bi].UpdatedAt = now
				payloadBytes, _ := json.Marshal(blocks)
				d.UserID = userID
				d.PayloadJSON = string(payloadBytes)
				d.UpdatedAt = now
				if _, err := h.store.UpsertDocument(ctx, d); err != nil {
					return "failed to delete task: " + err.Error(), true
				}
				h.publishDocEvent(userID, d.ID)
				return fmt.Sprintf(`{"ok":true,"taskId":"%s","deleted":true}`, args.TaskID), false
			}
		}
	}
	return "task not found", true
}

func (h *MCPHandler) publishDocEvent(userID, docID string) {
	if h.hub == nil {
		return
	}
	h.hub.Publish(userID, SyncEvent{
		Type:           "doc.updated",
		DocID:          docID,
		OriginDeviceID: "mcp-server",
		ServerTime:     time.Now().UTC().UnixMilli(),
	})
}

// MARK: - Minimal Markdown <-> Rowe Block Helpers

func decodeRoweBlocks(payloadJSON string) []roweBlock {
	if strings.TrimSpace(payloadJSON) == "" {
		return nil
	}
	var blocks []roweBlock
	_ = json.Unmarshal([]byte(payloadJSON), &blocks)
	return blocks
}

func renderBlocksToMarkdown(title string, blocks []roweBlock) string {
	var b strings.Builder
	if strings.TrimSpace(title) != "" {
		b.WriteString("# ")
		b.WriteString(title)
		b.WriteString("\n\n")
	}
	for _, blk := range blocks {
		if blk.DeletedAt != nil {
			continue
		}
		indent := strings.Repeat("  ", blk.IndentLevel)
		switch blk.Kind {
		case "line":
			b.WriteString("---\n\n")
		case "code":
			b.WriteString("```")
			b.WriteString(blk.CodeLanguage)
			b.WriteString("\n")
			b.WriteString(blk.Content)
			b.WriteString("\n```\n\n")
		default:
			prefix := indent
			if blk.ListStyle == "todo" {
				if blk.Task != nil && blk.Task.State == 1 {
					prefix += "- [x] "
				} else if blk.Task != nil && blk.Task.State == 2 {
					prefix += "- [-] "
				} else {
					prefix += "- [ ] "
				}
			} else if blk.ListStyle == "bullet" {
				prefix += "- "
			} else if blk.ListStyle == "numbered" {
				prefix += "1. "
			} else if blk.Decoration == "focus" {
				prefix += "> "
			} else {
				switch blk.TextStyle {
				case "title":
					prefix += "# "
				case "subtitle":
					prefix += "## "
				case "heading":
					prefix += "### "
				}
			}
			b.WriteString(prefix)
			b.WriteString(blk.Content)
			b.WriteString("\n")
		}
	}
	return strings.TrimSpace(b.String())
}

func parseMarkdownToRoweBlocks(docID, markdown string) []roweBlock {
	now := time.Now().UTC()
	lines := strings.Split(strings.ReplaceAll(markdown, "\r\n", "\n"), "\n")
	var blocks []roweBlock
	i := 0
	for i < len(lines) {
		raw := lines[i]
		trimmed := strings.TrimSpace(raw)
		if trimmed == "" {
			i++
			continue
		}
		if strings.HasPrefix(trimmed, "```") {
			lang := strings.TrimSpace(strings.TrimPrefix(trimmed, "```"))
			var codeLines []string
			i++
			for i < len(lines) {
				if strings.HasPrefix(strings.TrimSpace(lines[i]), "```") {
					i++
					break
				}
				codeLines = append(codeLines, lines[i])
				i++
			}
			blocks = append(blocks, roweBlock{
				ID:           crypto.NewID(),
				DocumentID:   docID,
				Kind:         "code",
				Content:      strings.Join(codeLines, "\n"),
				TextStyle:    "body",
				ListStyle:    "none",
				Alignment:    "leading",
				Decoration:   "none",
				Color:        "Default",
				CodeLanguage: lang,
				UpdatedAt:    now,
			})
			continue
		}
		if trimmed == "---" || trimmed == "***" {
			blocks = append(blocks, roweBlock{
				ID:         crypto.NewID(),
				DocumentID: docID,
				Kind:       "line",
				Content:    "---",
				TextStyle:  "body",
				ListStyle:  "none",
				Alignment:  "leading",
				Decoration: "none",
				Color:      "Default",
				UpdatedAt:  now,
			})
			i++
			continue
		}
		blk := roweBlock{
			ID:         crypto.NewID(),
			DocumentID: docID,
			Kind:       "text",
			TextStyle:  "body",
			ListStyle:  "none",
			Alignment:  "leading",
			Decoration: "none",
			Color:      "Default",
			UpdatedAt:  now,
		}
		switch {
		case strings.HasPrefix(trimmed, "### "):
			blk.TextStyle = "heading"
			blk.Content = strings.TrimPrefix(trimmed, "### ")
		case strings.HasPrefix(trimmed, "## "):
			blk.TextStyle = "subtitle"
			blk.Content = strings.TrimPrefix(trimmed, "## ")
		case strings.HasPrefix(trimmed, "# "):
			blk.TextStyle = "title"
			blk.Content = strings.TrimPrefix(trimmed, "# ")
		case strings.HasPrefix(trimmed, "- [x] ") || strings.HasPrefix(trimmed, "- [X] "):
			blk.ListStyle = "todo"
			blk.Content = trimmed[6:]
			blk.Task = &roweTaskMeta{State: 1, CheckedDate: &now}
		case strings.HasPrefix(trimmed, "- [ ] "):
			blk.ListStyle = "todo"
			blk.Content = trimmed[6:]
			blk.Task = &roweTaskMeta{State: 0}
		case strings.HasPrefix(trimmed, "- ") || strings.HasPrefix(trimmed, "* "):
			blk.ListStyle = "bullet"
			blk.Content = trimmed[2:]
		case strings.HasPrefix(trimmed, "> "):
			blk.Decoration = "focus"
			blk.Content = strings.TrimPrefix(trimmed, "> ")
		default:
			blk.Content = trimmed
		}
		blocks = append(blocks, blk)
		i++
	}
	if len(blocks) == 0 {
		blocks = append(blocks, roweBlock{
			ID:         crypto.NewID(),
			DocumentID: docID,
			Kind:       "text",
			Content:    "",
			TextStyle:  "body",
			ListStyle:  "none",
			Alignment:  "leading",
			Decoration: "none",
			Color:      "Default",
			UpdatedAt:  now,
		})
	}
	return blocks
}
