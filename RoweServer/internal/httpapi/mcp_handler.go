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

const (
	taskDayDocPrefix = "tasks-day-"
	pinDocPrefix     = "pin-"
	habitDocPrefix   = "habit-"
)

// MCPHandler implements the Model Context Protocol (MCP 2025-03-26) Streamable HTTP transport
// directly on RoweServer for both OAuth (/mcp) and account-bound Connection endpoints (/mcp/c/{connKey}).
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

type roweRepeatRule struct {
	Frequency    string     `json:"frequency"`
	WeekdayIndex *int       `json:"weekdayIndex,omitempty"`
	StartDate    *time.Time `json:"startDate,omitempty"`
	EndDate      *time.Time `json:"endDate,omitempty"`
}

// Rowe block JSON schema matching RoweCore/Models/Block.swift
type roweTaskMeta struct {
	State             int             `json:"state"`
	ScheduleDate      *time.Time      `json:"scheduleDate,omitempty"`
	CheckedDate       *time.Time      `json:"checkedDate,omitempty"`
	DeadlineDate      *time.Time      `json:"deadlineDate,omitempty"`
	ReminderDate      *time.Time      `json:"reminderDate,omitempty"`
	RepeatRule        *roweRepeatRule `json:"repeatRule,omitempty"`
	Notes             string          `json:"notes,omitempty"`
	IsInbox           bool            `json:"isInbox"`
	IsPinned          bool            `json:"isPinned,omitempty"`
	AutoPinWithinDays *int            `json:"autoPinWithinDays,omitempty"`
	Source              string          `json:"source,omitempty"`
	ExternalID          string          `json:"externalId,omitempty"`
	ExternalURL         string          `json:"externalURL,omitempty"`
	CourseName          string          `json:"courseName,omitempty"`
	CanceledDate        *string         `json:"canceledDate,omitempty"`
	OriginDocumentTitle string          `json:"originDocumentTitle,omitempty"`
}

type roweTableCell struct {
	RawContent string `json:"rawContent"`
}

type roweTableData struct {
	HasHeaderRow bool              `json:"hasHeaderRow"`
	Cells        [][]roweTableCell `json:"cells"`
}

type roweCollectionColumn struct {
	ID    string `json:"id"`
	Title string `json:"title"`
}

type roweCollectionRow struct {
	Values map[string]string `json:"values"`
}

type roweCollectionData struct {
	Title   string                 `json:"title"`
	Columns []roweCollectionColumn `json:"columns"`
	Rows    []roweCollectionRow    `json:"rows"`
}

type roweHierarchyMeta struct {
	ParentDocumentID string `json:"parentDocumentId,omitempty"`
	ParentBlockID    string `json:"parentBlockId,omitempty"`
}

type roweClassCardStyle struct {
	CourseCode     string `json:"courseCode"`
	Subtitle       string `json:"subtitle"`
	Pattern        string `json:"pattern"`
	Surface        string `json:"surface"`
	ShowSolidBevel bool   `json:"showSolidBevel"`
}

type roweClassMeta struct {
	IsClassDocument      bool                `json:"isClassDocument,omitempty"`
	LastClassPageDateKey string              `json:"lastClassPageDateKey,omitempty"`
	ClassCardStyle       *roweClassCardStyle `json:"classCardStyle,omitempty"`
}

type rowePinAttachment struct {
	ID          string `json:"id"`
	ImageBase64 string `json:"imageBase64,omitempty"`
	Width       int    `json:"width"`
	Height      int    `json:"height"`
	DominantHex string `json:"dominantHex,omitempty"`
}

type rowePinLinkMetadata struct {
	URLString            string     `json:"urlString"`
	Domain               string     `json:"domain"`
	Title                string     `json:"title,omitempty"`
	Summary              string     `json:"summary,omitempty"`
	PreviewImageBase64   string     `json:"previewImageBase64,omitempty"`
	CardType             string     `json:"cardType,omitempty"`
	SiteName             string     `json:"siteName,omitempty"`
	AuthorName           string     `json:"authorName,omitempty"`
	AuthorHandle         string     `json:"authorHandle,omitempty"`
	AuthorVerified       *bool      `json:"authorVerified,omitempty"`
	AuthorAvatarBase64   string     `json:"authorAvatarBase64,omitempty"`
	FaviconBase64        string     `json:"faviconBase64,omitempty"`
	PreviewAspectRatio   *float64   `json:"previewAspectRatio,omitempty"`
	PreviewDominantHex   string     `json:"previewDominantHex,omitempty"`
	MediaCount           *int       `json:"mediaCount,omitempty"`
	IsVideo              *bool      `json:"isVideo,omitempty"`
	VideoDurationSeconds *int       `json:"videoDurationSeconds,omitempty"`
	PublishedAt          *time.Time `json:"publishedAt,omitempty"`
	QuotedAuthor         string     `json:"quotedAuthor,omitempty"`
	QuotedText           string     `json:"quotedText,omitempty"`
	MetricsLabel         string     `json:"metricsLabel,omitempty"`
	PreviewVersion       *int       `json:"previewVersion,omitempty"`
	FetchedAt            *time.Time `json:"fetchedAt,omitempty"`
}

type rowePinMetadata struct {
	Kind              string               `json:"kind"`
	Text              string               `json:"text"`
	Attachments       []rowePinAttachment  `json:"attachments"`
	Link              *rowePinLinkMetadata `json:"link,omitempty"`
	AutoTags          []string             `json:"autoTags"`
	ManualTags        []string             `json:"manualTags"`
	DismissedAutoTags []string             `json:"dismissedAutoTags"`
	ExtractedOCRText  string               `json:"extractedOCRText,omitempty"`
	SortOrder         float64              `json:"sortOrder"`
	CreatedAt         time.Time            `json:"createdAt"`
}

type rowePinEnvelope struct {
	IsPinboardItem bool             `json:"isPinboardItem,omitempty"`
	PinMetadata    *rowePinMetadata `json:"pinMetadata,omitempty"`
}

type roweHabitDayLog struct {
	IsCompleted bool       `json:"isCompleted"`
	CompletedAt *time.Time `json:"completedAt,omitempty"`
	Note        string     `json:"note"`
	UpdatedAt   time.Time  `json:"updatedAt"`
}

type roweHabitMetadata struct {
	Title              string                     `json:"title"`
	RotationMode       string                     `json:"rotationMode"`
	DailyContent       string                     `json:"dailyContent"`
	WeekdayEntries     map[string]string          `json:"weekdayEntries"`
	CycleEntries       []string                   `json:"cycleEntries"`
	CycleAnchorDateKey string                     `json:"cycleAnchorDateKey"`
	Logs               map[string]roweHabitDayLog `json:"logs"`
	SortOrder          float64                    `json:"sortOrder"`
	CreatedAt          time.Time                  `json:"createdAt"`
}

type roweHabitEnvelope struct {
	IsHabitCard   bool               `json:"isHabitCard,omitempty"`
	HabitMetadata *roweHabitMetadata `json:"habitMetadata,omitempty"`
}

type roweBlock struct {
	ID                   string        `json:"id"`
	DocumentID           string        `json:"documentId"`
	Kind                 string        `json:"kind"`
	Content              string        `json:"content"`
	TextStyle            string        `json:"textStyle"`
	ListStyle            string        `json:"listStyle"`
	IndentLevel          int           `json:"indentLevel"`
	Alignment            string        `json:"alignment"`
	Decoration           string        `json:"decoration"`
	Color                string        `json:"color"`
	SeparatorStyle       string              `json:"separatorStyle,omitempty"`
	CodeLanguage         string              `json:"codeLanguage,omitempty"`
	URLString            string              `json:"urlString,omitempty"`
	FileName             string              `json:"fileName,omitempty"`
	ImageBase64          string              `json:"imageBase64,omitempty"`
	AudioBase64          string              `json:"audioBase64,omitempty"`
	AudioDurationSeconds *float64            `json:"audioDurationSeconds,omitempty"`
	Task                 *roweTaskMeta       `json:"task,omitempty"`
	TableData            *roweTableData      `json:"tableData,omitempty"`
	CollectionData       *roweCollectionData `json:"collectionData,omitempty"`
	SubdocumentID        string              `json:"subdocumentId,omitempty"`
	PageCardStyle        json.RawMessage     `json:"pageCardStyle,omitempty"`
	UpdatedAt            time.Time           `json:"updatedAt"`
	DeletedAt            *time.Time    `json:"deletedAt,omitempty"`
	SortOrder            *float64      `json:"sortOrder,omitempty"`
}

func (h *MCPHandler) authenticateOAuth(w http.ResponseWriter, r *http.Request) (string, bool) {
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

// Handle serves POST/GET/DELETE /mcp (OAuth Bearer Streamable HTTP).
func (h *MCPHandler) Handle(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodOptions {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	userID, ok := h.authenticateOAuth(w, r)
	if !ok {
		return
	}
	h.handleWithPolicy(w, r, fullUserPolicy(userID))
}

// HandleConnection serves POST/GET/DELETE /mcp/c/{connKey} (Public secret slug, Token Bearer, or scoped OAuth).
func (h *MCPHandler) HandleConnection(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodOptions {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	policy, ok := resolveExternalConnection(r.Context(), h.store, h.cfg, w, r, r.PathValue("connKey"), connKindMCP)
	if !ok {
		return
	}
	h.handleWithPolicy(w, r, policy)
}

func (h *MCPHandler) handleWithPolicy(w http.ResponseWriter, r *http.Request, policy accessPolicy) {
	switch r.Method {
	case http.MethodDelete:
		w.WriteHeader(http.StatusNoContent)
		return
	case http.MethodGet:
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
		h.dispatchRPC(w, r, policy, req)
	default:
		w.WriteHeader(http.StatusMethodNotAllowed)
	}
}

func (h *MCPHandler) dispatchRPC(w http.ResponseWriter, r *http.Request, policy accessPolicy, req mcpRequest) {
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
					"tools":     map[string]any{"listChanged": false},
					"resources": map[string]any{"subscribe": false, "listChanged": false},
				},
				"serverInfo": map[string]any{
					"name":    "Rowe Workspace",
					"version": "2.0.0",
				},
				"instructions": buildMCPInstructions(policy),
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
				"tools": mcpToolDefinitionsForPolicy(policy),
			},
		})
	case "resources/list":
		writeJSON(w, http.StatusOK, mcpResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"resources": mcpResourceDefinitions(policy),
			},
		})
	case "resources/read":
		var params struct {
			URI string `json:"uri"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil || strings.TrimSpace(params.URI) == "" {
			writeJSON(w, http.StatusOK, mcpResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Error:   &mcpError{Code: -32602, Message: "uri is required"},
			})
			return
		}
		switch params.URI {
		case "rowe://docs/agent-guide":
			writeJSON(w, http.StatusOK, mcpResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Result: map[string]any{
					"contents": []map[string]any{
						{
							"uri":      params.URI,
							"mimeType": "text/markdown",
							"text":     h.buildDynamicAgentGuide(r.Context(), policy),
						},
					},
				},
			})
		case "rowe://workspace/overview":
			writeJSON(w, http.StatusOK, mcpResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Result: map[string]any{
					"contents": []map[string]any{
						{
							"uri":      params.URI,
							"mimeType": "application/json",
							"text":     h.buildWorkspaceOverviewJSON(r.Context(), policy),
						},
					},
				},
			})
		default:
			writeJSON(w, http.StatusOK, mcpResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Error:   &mcpError{Code: -32602, Message: "unknown resource URI: " + params.URI},
			})
		}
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
		text, isErr := h.executeToolPolicy(r.Context(), policy, callParams.Name, callParams.Arguments)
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

func (h *MCPHandler) executeToolPolicy(ctx context.Context, p accessPolicy, name string, rawArgs json.RawMessage) (string, bool) {
	switch name {
	case "get_workspace_context":
		return h.buildWorkspaceOverviewJSON(ctx, p), false
	case "list_folders":
		return h.toolListFoldersPolicy(ctx, p)
	case "list_documents":
		return h.toolListDocumentsPolicy(ctx, p, rawArgs)
	case "read_document":
		return h.toolReadDocumentPolicy(ctx, p, rawArgs)
	case "search_documents":
		return h.toolSearchDocumentsPolicy(ctx, p, rawArgs)
	case "create_document":
		return h.toolCreateDocumentPolicy(ctx, p, rawArgs)
	case "update_document":
		return h.toolUpdateDocumentPolicy(ctx, p, rawArgs)
	case "delete_document":
		return h.toolDeleteDocumentPolicy(ctx, p, rawArgs)
	case "list_classes":
		return h.toolListClassesPolicy(ctx, p, rawArgs)
	case "create_class":
		return h.toolCreateClassPolicy(ctx, p, rawArgs)
	case "update_class":
		return h.toolUpdateClassPolicy(ctx, p, rawArgs)
	case "append_class_notes":
		return h.toolAppendClassNotesPolicy(ctx, p, rawArgs)
	case "delete_class":
		return h.toolDeleteClassPolicy(ctx, p, rawArgs)
	case "list_pins":
		return h.toolListPinsPolicy(ctx, p, rawArgs)
	case "read_pin":
		return h.toolReadPinPolicy(ctx, p, rawArgs)
	case "create_pin":
		return h.toolCreatePinPolicy(ctx, p, rawArgs)
	case "update_pin":
		return h.toolUpdatePinPolicy(ctx, p, rawArgs)
	case "delete_pin":
		return h.toolDeletePinPolicy(ctx, p, rawArgs)
	case "list_tasks":
		return h.toolListTasksPolicy(ctx, p, rawArgs)
	case "create_task":
		return h.toolCreateTaskPolicy(ctx, p, rawArgs)
	case "update_task":
		return h.toolUpdateTaskPolicy(ctx, p, rawArgs)
	case "delete_task":
		return h.toolDeleteTaskPolicy(ctx, p, rawArgs)
	case "list_habits":
		return h.toolListHabitsPolicy(ctx, p, rawArgs)
	case "create_habit":
		return h.toolCreateHabitPolicy(ctx, p, rawArgs)
	case "update_habit":
		return h.toolUpdateHabitPolicy(ctx, p, rawArgs)
	case "log_habit":
		return h.toolLogHabitPolicy(ctx, p, rawArgs)
	case "delete_habit":
		return h.toolDeleteHabitPolicy(ctx, p, rawArgs)
	default:
		return "unknown tool: " + name, true
	}
}

// MARK: - Folders & Document Tools

func (h *MCPHandler) toolListFoldersPolicy(ctx context.Context, p accessPolicy) (string, bool) {
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot access folders", true
	}
	folders, err := h.store.ListFolders(ctx, p.UserID)
	if err != nil {
		return "failed to list folders: " + err.Error(), true
	}
	docs, _ := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	counts := map[string]int{}
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt == nil && !d.IsTrashed && !strings.HasPrefix(d.ID, taskDayDocPrefix) && d.FolderID != "" {
			counts[d.FolderID]++
		}
	}
	type folderOut struct {
		ID            string `json:"id"`
		Name          string `json:"name"`
		DocumentCount int    `json:"documentCount"`
	}
	var out []folderOut
	for _, f := range folders {
		if p.canAccessFolder(f.ID) {
			out = append(out, folderOut{ID: f.ID, Name: f.Name, DocumentCount: counts[f.ID]})
		}
	}
	b, _ := json.MarshalIndent(map[string]any{"count": len(out), "folders": out}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolListDocumentsPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot list documents", true
	}
	var args struct {
		IncludeTrashed bool   `json:"include_trashed"`
		ClassesOnly    bool   `json:"classes_only"`
		FolderID       string `json:"folder_id"`
		Query          string `json:"query"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	if args.FolderID != "" && !p.canAccessFolder(args.FolderID) {
		return "requested folder_id is outside this connection's scope", true
	}

	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "failed to list documents: " + err.Error(), true
	}
	q := strings.ToLower(strings.TrimSpace(args.Query))
	subpageCounts := buildSubpageCounts(docs)
	type docSummary struct {
		ID               string `json:"id"`
		FolderID         string `json:"folderId,omitempty"`
		ParentDocumentID string `json:"parent_document_id,omitempty"`
		SubpageCount     int    `json:"subpage_count"`
		Title            string `json:"title"`
		IsClass          bool   `json:"isClass,omitempty"`
		CourseCode       string `json:"courseCode,omitempty"`
		Subtitle         string `json:"subtitle,omitempty"`
		IsLocked         bool   `json:"isLocked"`
		IsStarred        bool   `json:"isStarred"`
		IsTrashed        bool   `json:"isTrashed"`
		UpdatedAt        string `json:"updatedAt"`
	}
	var out []docSummary
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || strings.HasPrefix(d.ID, taskDayDocPrefix) || isPinboardDocument(d) || isHabitCardDocument(d) {
			continue
		}
		if !p.canAccessDocument(d) {
			continue
		}
		if d.IsTrashed && !args.IncludeTrashed {
			continue
		}
		if args.FolderID != "" && d.FolderID != args.FolderID {
			continue
		}
		classMeta := decodeClassMetadata(d.PayloadJSON)
		hierMeta := decodeHierarchyMetadata(d.PayloadJSON)
		if args.ClassesOnly && !classMeta.IsClassDocument {
			continue
		}
		title := d.Title
		if strings.TrimSpace(title) == "" {
			title = "Untitled"
		}
		courseCode := ""
		subtitle := ""
		if classMeta.ClassCardStyle != nil {
			courseCode = classMeta.ClassCardStyle.CourseCode
			subtitle = classMeta.ClassCardStyle.Subtitle
		}
		if q != "" && !strings.Contains(strings.ToLower(title+" "+courseCode+" "+subtitle), q) {
			continue
		}
		out = append(out, docSummary{
			ID:               d.ID,
			FolderID:         d.FolderID,
			ParentDocumentID: hierMeta.ParentDocumentID,
			SubpageCount:     subpageCounts[d.ID],
			Title:            title,
			IsClass:          classMeta.IsClassDocument,
			CourseCode:       courseCode,
			Subtitle:         subtitle,
			IsLocked:         d.IsLocked,
			IsStarred:        d.IsStarred,
			IsTrashed:        d.IsTrashed,
			UpdatedAt:        d.UpdatedAt.UTC().Format(time.RFC3339),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].UpdatedAt > out[j].UpdatedAt })
	b, _ := json.MarshalIndent(map[string]any{"count": len(out), "documents": out}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolReadDocumentPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot read documents", true
	}
	var args struct {
		DocumentID string `json:"document_id"`
		Title      string `json:"title"`
	}
	_ = json.Unmarshal(rawArgs, &args)

	var doc *model.SyncDocument
	if args.DocumentID != "" {
		d, err := h.store.GetDocument(ctx, p.UserID, args.DocumentID)
		if err != nil {
			if errors.Is(err, store.ErrNotFound) {
				return "document not found", true
			}
			return "failed to load document: " + err.Error(), true
		}
		if !p.canAccessDocument(d) {
			return "document is outside this connection's scope", true
		}
		doc = d
	} else if args.Title != "" {
		docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
		if err != nil {
			return "failed to search documents: " + err.Error(), true
		}
		needle := strings.ToLower(strings.TrimSpace(args.Title))
		for i := range docs {
			d := &docs[i]
			if d.DeletedAt != nil || d.IsTrashed || strings.HasPrefix(d.ID, taskDayDocPrefix) || !p.canAccessDocument(d) {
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
	classMeta := decodeClassMetadata(doc.PayloadJSON)
	hierMeta := decodeHierarchyMetadata(doc.PayloadJSON)
	subpageCount := countSubpageBlocks(blocks)
	if allDocs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{}); err == nil {
		subpageCount = countSubpagesForDocument(doc.ID, blocks, allDocs)
	}
	md := renderBlocksToMarkdown(doc.Title, blocks)
	resp := map[string]any{
		"id":            doc.ID,
		"folderId":      doc.FolderID,
		"title":         doc.Title,
		"isClass":       classMeta.IsClassDocument,
		"subpage_count": subpageCount,
		"updatedAt":     doc.UpdatedAt.UTC().Format(time.RFC3339),
		"markdown":      md,
	}
	if hierMeta.ParentDocumentID != "" {
		resp["parent_document_id"] = hierMeta.ParentDocumentID
	}
	if hierMeta.ParentBlockID != "" {
		resp["parent_block_id"] = hierMeta.ParentBlockID
	}
	if classMeta.LastClassPageDateKey != "" {
		resp["lastClassPageDateKey"] = classMeta.LastClassPageDateKey
	}
	if classMeta.ClassCardStyle != nil {
		resp["courseCode"] = classMeta.ClassCardStyle.CourseCode
		resp["subtitle"] = classMeta.ClassCardStyle.Subtitle
		resp["classCardStyle"] = classMeta.ClassCardStyle
	}
	b, _ := json.MarshalIndent(resp, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolSearchDocumentsPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		Query string `json:"query"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	q := strings.ToLower(strings.TrimSpace(args.Query))
	if q == "" {
		return "query is required", true
	}
	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "search failed: " + err.Error(), true
	}
	subpageCounts := buildSubpageCounts(docs)
	type hit struct {
		Type             string `json:"type"`
		DocumentID       string `json:"documentId"`
		ParentDocumentID string `json:"parent_document_id,omitempty"`
		SubpageCount     *int   `json:"subpage_count,omitempty"`
		Title            string `json:"title"`
		Snippet          string `json:"snippet"`
	}
	var hits []hit
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked {
			continue
		}
		if isHabitCardDocument(d) {
			if !p.canReadTasks() {
				continue
			}
			hEnv := decodeHabitMetadata(d.PayloadJSON)
			if hEnv.HabitMetadata == nil {
				continue
			}
			meta := hEnv.HabitMetadata
			var parts []string
			parts = append(parts, d.Title, meta.Title, meta.DailyContent)
			for _, v := range meta.WeekdayEntries {
				parts = append(parts, v)
			}
			parts = append(parts, meta.CycleEntries...)
			for _, lg := range meta.Logs {
				parts = append(parts, lg.Note)
			}
			haystack := strings.ToLower(strings.Join(parts, " "))
			if strings.Contains(haystack, q) {
				_, todayTime := resolveDateKey("today")
				snippet := resolveHabitContentForDate(meta, todayTime)
				if snippet == "" {
					snippet = meta.RotationMode + " habit"
				}
				hits = append(hits, hit{
					Type:       "habit",
					DocumentID: d.ID,
					Title:      meta.Title,
					Snippet:    snippet,
				})
			}
			continue
		}
		isTaskDay := strings.HasPrefix(d.ID, taskDayDocPrefix)
		if isTaskDay {
			if !p.canAccessTaskContainer(d) {
				continue
			}
		} else if !p.canAccessDocument(d) {
			continue
		}
		blocks := decodeRoweBlocks(d.PayloadJSON)
		classMeta := decodeClassMetadata(d.PayloadJSON)
		hierMeta := decodeHierarchyMetadata(d.PayloadJSON)
		var subCountPtr *int
		if !isTaskDay {
			sc := subpageCounts[d.ID]
			subCountPtr = &sc
		}
		metaSearch := d.Title
		if classMeta.ClassCardStyle != nil {
			metaSearch += " " + classMeta.ClassCardStyle.CourseCode + " " + classMeta.ClassCardStyle.Subtitle
		}
		if !isTaskDay && strings.Contains(strings.ToLower(metaSearch), q) {
			docType := "document"
			if classMeta.IsClassDocument {
				docType = "class"
			}
			hits = append(hits, hit{
				Type:             docType,
				DocumentID:       d.ID,
				ParentDocumentID: hierMeta.ParentDocumentID,
				SubpageCount:     subCountPtr,
				Title:            d.Title,
				Snippet:          metaSearch,
			})
			continue
		}
		for _, blk := range blocks {
			if blk.DeletedAt != nil {
				continue
			}
			searchable := blk.Content
			if blk.Task != nil {
				searchable += " " + blk.Task.Notes + " " + blk.Task.CourseName + " " + blk.Task.OriginDocumentTitle
				if isTaskEffectivelyPinned(blk.Task, time.Now().UTC()) {
					searchable += " pinned"
				}
				if normalizeTaskSource(blk.Task.Source) == "teams" {
					searchable += " teams microsoft assignment"
				}
			}
			if blk.Kind == "image" {
				searchable += " photo image"
			} else if blk.Kind == "audio" {
				searchable += " voice note audio recording"
			}
			if strings.Contains(strings.ToLower(searchable), q) {
				kind := "document"
				if classMeta.IsClassDocument {
					kind = "class"
				}
				if isTaskDay || blk.ListStyle == "todo" || blk.Task != nil {
					kind = "task"
				}
				snippet := blk.Content
				if snippet == "" && blk.Kind == "audio" {
					snippet = "[Voice Note]"
				} else if snippet == "" && blk.Kind == "image" {
					snippet = "[Photo]"
				}
				hits = append(hits, hit{
					Type:             kind,
					DocumentID:       d.ID,
					ParentDocumentID: hierMeta.ParentDocumentID,
					SubpageCount:     subCountPtr,
					Title:            d.Title,
					Snippet:          snippet,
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

func (h *MCPHandler) toolCreateDocumentPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot create documents", true
	}
	var args struct {
		Title            string `json:"title"`
		Markdown         string `json:"markdown"`
		FolderID         string `json:"folder_id"`
		ParentDocumentID string `json:"parent_document_id"`
		IsClass          bool   `json:"is_class"`
		CourseCode       string `json:"course_code"`
		Subtitle         string `json:"subtitle"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.Title) == "" {
		return "title is required", true
	}
	parentDocID := strings.TrimSpace(args.ParentDocumentID)
	targetFolder, err := p.defaultTargetFolderID(strings.TrimSpace(args.FolderID))
	if err != nil {
		return err.Error(), true
	}
	if parentDocID != "" {
		if parentDoc, pErr := h.store.GetDocument(ctx, p.UserID, parentDocID); pErr == nil && parentDoc != nil {
			if !p.canAccessDocument(parentDoc) {
				return "parent_document_id is outside this connection's scope", true
			}
			if targetFolder == "" && parentDoc.FolderID != "" {
				targetFolder = parentDoc.FolderID
			}
		}
	}

	docID := crypto.NewID()
	now := time.Now().UTC()
	var blocks []roweBlock
	envMap := map[string]any{}
	if args.IsClass || strings.TrimSpace(args.CourseCode) != "" {
		todayKey := now.Format("2006-01-02")
		blocks = buildInitialClassBlocks(docID, now, args.Markdown)
		envMap["isClassDocument"] = true
		envMap["lastClassPageDateKey"] = todayKey
		envMap["classCardStyle"] = roweClassCardStyle{
			CourseCode:     strings.TrimSpace(args.CourseCode),
			Subtitle:       strings.TrimSpace(args.Subtitle),
			Pattern:        "Stacked Pages",
			Surface:        "Adaptive",
			ShowSolidBevel: true,
		}
	} else {
		blocks = parseMarkdownToRoweBlocks(docID, args.Markdown)
	}
	if parentDocID != "" {
		envMap["parentDocumentId"] = parentDocID
	}
	var baseEnvelope string
	if len(envMap) > 0 {
		metaBytes, _ := json.Marshal(envMap)
		baseEnvelope = string(metaBytes)
	}
	payloadStr := encodePayloadWithBlocks(baseEnvelope, marshalBlocksToRaw(blocks), false)
	doc := &model.SyncDocument{
		ID:          docID,
		UserID:      p.UserID,
		SpaceID:     "default-space",
		FolderID:    targetFolder,
		Title:       strings.TrimSpace(args.Title),
		IsLocked:    false,
		PayloadJSON: payloadStr,
		UpdatedAt:   now,
	}
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to create document: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, saved.ID)
	resp := map[string]any{
		"ok":         true,
		"documentId": saved.ID,
		"folderId":   saved.FolderID,
		"title":      saved.Title,
		"blockCount": len(blocks),
	}
	if parentDocID != "" {
		resp["parent_document_id"] = parentDocID
	}
	b, _ := json.MarshalIndent(resp, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolUpdateDocumentPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot update documents", true
	}
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot update documents", true
	}
	var args struct {
		DocumentID string `json:"document_id"`
		Title      string `json:"title"`
		Markdown   string `json:"markdown"`
		Mode       string `json:"mode"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.DocumentID == "" {
		return "document_id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, args.DocumentID)
	if err != nil {
		return "document not found", true
	}
	if !p.canAccessDocument(doc) {
		return "document is outside this connection's scope", true
	}
	if doc.IsLocked {
		return "cannot update PIN-locked document via MCP", true
	}
	if strings.TrimSpace(args.Title) != "" {
		doc.Title = strings.TrimSpace(args.Title)
	}
	if args.Markdown != "" {
		newBlocks := marshalBlocksToRaw(parseMarkdownToRoweBlocks(doc.ID, args.Markdown))
		if strings.ToLower(args.Mode) == "replace" {
			doc.PayloadJSON = encodePayloadWithBlocks(doc.PayloadJSON, newBlocks, strings.HasPrefix(doc.ID, taskDayDocPrefix))
		} else {
			existingRaw, _ := decodeRawBlockSlice(doc.PayloadJSON)
			merged := append(existingRaw, newBlocks...)
			doc.PayloadJSON = encodePayloadWithBlocks(doc.PayloadJSON, merged, strings.HasPrefix(doc.ID, taskDayDocPrefix))
		}
	}
	doc.UserID = p.UserID
	doc.UpdatedAt = time.Now().UTC()
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to update document: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":         true,
		"documentId": saved.ID,
		"title":      saved.Title,
		"updatedAt":  saved.UpdatedAt.UTC().Format(time.RFC3339),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolDeleteDocumentPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot delete documents", true
	}
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot delete documents", true
	}
	var args struct {
		DocumentID string `json:"document_id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.DocumentID == "" {
		return "document_id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, args.DocumentID)
	if err != nil {
		return "document not found", true
	}
	if !p.canAccessDocument(doc) {
		return "document is outside this connection's scope", true
	}
	doc.IsTrashed = true
	doc.UserID = p.UserID
	doc.UpdatedAt = time.Now().UTC()
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to trash document: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, doc.ID)
	return fmt.Sprintf(`{"ok":true,"documentId":"%s","trashed":true}`, doc.ID), false
}

// MARK: - Class Tools

func formatClassDateLabel(t time.Time) string {
	return t.UTC().Format("Mon, Jan 2, 2006")
}

func normalizeClassPattern(raw string) string {
	clean := strings.TrimSpace(raw)
	for _, p := range supportedClassPatterns {
		if strings.EqualFold(clean, p) {
			return p
		}
	}
	return ""
}

func normalizeClassSurface(raw string) string {
	clean := strings.TrimSpace(raw)
	for _, s := range supportedClassSurfaces {
		if strings.EqualFold(clean, s) {
			return s
		}
	}
	return ""
}

func isClassDateCaption(blk roweBlock) bool {
	return blk.Kind == "text" && blk.TextStyle == "caption" && blk.Color == "Gray"
}

func blockHasSubstantiveContent(blk roweBlock) bool {
	if blk.DeletedAt != nil {
		return false
	}
	switch blk.Kind {
	case "text":
		return strings.TrimSpace(blk.Content) != ""
	case "line":
		return blk.SeparatorStyle != "Page Break"
	default:
		return true
	}
}

func buildInitialClassBlocks(docID string, now time.Time, markdown string) []roweBlock {
	dateCaption := roweBlock{
		ID:         crypto.NewID(),
		DocumentID: docID,
		Kind:       "text",
		Content:    formatClassDateLabel(now),
		TextStyle:  "caption",
		ListStyle:  "none",
		Alignment:  "leading",
		Decoration: "none",
		Color:      "Gray",
		UpdatedAt:  now,
	}
	if strings.TrimSpace(markdown) == "" {
		body := roweBlock{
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
		}
		return []roweBlock{dateCaption, body}
	}
	parsed := parseMarkdownToRoweBlocks(docID, markdown)
	return append([]roweBlock{dateCaption}, parsed...)
}

func encodePayloadWithClassMeta(existingPayloadJSON string, blocksRaw []json.RawMessage, meta roweClassMeta) string {
	if blocksRaw == nil {
		blocksRaw = []json.RawMessage{}
	}
	blocksBytes, _ := json.Marshal(blocksRaw)
	_, env := decodeRawBlockSlice(existingPayloadJSON)
	if env == nil {
		env = map[string]json.RawMessage{}
	}
	env["blocks"] = json.RawMessage(blocksBytes)
	if meta.IsClassDocument {
		env["isClassDocument"] = json.RawMessage(`true`)
		if meta.LastClassPageDateKey != "" {
			k, _ := json.Marshal(meta.LastClassPageDateKey)
			env["lastClassPageDateKey"] = json.RawMessage(k)
		}
		if meta.ClassCardStyle != nil {
			s, _ := json.Marshal(meta.ClassCardStyle)
			env["classCardStyle"] = json.RawMessage(s)
		}
	} else {
		delete(env, "isClassDocument")
		delete(env, "lastClassPageDateKey")
		delete(env, "classCardStyle")
	}
	out, _ := json.Marshal(env)
	return string(out)
}

func (h *MCPHandler) toolListClassesPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot list classes", true
	}
	var args struct {
		IncludeTrashed bool   `json:"include_trashed"`
		Query          string `json:"query"`
	}
	_ = json.Unmarshal(rawArgs, &args)

	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "failed to list classes: " + err.Error(), true
	}
	q := strings.ToLower(strings.TrimSpace(args.Query))
	type classOut struct {
		ID                   string              `json:"id"`
		FolderID             string              `json:"folderId,omitempty"`
		Title                string              `json:"title"`
		CourseCode           string              `json:"courseCode,omitempty"`
		Subtitle             string              `json:"subtitle,omitempty"`
		CardStyle            *roweClassCardStyle `json:"classCardStyle,omitempty"`
		LastClassPageDateKey string              `json:"lastClassPageDateKey,omitempty"`
		SessionCount         int                 `json:"sessionCount"`
		IsLocked             bool                `json:"isLocked"`
		IsStarred            bool                `json:"isStarred"`
		IsTrashed            bool                `json:"isTrashed"`
		UpdatedAt            string              `json:"updatedAt"`
	}
	var out []classOut
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || strings.HasPrefix(d.ID, taskDayDocPrefix) || !p.canAccessDocument(d) {
			continue
		}
		if d.IsTrashed && !args.IncludeTrashed {
			continue
		}
		meta := decodeClassMetadata(d.PayloadJSON)
		if !meta.IsClassDocument {
			continue
		}
		courseCode, subtitle := "", ""
		if meta.ClassCardStyle != nil {
			courseCode = meta.ClassCardStyle.CourseCode
			subtitle = meta.ClassCardStyle.Subtitle
		}
		title := strings.TrimSpace(d.Title)
		if title == "" {
			title = "Untitled Class"
		}
		if q != "" && !strings.Contains(strings.ToLower(title+" "+courseCode+" "+subtitle), q) {
			continue
		}
		breaks := 0
		for _, blk := range decodeRoweBlocks(d.PayloadJSON) {
			if blk.DeletedAt == nil && blk.Kind == "line" && blk.SeparatorStyle == "Page Break" {
				breaks++
			}
		}
		out = append(out, classOut{
			ID:                   d.ID,
			FolderID:             d.FolderID,
			Title:                title,
			CourseCode:           courseCode,
			Subtitle:             subtitle,
			CardStyle:            meta.ClassCardStyle,
			LastClassPageDateKey: meta.LastClassPageDateKey,
			SessionCount:         breaks + 1,
			IsLocked:             d.IsLocked,
			IsStarred:            d.IsStarred,
			IsTrashed:            d.IsTrashed,
			UpdatedAt:            d.UpdatedAt.UTC().Format(time.RFC3339),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].UpdatedAt > out[j].UpdatedAt })
	b, _ := json.MarshalIndent(map[string]any{"count": len(out), "classes": out}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolCreateClassPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot create classes", true
	}
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot create classes", true
	}
	var args struct {
		Title          string `json:"title"`
		CourseCode     string `json:"course_code"`
		Subtitle       string `json:"subtitle"`
		Pattern        string `json:"pattern"`
		Surface        string `json:"surface"`
		ShowSolidBevel *bool  `json:"show_solid_bevel"`
		Markdown       string `json:"markdown"`
		FolderID       string `json:"folder_id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.Title) == "" {
		return "title is required", true
	}
	targetFolder, err := p.defaultTargetFolderID(strings.TrimSpace(args.FolderID))
	if err != nil {
		return err.Error(), true
	}

	pattern := normalizeClassPattern(args.Pattern)
	if pattern == "" {
		pattern = "Stacked Pages"
	}
	surface := normalizeClassSurface(args.Surface)
	if surface == "" {
		surface = "Adaptive"
	}
	showBevel := true
	if args.ShowSolidBevel != nil {
		showBevel = *args.ShowSolidBevel
	}

	docID := crypto.NewID()
	now := time.Now().UTC()
	todayKey := now.Format("2006-01-02")
	blocks := buildInitialClassBlocks(docID, now, args.Markdown)
	meta := roweClassMeta{
		IsClassDocument:      true,
		LastClassPageDateKey: todayKey,
		ClassCardStyle: &roweClassCardStyle{
			CourseCode:     strings.TrimSpace(args.CourseCode),
			Subtitle:       strings.TrimSpace(args.Subtitle),
			Pattern:        pattern,
			Surface:        surface,
			ShowSolidBevel: showBevel,
		},
	}
	payloadStr := encodePayloadWithClassMeta("", marshalBlocksToRaw(blocks), meta)
	doc := &model.SyncDocument{
		ID:          docID,
		UserID:      p.UserID,
		SpaceID:     "default-space",
		FolderID:    targetFolder,
		Title:       strings.TrimSpace(args.Title),
		IsLocked:    false,
		PayloadJSON: payloadStr,
		UpdatedAt:   now,
	}
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to create class: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":                   true,
		"documentId":           saved.ID,
		"title":                saved.Title,
		"isClass":              true,
		"courseCode":           meta.ClassCardStyle.CourseCode,
		"subtitle":             meta.ClassCardStyle.Subtitle,
		"classCardStyle":       meta.ClassCardStyle,
		"lastClassPageDateKey": todayKey,
		"blockCount":           len(blocks),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolUpdateClassPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot update classes", true
	}
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot update classes", true
	}
	var args struct {
		DocumentID     string  `json:"document_id"`
		Title          *string `json:"title"`
		CourseCode     *string `json:"course_code"`
		Subtitle       *string `json:"subtitle"`
		Pattern        *string `json:"pattern"`
		Surface        *string `json:"surface"`
		ShowSolidBevel *bool   `json:"show_solid_bevel"`
		IsClass        *bool   `json:"is_class"`
		FolderID       *string `json:"folder_id"`
		IsStarred      *bool   `json:"is_starred"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.DocumentID) == "" {
		return "document_id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, args.DocumentID)
	if err != nil {
		return "class document not found", true
	}
	if !p.canAccessDocument(doc) {
		return "document is outside this connection's scope", true
	}
	if doc.IsLocked {
		return "cannot update PIN-locked class via MCP", true
	}
	if args.FolderID != nil {
		fid := strings.TrimSpace(*args.FolderID)
		if fid != "" && !p.canAccessFolder(fid) {
			return "requested folder_id is outside this connection's scope", true
		}
		doc.FolderID = fid
	}
	if args.Title != nil && strings.TrimSpace(*args.Title) != "" {
		doc.Title = strings.TrimSpace(*args.Title)
	}
	if args.IsStarred != nil {
		doc.IsStarred = *args.IsStarred
	}

	meta := decodeClassMetadata(doc.PayloadJSON)
	if args.IsClass != nil {
		meta.IsClassDocument = *args.IsClass
	} else {
		meta.IsClassDocument = true
	}
	if meta.IsClassDocument {
		if meta.ClassCardStyle == nil {
			meta.ClassCardStyle = &roweClassCardStyle{
				Pattern:        "Stacked Pages",
				Surface:        "Adaptive",
				ShowSolidBevel: true,
			}
		}
		if args.CourseCode != nil {
			meta.ClassCardStyle.CourseCode = strings.TrimSpace(*args.CourseCode)
		}
		if args.Subtitle != nil {
			meta.ClassCardStyle.Subtitle = strings.TrimSpace(*args.Subtitle)
		}
		if args.Pattern != nil {
			if norm := normalizeClassPattern(*args.Pattern); norm != "" {
				meta.ClassCardStyle.Pattern = norm
			}
		}
		if args.Surface != nil {
			if norm := normalizeClassSurface(*args.Surface); norm != "" {
				meta.ClassCardStyle.Surface = norm
			}
		}
		if args.ShowSolidBevel != nil {
			meta.ClassCardStyle.ShowSolidBevel = *args.ShowSolidBevel
		}
		if meta.LastClassPageDateKey == "" {
			meta.LastClassPageDateKey = time.Now().UTC().Format("2006-01-02")
		}
	}

	existingRaw, _ := decodeRawBlockSlice(doc.PayloadJSON)
	doc.PayloadJSON = encodePayloadWithClassMeta(doc.PayloadJSON, existingRaw, meta)
	doc.UserID = p.UserID
	doc.UpdatedAt = time.Now().UTC()
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to update class: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":             true,
		"documentId":     saved.ID,
		"title":          saved.Title,
		"isClass":        meta.IsClassDocument,
		"classCardStyle": meta.ClassCardStyle,
		"updatedAt":      saved.UpdatedAt.UTC().Format(time.RFC3339),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolAppendClassNotesPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot update classes", true
	}
	if !p.canReadDocuments() {
		return "this connection has 'Tasks Only' scope and cannot update classes", true
	}
	var args struct {
		DocumentID string `json:"document_id"`
		Markdown   string `json:"markdown"`
		Date       string `json:"date"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.DocumentID) == "" {
		return "document_id is required", true
	}
	if strings.TrimSpace(args.Markdown) == "" {
		return "markdown is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, args.DocumentID)
	if err != nil {
		return "class document not found", true
	}
	if !p.canAccessDocument(doc) {
		return "document is outside this connection's scope", true
	}
	if doc.IsLocked {
		return "cannot update PIN-locked class via MCP", true
	}

	dateKey, targetDay := resolveDateKey(args.Date)
	dateLabel := formatClassDateLabel(targetDay)
	now := time.Now().UTC()

	meta := decodeClassMetadata(doc.PayloadJSON)
	meta.IsClassDocument = true
	if meta.ClassCardStyle == nil {
		meta.ClassCardStyle = &roweClassCardStyle{
			Pattern:        "Stacked Pages",
			Surface:        "Adaptive",
			ShowSolidBevel: true,
		}
	}

	existingRaw, _ := decodeRawBlockSlice(doc.PayloadJSON)
	existingBlocks := decodeRoweBlocks(doc.PayloadJSON)

	// Locate the latest page slice (after the last Page Break) to decide whether a page break is needed.
	lastBreakIdx := -1
	for i, blk := range existingBlocks {
		if blk.DeletedAt == nil && blk.Kind == "line" && blk.SeparatorStyle == "Page Break" {
			lastBreakIdx = i
		}
	}
	pageStart := lastBreakIdx + 1
	leadingCaptionIdx := -1
	latestPageHasContent := false
	for i := pageStart; i < len(existingBlocks); i++ {
		blk := existingBlocks[i]
		if blk.DeletedAt != nil {
			continue
		}
		if leadingCaptionIdx == -1 && isClassDateCaption(blk) {
			leadingCaptionIdx = i
			continue
		}
		if blockHasSubstantiveContent(blk) {
			latestPageHasContent = true
		}
	}

	insertedPageBreak := false
	sameDay := meta.LastClassPageDateKey == dateKey || (leadingCaptionIdx >= 0 && existingBlocks[leadingCaptionIdx].Content == dateLabel)
	if !sameDay {
		if latestPageHasContent {
			// Previous page has real notes -> insert a Page Break + new date stamp.
			pb := roweBlock{
				ID:             crypto.NewID(),
				DocumentID:     doc.ID,
				Kind:           "line",
				Content:        "---",
				TextStyle:      "body",
				ListStyle:      "none",
				Alignment:      "leading",
				Decoration:     "none",
				Color:          "Default",
				SeparatorStyle: "Page Break",
				UpdatedAt:      now,
			}
			capBlk := roweBlock{
				ID:         crypto.NewID(),
				DocumentID: doc.ID,
				Kind:       "text",
				Content:    dateLabel,
				TextStyle:  "caption",
				ListStyle:  "none",
				Alignment:  "leading",
				Decoration: "none",
				Color:      "Gray",
				UpdatedAt:  now,
			}
			existingRaw = append(existingRaw, marshalBlockToRaw(pb), marshalBlockToRaw(capBlk))
			insertedPageBreak = true
		} else if leadingCaptionIdx >= 0 && leadingCaptionIdx < len(existingRaw) {
			// Empty latest page with an older date stamp -> roll date stamp forward in place (no empty break).
			updatedCap := existingBlocks[leadingCaptionIdx]
			updatedCap.Content = dateLabel
			updatedCap.UpdatedAt = now
			if patched, err := mergeBlockPatch(existingRaw[leadingCaptionIdx], updatedCap); err == nil {
				existingRaw[leadingCaptionIdx] = patched
			}
		} else {
			// Completely empty class -> add date caption without a leading page break.
			capBlk := roweBlock{
				ID:         crypto.NewID(),
				DocumentID: doc.ID,
				Kind:       "text",
				Content:    dateLabel,
				TextStyle:  "caption",
				ListStyle:  "none",
				Alignment:  "leading",
				Decoration: "none",
				Color:      "Gray",
				UpdatedAt:  now,
			}
			existingRaw = append(existingRaw, marshalBlockToRaw(capBlk))
		}
	}

	// Trim any trailing empty plain body block so appended notes sit cleanly under the date caption.
	if !insertedPageBreak && len(existingBlocks) > 0 && len(existingRaw) == len(existingBlocks) {
		last := existingBlocks[len(existingBlocks)-1]
		if last.DeletedAt == nil && last.Kind == "text" && last.TextStyle == "body" && last.ListStyle == "none" && strings.TrimSpace(last.Content) == "" {
			existingRaw = existingRaw[:len(existingRaw)-1]
		}
	}

	newBlocks := parseMarkdownToRoweBlocks(doc.ID, args.Markdown)
	existingRaw = append(existingRaw, marshalBlocksToRaw(newBlocks)...)
	meta.LastClassPageDateKey = dateKey

	doc.PayloadJSON = encodePayloadWithClassMeta(doc.PayloadJSON, existingRaw, meta)
	doc.UserID = p.UserID
	doc.UpdatedAt = now
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to append class notes: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":                true,
		"documentId":        saved.ID,
		"title":             saved.Title,
		"date":              dateKey,
		"insertedPageBreak": insertedPageBreak,
		"appendedBlocks":    len(newBlocks),
		"updatedAt":         saved.UpdatedAt.UTC().Format(time.RFC3339),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolDeleteClassPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	return h.toolDeleteDocumentPolicy(ctx, p, rawArgs)
}

// MARK: - Pinboard Tools

func decodePinMetadata(payloadJSON string) rowePinEnvelope {
	var env rowePinEnvelope
	trimmed := strings.TrimSpace(payloadJSON)
	if strings.HasPrefix(trimmed, "{") {
		_ = json.Unmarshal([]byte(trimmed), &env)
	}
	return env
}

func isPinboardDocument(d *model.SyncDocument) bool {
	if d == nil {
		return false
	}
	if strings.HasPrefix(d.ID, pinDocPrefix) {
		return true
	}
	if !strings.Contains(d.PayloadJSON, `"isPinboardItem"`) {
		return false
	}
	return decodePinMetadata(d.PayloadJSON).IsPinboardItem
}

func normalizePinTag(raw string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	s = strings.TrimPrefix(s, "#")
	s = strings.ReplaceAll(s, " ", "-")
	s = strings.ReplaceAll(s, "_", "-")
	return strings.Trim(s, "-")
}

func effectivePinTags(meta *rowePinMetadata) []string {
	if meta == nil {
		return nil
	}
	dismissed := map[string]bool{}
	for _, t := range meta.DismissedAutoTags {
		dismissed[normalizePinTag(t)] = true
	}
	seen := map[string]bool{}
	var out []string
	for _, t := range meta.ManualTags {
		n := normalizePinTag(t)
		if n != "" && !seen[n] {
			seen[n] = true
			out = append(out, n)
		}
	}
	for _, t := range meta.AutoTags {
		n := normalizePinTag(t)
		if n != "" && !dismissed[n] && !seen[n] {
			seen[n] = true
			out = append(out, n)
		}
	}
	return out
}

func domainFromURL(rawURL string) string {
	s := strings.TrimSpace(rawURL)
	s = strings.TrimPrefix(s, "https://")
	s = strings.TrimPrefix(s, "http://")
	if idx := strings.IndexAny(s, "/?#"); idx >= 0 {
		s = s[:idx]
	}
	return strings.TrimPrefix(strings.ToLower(s), "www.")
}

func encodePinPayload(meta rowePinMetadata) string {
	env := map[string]any{
		"blocks":         []any{},
		"isPinboardItem": true,
		"pinMetadata":    meta,
	}
	b, _ := json.Marshal(env)
	return string(b)
}

func (h *MCPHandler) toolListPinsPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canReadPins() {
		return "this connection's scope does not include Pinboard", true
	}
	var args struct {
		Tag   string `json:"tag"`
		Kind  string `json:"kind"`
		Query string `json:"query"`
		Limit int    `json:"limit"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	limit := args.Limit
	if limit <= 0 || limit > 100 {
		limit = 50
	}
	tagFilter := normalizePinTag(args.Tag)
	kindFilter := strings.ToLower(strings.TrimSpace(args.Kind))
	q := strings.ToLower(strings.TrimSpace(args.Query))

	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "failed to list pins: " + err.Error(), true
	}

	type attSummary struct {
		ID     string `json:"id"`
		Width  int    `json:"width"`
		Height int    `json:"height"`
	}
	type linkSummary struct {
		URL          string `json:"url"`
		Domain       string `json:"domain"`
		CardType     string `json:"cardType,omitempty"`
		SiteName     string `json:"siteName,omitempty"`
		Title        string `json:"title,omitempty"`
		Summary      string `json:"summary,omitempty"`
		AuthorName   string `json:"authorName,omitempty"`
		AuthorHandle string `json:"authorHandle,omitempty"`
		QuotedAuthor string `json:"quotedAuthor,omitempty"`
		QuotedText   string `json:"quotedText,omitempty"`
		MetricsLabel string `json:"metricsLabel,omitempty"`
		HasPreview   bool   `json:"hasPreview,omitempty"`
	}
	type pinOut struct {
		ID              string       `json:"id"`
		Title           string       `json:"title"`
		Kind            string       `json:"kind"`
		Text            string       `json:"text,omitempty"`
		Tags            []string     `json:"tags,omitempty"`
		Link            *linkSummary `json:"link,omitempty"`
		AttachmentCount int          `json:"attachmentCount"`
		Attachments     []attSummary `json:"attachments,omitempty"`
		OCRPreview      string       `json:"ocrPreview,omitempty"`
		CreatedAt       string       `json:"createdAt"`
		UpdatedAt       string       `json:"updatedAt"`
	}

	var out []pinOut
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked || !isPinboardDocument(d) {
			continue
		}
		env := decodePinMetadata(d.PayloadJSON)
		if env.PinMetadata == nil {
			continue
		}
		meta := env.PinMetadata
		tags := effectivePinTags(meta)
		if tagFilter != "" {
			found := false
			for _, t := range tags {
				if t == tagFilter {
					found = true
					break
				}
			}
			if !found {
				continue
			}
		}
		if kindFilter != "" && strings.ToLower(meta.Kind) != kindFilter {
			continue
		}
		searchable := strings.ToLower(d.Title + " " + meta.Text + " " + strings.Join(tags, " ") + " " + meta.ExtractedOCRText)
		if meta.Link != nil {
			searchable += " " + strings.ToLower(meta.Link.URLString+" "+meta.Link.Domain+" "+meta.Link.SiteName+" "+meta.Link.Title+" "+meta.Link.Summary+" "+meta.Link.AuthorName+" "+meta.Link.AuthorHandle+" "+meta.Link.QuotedText)
		}
		if q != "" && !strings.Contains(searchable, q) {
			continue
		}
		atts := make([]attSummary, 0, len(meta.Attachments))
		for _, a := range meta.Attachments {
			atts = append(atts, attSummary{ID: a.ID, Width: a.Width, Height: a.Height})
		}
		var linkOut *linkSummary
		if meta.Link != nil {
			linkOut = &linkSummary{
				URL:          meta.Link.URLString,
				Domain:       meta.Link.Domain,
				CardType:     meta.Link.CardType,
				SiteName:     meta.Link.SiteName,
				Title:        meta.Link.Title,
				Summary:      meta.Link.Summary,
				AuthorName:   meta.Link.AuthorName,
				AuthorHandle: meta.Link.AuthorHandle,
				QuotedAuthor: meta.Link.QuotedAuthor,
				QuotedText:   meta.Link.QuotedText,
				MetricsLabel: meta.Link.MetricsLabel,
				HasPreview:   meta.Link.PreviewImageBase64 != "",
			}
		}
		ocrPrev := strings.TrimSpace(meta.ExtractedOCRText)
		if len(ocrPrev) > 220 {
			ocrPrev = ocrPrev[:220] + "…"
		}
		createdStr := d.UpdatedAt.UTC().Format(time.RFC3339)
		if !meta.CreatedAt.IsZero() {
			createdStr = meta.CreatedAt.UTC().Format(time.RFC3339)
		}
		out = append(out, pinOut{
			ID:              d.ID,
			Title:           d.Title,
			Kind:            meta.Kind,
			Text:            meta.Text,
			Tags:            tags,
			Link:            linkOut,
			AttachmentCount: len(atts),
			Attachments:     atts,
			OCRPreview:      ocrPrev,
			CreatedAt:       createdStr,
			UpdatedAt:       d.UpdatedAt.UTC().Format(time.RFC3339),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt > out[j].CreatedAt })
	if len(out) > limit {
		out = out[:limit]
	}
	b, _ := json.MarshalIndent(map[string]any{"count": len(out), "pins": out}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolReadPinPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canReadPins() {
		return "this connection's scope does not include Pinboard", true
	}
	var args struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.ID) == "" {
		return "id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, strings.TrimSpace(args.ID))
	if err != nil || doc == nil || !isPinboardDocument(doc) {
		return "pin not found", true
	}
	if doc.IsLocked {
		return "pin is PIN-locked and cannot be read by MCP", true
	}
	env := decodePinMetadata(doc.PayloadJSON)
	if env.PinMetadata == nil {
		return "pin metadata unavailable", true
	}
	meta := env.PinMetadata
	tags := effectivePinTags(meta)
	var md strings.Builder
	md.WriteString("# " + doc.Title + "\n\n")
	if meta.Link != nil {
		label := meta.Link.Title
		if label == "" {
			label = meta.Link.SiteName
		}
		if label == "" {
			label = meta.Link.Domain
		}
		md.WriteString(fmt.Sprintf("[%s](%s)\n", label, meta.Link.URLString))
		if meta.Link.AuthorName != "" || meta.Link.AuthorHandle != "" {
			author := meta.Link.AuthorName
			if meta.Link.AuthorHandle != "" {
				if author != "" {
					author += " (@" + strings.TrimPrefix(meta.Link.AuthorHandle, "@") + ")"
				} else {
					author = "@" + strings.TrimPrefix(meta.Link.AuthorHandle, "@")
				}
			}
			md.WriteString("By " + author + "\n")
		}
		if strings.TrimSpace(meta.Link.Summary) != "" {
			md.WriteString("\n" + strings.TrimSpace(meta.Link.Summary) + "\n")
		}
		if strings.TrimSpace(meta.Link.QuotedText) != "" {
			qa := ""
			if meta.Link.QuotedAuthor != "" {
				qa = "**" + meta.Link.QuotedAuthor + ":** "
			}
			md.WriteString("\n> " + qa + strings.TrimSpace(meta.Link.QuotedText) + "\n")
		}
		if meta.Link.MetricsLabel != "" {
			md.WriteString("\n_" + meta.Link.MetricsLabel + "_\n")
		}
		md.WriteString("\n")
	}
	if strings.TrimSpace(meta.Text) != "" {
		md.WriteString(meta.Text + "\n\n")
	}
	for idx, att := range meta.Attachments {
		md.WriteString(fmt.Sprintf("[Photo %d: %d×%d]\n", idx+1, att.Width, att.Height))
	}
	if strings.TrimSpace(meta.ExtractedOCRText) != "" {
		md.WriteString("\n> OCR: " + strings.TrimSpace(meta.ExtractedOCRText) + "\n")
	}
	if len(tags) > 0 {
		var hashes []string
		for _, t := range tags {
			hashes = append(hashes, "#"+t)
		}
		md.WriteString("\n" + strings.Join(hashes, " ") + "\n")
	}
	b, _ := json.MarshalIndent(map[string]any{
		"id":              doc.ID,
		"title":           doc.Title,
		"kind":            meta.Kind,
		"tags":            tags,
		"attachmentCount": len(meta.Attachments),
		"ocrText":         meta.ExtractedOCRText,
		"markdown":        strings.TrimSpace(md.String()),
		"updatedAt":       doc.UpdatedAt.UTC().Format(time.RFC3339),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolCreatePinPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot create pins", true
	}
	if !p.canReadPins() {
		return "this connection's scope does not include Pinboard", true
	}
	var args struct {
		Text string   `json:"text"`
		URL  string   `json:"url"`
		Tags []string `json:"tags"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	text := strings.TrimSpace(args.Text)
	rawURL := strings.TrimSpace(args.URL)
	if text == "" && rawURL == "" {
		return "text or url is required", true
	}

	kind := "text"
	var link *rowePinLinkMetadata
	if rawURL != "" {
		kind = "link"
		link = &rowePinLinkMetadata{
			URLString: rawURL,
			Domain:    domainFromURL(rawURL),
		}
	}
	var manualTags []string
	seen := map[string]bool{}
	for _, t := range args.Tags {
		n := normalizePinTag(t)
		if n != "" && !seen[n] {
			seen[n] = true
			manualTags = append(manualTags, n)
		}
	}
	if manualTags == nil {
		manualTags = []string{}
	}
	now := time.Now().UTC()
	pinID := pinDocPrefix + strings.ToLower(crypto.NewID())
	title := text
	if title == "" && link != nil {
		title = link.Domain
	}
	if len(title) > 80 {
		title = title[:80] + "…"
	}
	meta := rowePinMetadata{
		Kind:              kind,
		Text:              text,
		Attachments:       []rowePinAttachment{},
		Link:              link,
		AutoTags:          []string{},
		ManualTags:        manualTags,
		DismissedAutoTags: []string{},
		SortOrder:         float64(now.UnixNano()) / 1e9,
		CreatedAt:         now,
	}
	doc := &model.SyncDocument{
		ID:          pinID,
		UserID:      p.UserID,
		SpaceID:     "default-space",
		Title:       title,
		IsLocked:    false,
		PayloadJSON: encodePinPayload(meta),
		UpdatedAt:   now,
	}
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to create pin: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":        true,
		"id":        saved.ID,
		"title":     saved.Title,
		"kind":      kind,
		"tags":      manualTags,
		"updatedAt": saved.UpdatedAt.UTC().Format(time.RFC3339),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolUpdatePinPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot update pins", true
	}
	if !p.canReadPins() {
		return "this connection's scope does not include Pinboard", true
	}
	var args struct {
		ID         string   `json:"id"`
		Text       *string  `json:"text"`
		AddTags    []string `json:"add_tags"`
		RemoveTags []string `json:"remove_tags"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.ID) == "" {
		return "id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, strings.TrimSpace(args.ID))
	if err != nil || doc == nil || !isPinboardDocument(doc) {
		return "pin not found", true
	}
	if doc.IsLocked {
		return "cannot update PIN-locked pin via MCP", true
	}
	env := decodePinMetadata(doc.PayloadJSON)
	if env.PinMetadata == nil {
		return "pin metadata unavailable", true
	}
	meta := *env.PinMetadata
	if args.Text != nil {
		meta.Text = strings.TrimSpace(*args.Text)
		if meta.Text != "" {
			doc.Title = meta.Text
			if len(doc.Title) > 80 {
				doc.Title = doc.Title[:80] + "…"
			}
		}
	}
	for _, raw := range args.AddTags {
		n := normalizePinTag(raw)
		if n == "" {
			continue
		}
		found := false
		for _, existing := range meta.ManualTags {
			if normalizePinTag(existing) == n {
				found = true
				break
			}
		}
		if !found {
			meta.ManualTags = append(meta.ManualTags, n)
		}
	}
	for _, raw := range args.RemoveTags {
		n := normalizePinTag(raw)
		if n == "" {
			continue
		}
		var nextManual []string
		for _, existing := range meta.ManualTags {
			if normalizePinTag(existing) != n {
				nextManual = append(nextManual, existing)
			}
		}
		meta.ManualTags = nextManual
		var nextAuto []string
		for _, existing := range meta.AutoTags {
			if normalizePinTag(existing) == n {
				meta.DismissedAutoTags = append(meta.DismissedAutoTags, n)
			} else {
				nextAuto = append(nextAuto, existing)
			}
		}
		meta.AutoTags = nextAuto
	}
	doc.PayloadJSON = encodePinPayload(meta)
	doc.UserID = p.UserID
	doc.UpdatedAt = time.Now().UTC()
	saved, err := h.store.UpsertDocument(ctx, doc)
	if err != nil {
		return "failed to update pin: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, saved.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":        true,
		"id":        saved.ID,
		"title":     saved.Title,
		"tags":      effectivePinTags(&meta),
		"updatedAt": saved.UpdatedAt.UTC().Format(time.RFC3339),
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolDeletePinPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot delete pins", true
	}
	if !p.canReadPins() {
		return "this connection's scope does not include Pinboard", true
	}
	var args struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.ID) == "" {
		return "id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, strings.TrimSpace(args.ID))
	if err != nil || doc == nil || !isPinboardDocument(doc) {
		return "pin not found", true
	}
	doc.IsTrashed = true
	doc.UserID = p.UserID
	doc.UpdatedAt = time.Now().UTC()
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to trash pin: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, doc.ID)
	return fmt.Sprintf(`{"ok":true,"id":"%s","trashed":true}`, doc.ID), false
}

// MARK: - Habit Card Tools

func decodeHabitMetadata(payloadJSON string) roweHabitEnvelope {
	var env roweHabitEnvelope
	trimmed := strings.TrimSpace(payloadJSON)
	if strings.HasPrefix(trimmed, "{") {
		_ = json.Unmarshal([]byte(trimmed), &env)
	}
	return env
}

func isHabitCardDocument(d *model.SyncDocument) bool {
	if d == nil {
		return false
	}
	if strings.HasPrefix(d.ID, habitDocPrefix) {
		return true
	}
	if !strings.Contains(d.PayloadJSON, `"isHabitCard"`) {
		return false
	}
	return decodeHabitMetadata(d.PayloadJSON).IsHabitCard
}

func encodeHabitPayload(meta roweHabitMetadata) string {
	if meta.WeekdayEntries == nil {
		meta.WeekdayEntries = map[string]string{}
	}
	if meta.CycleEntries == nil {
		meta.CycleEntries = []string{}
	}
	if meta.Logs == nil {
		meta.Logs = map[string]roweHabitDayLog{}
	}
	env := map[string]any{
		"blocks":        []any{},
		"isHabitCard":   true,
		"habitMetadata": meta,
	}
	b, _ := json.Marshal(env)
	return string(b)
}

func normalizeHabitRotationMode(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "weekdays", "weekday", "weekly":
		return "Weekdays"
	case "cycle", "nday", "n-day":
		return "Cycle"
	default:
		return "Daily"
	}
}

func normalizeWeekdayEntries(raw map[string]string) map[string]string {
	out := map[string]string{}
	for k, v := range raw {
		val := strings.TrimSpace(v)
		if val == "" {
			continue
		}
		switch strings.ToLower(strings.TrimSpace(k)) {
		case "1", "sun", "sunday":
			out["1"] = val
		case "2", "mon", "monday":
			out["2"] = val
		case "3", "tue", "tues", "tuesday":
			out["3"] = val
		case "4", "wed", "wednesday":
			out["4"] = val
		case "5", "thu", "thur", "thurs", "thursday":
			out["5"] = val
		case "6", "fri", "friday":
			out["6"] = val
		case "7", "sat", "saturday":
			out["7"] = val
		}
	}
	return out
}

func resolveHabitContentForDate(meta *roweHabitMetadata, target time.Time) string {
	if meta == nil {
		return ""
	}
	switch meta.RotationMode {
	case "Weekdays":
		// Go time.Weekday: Sunday=0..Saturday=6 -> Rowe Calendar weekday: "1"=Sun.."7"=Sat
		key := fmt.Sprintf("%d", int(target.Weekday())+1)
		if v := strings.TrimSpace(meta.WeekdayEntries[key]); v != "" {
			return v
		}
		return strings.TrimSpace(meta.DailyContent)
	case "Cycle":
		n := len(meta.CycleEntries)
		if n > 0 {
			anchor, err := time.Parse("2006-01-02", strings.TrimSpace(meta.CycleAnchorDateKey))
			if err != nil {
				anchor = time.Date(meta.CreatedAt.Year(), meta.CreatedAt.Month(), meta.CreatedAt.Day(), 0, 0, 0, 0, time.UTC)
			}
			targetUTC := time.Date(target.Year(), target.Month(), target.Day(), 0, 0, 0, 0, time.UTC)
			anchorUTC := time.Date(anchor.Year(), anchor.Month(), anchor.Day(), 0, 0, 0, 0, time.UTC)
			dayDiff := int(targetUTC.Sub(anchorUTC).Hours() / 24)
			idx := ((dayDiff % n) + n) % n
			if v := strings.TrimSpace(meta.CycleEntries[idx]); v != "" {
				return v
			}
		}
		return strings.TrimSpace(meta.DailyContent)
	default:
		return strings.TrimSpace(meta.DailyContent)
	}
}

func (h *MCPHandler) toolListHabitsPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canReadTasks() {
		return "this connection cannot access tasks or habits", true
	}
	var args struct {
		Date  string `json:"date"`
		Query string `json:"query"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	dateKey, targetDate := resolveDateKey(args.Date)
	q := strings.ToLower(strings.TrimSpace(args.Query))

	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "failed to list habits: " + err.Error(), true
	}

	type habitOut struct {
		ID                 string            `json:"id"`
		Title              string            `json:"title"`
		RotationMode       string            `json:"rotationMode"`
		Date               string            `json:"date"`
		ResolvedContent    string            `json:"resolvedContent"`
		Completed          bool              `json:"completed"`
		Note               string            `json:"note,omitempty"`
		DailyContent       string            `json:"dailyContent,omitempty"`
		WeekdayEntries     map[string]string `json:"weekdayEntries,omitempty"`
		CycleEntries       []string          `json:"cycleEntries,omitempty"`
		CycleAnchorDateKey string            `json:"cycleAnchorDateKey,omitempty"`
		SortOrder          float64           `json:"sortOrder"`
		UpdatedAt          string            `json:"updatedAt"`
	}

	var out []habitOut
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked || !isHabitCardDocument(d) {
			continue
		}
		env := decodeHabitMetadata(d.PayloadJSON)
		if env.HabitMetadata == nil {
			continue
		}
		meta := env.HabitMetadata
		resolved := resolveHabitContentForDate(meta, targetDate)
		dayLog := meta.Logs[dateKey]
		if q != "" {
			var parts []string
			parts = append(parts, meta.Title, resolved, dayLog.Note, meta.DailyContent)
			for _, v := range meta.WeekdayEntries {
				parts = append(parts, v)
			}
			parts = append(parts, meta.CycleEntries...)
			if !strings.Contains(strings.ToLower(strings.Join(parts, " ")), q) {
				continue
			}
		}
		title := strings.TrimSpace(meta.Title)
		if title == "" {
			title = d.Title
		}
		out = append(out, habitOut{
			ID:                 d.ID,
			Title:              title,
			RotationMode:       meta.RotationMode,
			Date:               dateKey,
			ResolvedContent:    resolved,
			Completed:          dayLog.IsCompleted,
			Note:               strings.TrimSpace(dayLog.Note),
			DailyContent:       meta.DailyContent,
			WeekdayEntries:     meta.WeekdayEntries,
			CycleEntries:       meta.CycleEntries,
			CycleAnchorDateKey: meta.CycleAnchorDateKey,
			SortOrder:          meta.SortOrder,
			UpdatedAt:          d.UpdatedAt.UTC().Format(time.RFC3339),
		})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].SortOrder != out[j].SortOrder {
			return out[i].SortOrder < out[j].SortOrder
		}
		return out[i].ID < out[j].ID
	})
	b, _ := json.MarshalIndent(map[string]any{"date": dateKey, "count": len(out), "habits": out}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolCreateHabitPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() || !p.canReadTasks() {
		return "this connection cannot create habits", true
	}
	var args struct {
		Title           string            `json:"title"`
		RotationMode    string            `json:"rotation_mode"`
		DailyContent    string            `json:"daily_content"`
		WeekdayEntries  map[string]string `json:"weekday_entries"`
		CycleEntries    []string          `json:"cycle_entries"`
		CycleAnchorDate string            `json:"cycle_anchor_date"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.Title) == "" {
		return "title is required", true
	}
	now := time.Now().UTC()
	anchorKey, _ := resolveDateKey(args.CycleAnchorDate)
	mode := normalizeHabitRotationMode(args.RotationMode)
	meta := roweHabitMetadata{
		Title:              strings.TrimSpace(args.Title),
		RotationMode:       mode,
		DailyContent:       strings.TrimSpace(args.DailyContent),
		WeekdayEntries:     normalizeWeekdayEntries(args.WeekdayEntries),
		CycleEntries:       args.CycleEntries,
		CycleAnchorDateKey: anchorKey,
		Logs:               map[string]roweHabitDayLog{},
		SortOrder:          float64(now.Unix()),
		CreatedAt:          now,
	}
	docID := habitDocPrefix + strings.ToLower(crypto.NewID())
	doc := &model.SyncDocument{
		ID:          docID,
		UserID:      p.UserID,
		SpaceID:     "default-space",
		Title:       meta.Title,
		PayloadJSON: encodeHabitPayload(meta),
		UpdatedAt:   now,
	}
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to create habit: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, doc.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":           true,
		"id":           doc.ID,
		"title":        meta.Title,
		"rotationMode": meta.RotationMode,
		"anchorDate":   meta.CycleAnchorDateKey,
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolUpdateHabitPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() || !p.canReadTasks() {
		return "this connection cannot update habits", true
	}
	var args struct {
		ID              string             `json:"id"`
		Title           *string            `json:"title"`
		RotationMode    *string            `json:"rotation_mode"`
		DailyContent    *string            `json:"daily_content"`
		WeekdayEntries  *map[string]string `json:"weekday_entries"`
		CycleEntries    *[]string          `json:"cycle_entries"`
		CycleAnchorDate *string            `json:"cycle_anchor_date"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.ID) == "" {
		return "id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, strings.TrimSpace(args.ID))
	if err != nil || doc == nil || !isHabitCardDocument(doc) {
		return "habit not found", true
	}
	env := decodeHabitMetadata(doc.PayloadJSON)
	if env.HabitMetadata == nil {
		return "habit metadata unavailable", true
	}
	meta := *env.HabitMetadata
	if args.Title != nil && strings.TrimSpace(*args.Title) != "" {
		meta.Title = strings.TrimSpace(*args.Title)
	}
	if args.RotationMode != nil {
		meta.RotationMode = normalizeHabitRotationMode(*args.RotationMode)
	}
	if args.DailyContent != nil {
		meta.DailyContent = strings.TrimSpace(*args.DailyContent)
	}
	if args.WeekdayEntries != nil {
		meta.WeekdayEntries = normalizeWeekdayEntries(*args.WeekdayEntries)
	}
	if args.CycleEntries != nil {
		meta.CycleEntries = *args.CycleEntries
	}
	if args.CycleAnchorDate != nil && strings.TrimSpace(*args.CycleAnchorDate) != "" {
		anchorKey, _ := resolveDateKey(*args.CycleAnchorDate)
		meta.CycleAnchorDateKey = anchorKey
	}
	now := time.Now().UTC()
	doc.UserID = p.UserID
	doc.Title = meta.Title
	doc.PayloadJSON = encodeHabitPayload(meta)
	doc.UpdatedAt = now
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to update habit: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, doc.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":           true,
		"id":           doc.ID,
		"title":        meta.Title,
		"rotationMode": meta.RotationMode,
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolLogHabitPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() || !p.canReadTasks() {
		return "this connection cannot log habits", true
	}
	var args struct {
		ID        string  `json:"id"`
		Date      string  `json:"date"`
		Completed *bool   `json:"completed"`
		Note      *string `json:"note"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.ID) == "" {
		return "id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, strings.TrimSpace(args.ID))
	if err != nil || doc == nil || !isHabitCardDocument(doc) {
		return "habit not found", true
	}
	env := decodeHabitMetadata(doc.PayloadJSON)
	if env.HabitMetadata == nil {
		return "habit metadata unavailable", true
	}
	meta := *env.HabitMetadata
	if meta.Logs == nil {
		meta.Logs = map[string]roweHabitDayLog{}
	}
	dateKey, _ := resolveDateKey(args.Date)
	now := time.Now().UTC()
	entry := meta.Logs[dateKey]
	completed := true
	if args.Completed != nil {
		completed = *args.Completed
	}
	entry.IsCompleted = completed
	if completed {
		if entry.CompletedAt == nil {
			t := now
			entry.CompletedAt = &t
		}
	} else {
		entry.CompletedAt = nil
	}
	if args.Note != nil {
		entry.Note = strings.TrimSpace(*args.Note)
	}
	entry.UpdatedAt = now
	meta.Logs[dateKey] = entry

	doc.UserID = p.UserID
	doc.PayloadJSON = encodeHabitPayload(meta)
	doc.UpdatedAt = now
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to log habit: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, doc.ID)
	b, _ := json.MarshalIndent(map[string]any{
		"ok":        true,
		"id":        doc.ID,
		"date":      dateKey,
		"completed": entry.IsCompleted,
		"note":      entry.Note,
	}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolDeleteHabitPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() || !p.canReadTasks() {
		return "this connection cannot delete habits", true
	}
	var args struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.ID) == "" {
		return "id is required", true
	}
	doc, err := h.store.GetDocument(ctx, p.UserID, strings.TrimSpace(args.ID))
	if err != nil || doc == nil || !isHabitCardDocument(doc) {
		return "habit not found", true
	}
	doc.IsTrashed = true
	doc.UserID = p.UserID
	doc.UpdatedAt = time.Now().UTC()
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to delete habit: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, doc.ID)
	return fmt.Sprintf(`{"ok":true,"id":"%s","trashed":true}`, doc.ID), false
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

func normalizeRepeatFrequency(raw string) string {
	clean := strings.TrimSpace(raw)
	for _, f := range supportedRepeatFrequencies {
		if strings.EqualFold(clean, f) {
			return f
		}
	}
	switch strings.ToLower(clean) {
	case "biweekly":
		return "Every 2 Weeks"
	default:
		return ""
	}
}

func nextRepeatOccurrenceUTC(rule *roweRepeatRule, scheduleDate *time.Time, now time.Time) (string, time.Time) {
	todayStart := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
	base := todayStart
	if scheduleDate != nil {
		s := scheduleDate.UTC()
		sd := time.Date(s.Year(), s.Month(), s.Day(), 0, 0, 0, 0, time.UTC)
		if sd.After(base) {
			base = sd
		}
	}
	var next time.Time
	switch rule.Frequency {
	case "Daily":
		next = base.AddDate(0, 0, 1)
	case "Weekdays":
		next = base.AddDate(0, 0, 1)
		for next.Weekday() == time.Saturday || next.Weekday() == time.Sunday {
			next = next.AddDate(0, 0, 1)
		}
	case "Weekly":
		if rule.WeekdayIndex != nil && *rule.WeekdayIndex >= 1 && *rule.WeekdayIndex <= 7 {
			// Rowe uses Calendar.weekday (1 = Sunday ... 7 = Saturday), Go uses time.Weekday (0 = Sunday ... 6 = Saturday)
			targetWD := time.Weekday(*rule.WeekdayIndex - 1)
			next = base.AddDate(0, 0, 1)
			for i := 0; i < 7 && next.Weekday() != targetWD; i++ {
				next = next.AddDate(0, 0, 1)
			}
		} else {
			next = base.AddDate(0, 0, 7)
		}
	case "Every 2 Weeks":
		next = base.AddDate(0, 0, 14)
	case "Monthly":
		next = base.AddDate(0, 1, 0)
	case "Yearly":
		next = base.AddDate(1, 0, 0)
	default:
		next = base.AddDate(0, 0, 1)
	}
	return next.Format("2006-01-02"), next
}

func normalizeTaskSource(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "teams", "microsoft_teams", "ms_teams":
		return "teams"
	default:
		return ""
	}
}

func parseFlexibleTimestamp(raw string) (*time.Time, bool) {
	clean := strings.TrimSpace(raw)
	if clean == "" {
		return nil, false
	}
	if strings.EqualFold(clean, "none") || strings.EqualFold(clean, "clear") {
		return nil, true
	}
	if t, err := time.Parse(time.RFC3339Nano, clean); err == nil {
		u := t.UTC()
		return &u, true
	}
	if t, err := time.Parse(time.RFC3339, clean); err == nil {
		u := t.UTC()
		return &u, true
	}
	if strings.EqualFold(clean, "today") || strings.EqualFold(clean, "tomorrow") || strings.EqualFold(clean, "yesterday") {
		_, d := resolveDateKey(clean)
		return &d, true
	}
	if d, err := time.Parse("2006-01-02", clean); err == nil {
		u := time.Date(d.Year(), d.Month(), d.Day(), 23, 59, 0, 0, time.UTC)
		return &u, true
	}
	return nil, false
}

func parseFlexibleDayStart(raw string) (*time.Time, bool) {
	clean := strings.TrimSpace(raw)
	if clean == "" {
		return nil, false
	}
	if strings.EqualFold(clean, "none") || strings.EqualFold(clean, "clear") {
		return nil, true
	}
	if t, err := time.Parse(time.RFC3339Nano, clean); err == nil {
		u := t.UTC()
		d := time.Date(u.Year(), u.Month(), u.Day(), 0, 0, 0, 0, time.UTC)
		return &d, true
	}
	if t, err := time.Parse(time.RFC3339, clean); err == nil {
		u := t.UTC()
		d := time.Date(u.Year(), u.Month(), u.Day(), 0, 0, 0, 0, time.UTC)
		return &d, true
	}
	if strings.EqualFold(clean, "today") || strings.EqualFold(clean, "tomorrow") || strings.EqualFold(clean, "yesterday") {
		_, d := resolveDateKey(clean)
		return &d, true
	}
	if d, err := time.Parse("2006-01-02", clean); err == nil {
		u := time.Date(d.Year(), d.Month(), d.Day(), 0, 0, 0, 0, time.UTC)
		return &u, true
	}
	return nil, false
}

func isTaskEffectivelyPinned(meta *roweTaskMeta, ref time.Time) bool {
	if meta == nil {
		return false
	}
	if meta.IsPinned {
		return true
	}
	if meta.AutoPinWithinDays != nil && *meta.AutoPinWithinDays > 0 && meta.DeadlineDate != nil {
		refUTC := ref.UTC()
		refStart := time.Date(refUTC.Year(), refUTC.Month(), refUTC.Day(), 0, 0, 0, 0, time.UTC)
		dueUTC := meta.DeadlineDate.UTC()
		dueStart := time.Date(dueUTC.Year(), dueUTC.Month(), dueUTC.Day(), 0, 0, 0, 0, time.UTC)
		days := int(dueStart.Sub(refStart).Hours() / 24)
		return days < *meta.AutoPinWithinDays
	}
	return false
}

func isDatePastRuleEnd(candidate time.Time, rule *roweRepeatRule) bool {
	if rule == nil || rule.EndDate == nil {
		return false
	}
	c := candidate.UTC()
	e := rule.EndDate.UTC()
	cDay := time.Date(c.Year(), c.Month(), c.Day(), 0, 0, 0, 0, time.UTC)
	eDay := time.Date(e.Year(), e.Month(), e.Day(), 0, 0, 0, 0, time.UTC)
	return cDay.After(eDay)
}

func (h *MCPHandler) toolListTasksPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	var args struct {
		Date             string `json:"date"`
		IncludeCompleted *bool  `json:"include_completed"`
		PinnedOnly       bool   `json:"pinned_only"`
		Source           string `json:"source"`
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
	filterSource := normalizeTaskSource(args.Source)

	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "failed to list tasks: " + err.Error(), true
	}

	type taskOut struct {
		ID                  string `json:"id"`
		DocumentID          string `json:"documentId"`
		Title               string `json:"title"`
		State               string `json:"state"`
		CanceledDate        string `json:"canceledDate,omitempty"`
		OriginDocumentTitle string `json:"originDocumentTitle,omitempty"`
		ScheduleDate        string `json:"scheduleDate,omitempty"`
		DeadlineDate        string `json:"deadlineDate,omitempty"`
		RepeatFrequency     string `json:"repeatFrequency,omitempty"`
		RepeatEndDate       string `json:"repeatEndDate,omitempty"`
		IsPinned            bool   `json:"isPinned"`
		IsEffectivelyPinned bool   `json:"isEffectivelyPinned"`
		AutoPinWithinDays   *int   `json:"autoPinWithinDays,omitempty"`
		Source              string `json:"source,omitempty"`
		ExternalID          string `json:"externalId,omitempty"`
		ExternalURL         string `json:"externalUrl,omitempty"`
		CourseName          string `json:"courseName,omitempty"`
		Notes               string `json:"notes,omitempty"`
	}
	now := time.Now().UTC()
	var tasks []taskOut
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked {
			continue
		}
		if !p.canAccessTaskContainer(d) {
			continue
		}
		blocks := decodeRoweBlocks(d.PayloadJSON)
		for _, blk := range blocks {
			if blk.DeletedAt != nil || (blk.ListStyle != "todo" && blk.Task == nil) {
				continue
			}
			st := 0
			canceledStr := ""
			originDocTitle := ""
			schedStr := ""
			deadlineStr := ""
			notes := ""
			repeatFreq := ""
			repeatEndStr := ""
			isPinned := false
			effPinned := false
			var autoPin *int
			src := ""
			extID := ""
			extURL := ""
			course := ""
			if blk.Task != nil {
				st = blk.Task.State
				if blk.Task.CanceledDate != nil {
					canceledStr = strings.TrimSpace(*blk.Task.CanceledDate)
				}
				originDocTitle = blk.Task.OriginDocumentTitle
				notes = blk.Task.Notes
				isPinned = blk.Task.IsPinned
				effPinned = isTaskEffectivelyPinned(blk.Task, now)
				autoPin = blk.Task.AutoPinWithinDays
				src = normalizeTaskSource(blk.Task.Source)
				extID = blk.Task.ExternalID
				extURL = blk.Task.ExternalURL
				course = blk.Task.CourseName
				if blk.Task.RepeatRule != nil {
					repeatFreq = blk.Task.RepeatRule.Frequency
					if blk.Task.RepeatRule.EndDate != nil {
						repeatEndStr = blk.Task.RepeatRule.EndDate.UTC().Format("2006-01-02")
					}
				}
				if blk.Task.ScheduleDate != nil {
					schedStr = blk.Task.ScheduleDate.UTC().Format("2006-01-02")
				}
				if blk.Task.DeadlineDate != nil {
					deadlineStr = blk.Task.DeadlineDate.UTC().Format(time.RFC3339)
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
			if args.PinnedOnly && !effPinned {
				continue
			}
			if filterSource != "" && src != filterSource {
				continue
			}
			tasks = append(tasks, taskOut{
				ID:                  blk.ID,
				DocumentID:          d.ID,
				Title:               blk.Content,
				State:               taskStateName(st),
				CanceledDate:        canceledStr,
				OriginDocumentTitle: originDocTitle,
				ScheduleDate:        schedStr,
				DeadlineDate:        deadlineStr,
				RepeatFrequency:     repeatFreq,
				RepeatEndDate:       repeatEndStr,
				IsPinned:            isPinned,
				IsEffectivelyPinned: effPinned,
				AutoPinWithinDays:   autoPin,
				Source:              src,
				ExternalID:          extID,
				ExternalURL:         extURL,
				CourseName:          course,
				Notes:               notes,
			})
		}
	}
	b, _ := json.MarshalIndent(map[string]any{"count": len(tasks), "tasks": tasks}, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolCreateTaskPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot create tasks", true
	}
	if p.DocumentScope == scopeSelectedFolders {
		return "Selected Folders connections cannot write to global calendar inbox tasks; update a task inside an allowed folder document instead", true
	}
	var args struct {
		Title             string `json:"title"`
		Date              string `json:"date"`
		DeadlineDate      string `json:"deadline_date"`
		Notes             string `json:"notes"`
		RepeatFrequency   string `json:"repeat_frequency"`
		RepeatEndDate     string `json:"repeat_end_date"`
		IsPinned          bool   `json:"is_pinned"`
		AutoPinWithinDays *int   `json:"auto_pin_within_days"`
		Source            string `json:"source"`
		ExternalID        string `json:"external_id"`
		ExternalURL       string `json:"external_url"`
		CourseName        string `json:"course_name"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.Title) == "" {
		return "title is required", true
	}
	dateKey, dayStart := resolveDateKey(args.Date)
	docID := taskDayDocPrefix + dateKey
	now := time.Now().UTC()

	doc, err := h.store.GetDocument(ctx, p.UserID, docID)
	var blocks []roweBlock
	if err == nil && doc != nil {
		blocks = decodeRoweBlocks(doc.PayloadJSON)
	} else {
		doc = &model.SyncDocument{
			ID:      docID,
			UserID:  p.UserID,
			SpaceID: "default-space",
			Title:   "Tasks · " + dayStart.Format("Jan 2, 2006"),
		}
	}

	var deadlinePtr *time.Time
	if parsed, ok := parseFlexibleTimestamp(args.DeadlineDate); ok {
		deadlinePtr = parsed
	}

	var rule *roweRepeatRule
	if freq := normalizeRepeatFrequency(args.RepeatFrequency); freq != "" {
		var endPtr *time.Time
		if parsed, ok := parseFlexibleDayStart(args.RepeatEndDate); ok {
			endPtr = parsed
		}
		rule = &roweRepeatRule{Frequency: freq, StartDate: &dayStart, EndDate: endPtr}
	}

	var autoPin *int
	if args.AutoPinWithinDays != nil && *args.AutoPinWithinDays > 0 {
		v := *args.AutoPinWithinDays
		autoPin = &v
	}

	maxOrder := float64(now.UnixNano()) / 1e9
	for _, b := range blocks {
		if b.SortOrder != nil && *b.SortOrder >= maxOrder {
			maxOrder = *b.SortOrder + 1.0
		}
	}
	taskMeta := &roweTaskMeta{
		State:             0,
		ScheduleDate:      &dayStart,
		DeadlineDate:      deadlinePtr,
		RepeatRule:        rule,
		Notes:             args.Notes,
		IsInbox:           true,
		IsPinned:          args.IsPinned,
		AutoPinWithinDays: autoPin,
		Source:            normalizeTaskSource(args.Source),
		ExternalID:        strings.TrimSpace(args.ExternalID),
		ExternalURL:       strings.TrimSpace(args.ExternalURL),
		CourseName:        strings.TrimSpace(args.CourseName),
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
		Task:       taskMeta,
		UpdatedAt:  now,
		SortOrder:  &maxOrder,
	}
	blocks = append(blocks, newBlock)
	payloadBytes, _ := json.Marshal(blocks)
	doc.UserID = p.UserID
	doc.IsTrashed = false
	doc.PayloadJSON = string(payloadBytes)
	doc.UpdatedAt = now
	if _, err := h.store.UpsertDocument(ctx, doc); err != nil {
		return "failed to create task: " + err.Error(), true
	}
	h.publishDocEvent(p.UserID, docID)
	resp := map[string]any{
		"ok":                  true,
		"taskId":              newBlock.ID,
		"documentId":          docID,
		"title":               newBlock.Content,
		"scheduleDate":        dateKey,
		"state":               "pending",
		"isPinned":            taskMeta.IsPinned,
		"isEffectivelyPinned": isTaskEffectivelyPinned(taskMeta, now),
	}
	if deadlinePtr != nil {
		resp["deadlineDate"] = deadlinePtr.UTC().Format(time.RFC3339)
	}
	if rule != nil {
		resp["repeatFrequency"] = rule.Frequency
		if rule.EndDate != nil {
			resp["repeatEndDate"] = rule.EndDate.UTC().Format("2006-01-02")
		}
	}
	if taskMeta.Source != "" {
		resp["source"] = taskMeta.Source
	}
	if taskMeta.CourseName != "" {
		resp["courseName"] = taskMeta.CourseName
	}
	b, _ := json.MarshalIndent(resp, "", "  ")
	return string(b), false
}

func (h *MCPHandler) toolUpdateTaskPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot update tasks", true
	}
	var args struct {
		TaskID            string  `json:"task_id"`
		Title             string  `json:"title"`
		Notes             *string `json:"notes"`
		State             string  `json:"state"`
		ScheduleDate      string  `json:"schedule_date"`
		DeadlineDate      *string `json:"deadline_date"`
		RepeatFrequency   string  `json:"repeat_frequency"`
		RepeatEndDate     *string `json:"repeat_end_date"`
		IsPinned          *bool   `json:"is_pinned"`
		AutoPinWithinDays *int    `json:"auto_pin_within_days"`
		Source            *string `json:"source"`
		ExternalID        *string `json:"external_id"`
		ExternalURL       *string `json:"external_url"`
		CourseName        *string `json:"course_name"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.TaskID == "" {
		return "task_id is required", true
	}
	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "failed to load tasks: " + err.Error(), true
	}
	now := time.Now().UTC()
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked || !p.canAccessTaskContainer(d) {
			continue
		}
		blocks := decodeRoweBlocks(d.PayloadJSON)
		rawBlocks, _ := decodeRawBlockSlice(d.PayloadJSON)
		for bi := range blocks {
			if blocks[bi].ID != args.TaskID || blocks[bi].DeletedAt != nil {
				continue
			}
			prevState := 0
			if blocks[bi].Task != nil {
				prevState = blocks[bi].Task.State
			} else {
				blocks[bi].Task = &roweTaskMeta{IsInbox: strings.HasPrefix(d.ID, taskDayDocPrefix)}
			}
			if strings.TrimSpace(args.Title) != "" {
				blocks[bi].Content = strings.TrimSpace(args.Title)
			}
			if args.Notes != nil {
				blocks[bi].Task.Notes = *args.Notes
			}
			if args.DeadlineDate != nil {
				if parsed, ok := parseFlexibleTimestamp(*args.DeadlineDate); ok {
					blocks[bi].Task.DeadlineDate = parsed
				}
			}
			if strings.TrimSpace(args.RepeatFrequency) != "" {
				if strings.EqualFold(strings.TrimSpace(args.RepeatFrequency), "none") {
					blocks[bi].Task.RepeatRule = nil
				} else if freq := normalizeRepeatFrequency(args.RepeatFrequency); freq != "" {
					sched := blocks[bi].Task.ScheduleDate
					if sched == nil {
						_, today := resolveDateKey("today")
						sched = &today
					}
					var prevEnd *time.Time
					if blocks[bi].Task.RepeatRule != nil {
						prevEnd = blocks[bi].Task.RepeatRule.EndDate
					}
					blocks[bi].Task.RepeatRule = &roweRepeatRule{Frequency: freq, StartDate: sched, EndDate: prevEnd}
				}
			}
			if args.RepeatEndDate != nil && blocks[bi].Task.RepeatRule != nil {
				if parsed, ok := parseFlexibleDayStart(*args.RepeatEndDate); ok {
					blocks[bi].Task.RepeatRule.EndDate = parsed
				}
			}
			if args.IsPinned != nil {
				blocks[bi].Task.IsPinned = *args.IsPinned
				if !*args.IsPinned && args.AutoPinWithinDays == nil {
					blocks[bi].Task.AutoPinWithinDays = nil
				}
			}
			if args.AutoPinWithinDays != nil {
				if *args.AutoPinWithinDays <= 0 {
					blocks[bi].Task.AutoPinWithinDays = nil
				} else {
					v := *args.AutoPinWithinDays
					blocks[bi].Task.AutoPinWithinDays = &v
				}
			}
			if args.Source != nil {
				blocks[bi].Task.Source = normalizeTaskSource(*args.Source)
			}
			if args.ExternalID != nil {
				blocks[bi].Task.ExternalID = strings.TrimSpace(*args.ExternalID)
			}
			if args.ExternalURL != nil {
				blocks[bi].Task.ExternalURL = strings.TrimSpace(*args.ExternalURL)
			}
			if args.CourseName != nil {
				blocks[bi].Task.CourseName = strings.TrimSpace(*args.CourseName)
			}
			switch strings.ToLower(strings.TrimSpace(args.State)) {
			case "pending":
				blocks[bi].Task.State = 0
				blocks[bi].Task.CheckedDate = nil
				blocks[bi].Task.CanceledDate = nil
			case "completed":
				blocks[bi].Task.State = 1
				if blocks[bi].Task.CheckedDate == nil {
					blocks[bi].Task.CheckedDate = &now
				}
				blocks[bi].Task.CanceledDate = nil
			case "canceled":
				blocks[bi].Task.State = 2
				if blocks[bi].Task.CheckedDate == nil {
					blocks[bi].Task.CheckedDate = &now
				}
				if blocks[bi].Task.CanceledDate == nil || strings.TrimSpace(*blocks[bi].Task.CanceledDate) == "" {
					canceledStr := now.UTC().Format(time.RFC3339)
					blocks[bi].Task.CanceledDate = &canceledStr
				}
			}
			blocks[bi].UpdatedAt = now

			isTaskDay := strings.HasPrefix(d.ID, taskDayDocPrefix)

			// Handle cross-day reschedule if requested
			if strings.TrimSpace(args.ScheduleDate) != "" && isTaskDay {
				newKey, newDay := resolveDateKey(args.ScheduleDate)
				targetDocID := taskDayDocPrefix + newKey
				blocks[bi].Task.ScheduleDate = &newDay
				if targetDocID != d.ID {
					moved := blocks[bi]
					moved.DocumentID = targetDocID
					blocks[bi].DeletedAt = &now
					blocks[bi].UpdatedAt = now
					if bi < len(rawBlocks) {
						rawBlocks[bi], _ = mergeBlockPatch(rawBlocks[bi], blocks[bi])
					}
					d.UserID = p.UserID
					d.PayloadJSON = encodePayloadWithBlocks(d.PayloadJSON, rawBlocks, true)
					d.UpdatedAt = now
					_, _ = h.store.UpsertDocument(ctx, d)

					targetDoc, tErr := h.store.GetDocument(ctx, p.UserID, targetDocID)
					var targetBlocks []json.RawMessage
					if tErr == nil && targetDoc != nil {
						targetBlocks, _ = decodeRawBlockSlice(targetDoc.PayloadJSON)
					} else {
						targetDoc = &model.SyncDocument{
							ID:      targetDocID,
							UserID:  p.UserID,
							SpaceID: "default-space",
							Title:   "Tasks · " + newDay.Format("Jan 2, 2006"),
						}
					}
					targetBlocks = append(targetBlocks, marshalBlockToRaw(moved))
					targetDoc.UserID = p.UserID
					targetDoc.PayloadJSON = encodePayloadWithBlocks(targetDoc.PayloadJSON, targetBlocks, true)
					targetDoc.UpdatedAt = now
					_, _ = h.store.UpsertDocument(ctx, targetDoc)
					h.publishDocEvent(p.UserID, targetDocID)
					return fmt.Sprintf(`{"ok":true,"taskId":"%s","movedTo":"%s","state":"%s","isPinned":%t}`, moved.ID, newKey, taskStateName(moved.Task.State), moved.Task.IsPinned), false
				}
			}

			if bi < len(rawBlocks) {
				rawBlocks[bi], _ = mergeBlockPatch(rawBlocks[bi], blocks[bi])
			} else {
				rawBlocks = marshalBlocksToRaw(blocks)
			}
			d.UserID = p.UserID
			d.PayloadJSON = encodePayloadWithBlocks(d.PayloadJSON, rawBlocks, isTaskDay)
			d.UpdatedAt = now
			if _, err := h.store.UpsertDocument(ctx, d); err != nil {
				return "failed to save task: " + err.Error(), true
			}
			h.publishDocEvent(p.UserID, d.ID)

			nextTaskID := ""
			nextDayKey := ""
			if prevState != 1 && blocks[bi].Task.State == 1 && blocks[bi].Task.RepeatRule != nil {
				nextTaskID, nextDayKey = h.spawnNextRecurringTask(ctx, p.UserID, d, blocks[bi], now)
			}

			resp := map[string]any{
				"ok":                  true,
				"taskId":              blocks[bi].ID,
				"title":               blocks[bi].Content,
				"state":               taskStateName(blocks[bi].Task.State),
				"isPinned":            blocks[bi].Task.IsPinned,
				"isEffectivelyPinned": isTaskEffectivelyPinned(blocks[bi].Task, now),
			}
			if blocks[bi].Task.CanceledDate != nil && strings.TrimSpace(*blocks[bi].Task.CanceledDate) != "" {
				resp["canceledDate"] = strings.TrimSpace(*blocks[bi].Task.CanceledDate)
			}
			if blocks[bi].Task.OriginDocumentTitle != "" {
				resp["originDocumentTitle"] = blocks[bi].Task.OriginDocumentTitle
			}
			if nextTaskID != "" {
				resp["nextOccurrenceTaskId"] = nextTaskID
				resp["nextOccurrenceDate"] = nextDayKey
			}
			b, _ := json.Marshal(resp)
			return string(b), false
		}
	}
	return "task not found", true
}

func (h *MCPHandler) spawnNextRecurringTask(
	ctx context.Context,
	userID string,
	sourceDoc *model.SyncDocument,
	sourceBlock roweBlock,
	now time.Time,
) (string, string) {
	if sourceBlock.Task == nil || sourceBlock.Task.RepeatRule == nil {
		return "", ""
	}
	nextKey, nextDay := nextRepeatOccurrenceUTC(sourceBlock.Task.RepeatRule, sourceBlock.Task.ScheduleDate, now)
	if isDatePastRuleEnd(nextDay, sourceBlock.Task.RepeatRule) {
		return "", ""
	}

	isHiddenSource := strings.HasPrefix(sourceDoc.ID, taskDayDocPrefix) || sourceBlock.Task.IsInbox
	targetDocID := sourceDoc.ID
	if isHiddenSource {
		targetDocID = taskDayDocPrefix + nextKey
	}

	var targetDoc *model.SyncDocument
	var targetBlocks []roweBlock
	var targetRaw []json.RawMessage
	if existing, err := h.store.GetDocument(ctx, userID, targetDocID); err == nil && existing != nil {
		targetDoc = existing
		targetBlocks = decodeRoweBlocks(existing.PayloadJSON)
		targetRaw, _ = decodeRawBlockSlice(existing.PayloadJSON)
	} else {
		targetDoc = &model.SyncDocument{
			ID:      targetDocID,
			UserID:  userID,
			SpaceID: "default-space",
			Title:   "Tasks · " + nextDay.Format("Jan 2, 2006"),
		}
	}

	// Deduplicate pending occurrence
	for _, b := range targetBlocks {
		if b.DeletedAt != nil || b.Task == nil || b.Task.State != 0 {
			continue
		}
		if sourceBlock.Task.ExternalID != "" && b.Task.ExternalID == sourceBlock.Task.ExternalID {
			return "", ""
		}
		if b.Task.RepeatRule != nil &&
			strings.TrimSpace(b.Content) == strings.TrimSpace(sourceBlock.Content) &&
			b.Task.RepeatRule.Frequency == sourceBlock.Task.RepeatRule.Frequency {
			return "", ""
		}
	}

	maxOrder := float64(now.UnixNano()) / 1e9
	for _, b := range targetBlocks {
		if b.SortOrder != nil && *b.SortOrder >= maxOrder {
			maxOrder = *b.SortOrder + 1.0
		}
	}
	ruleCopy := *sourceBlock.Task.RepeatRule
	if ruleCopy.StartDate == nil {
		ruleCopy.StartDate = &nextDay
	}

	var nextDeadline *time.Time
	if sourceBlock.Task.DeadlineDate != nil {
		if ruleCopy.EndDate != nil {
			d := *sourceBlock.Task.DeadlineDate
			nextDeadline = &d
		} else if sourceBlock.Task.ScheduleDate != nil {
			schedUTC := sourceBlock.Task.ScheduleDate.UTC()
			schedDay := time.Date(schedUTC.Year(), schedUTC.Month(), schedUTC.Day(), 0, 0, 0, 0, time.UTC)
			dueUTC := sourceBlock.Task.DeadlineDate.UTC()
			dueDay := time.Date(dueUTC.Year(), dueUTC.Month(), dueUTC.Day(), 0, 0, 0, 0, time.UTC)
			offset := int(dueDay.Sub(schedDay).Hours() / 24)
			if offset < 0 {
				offset = 0
			}
			shifted := nextDay.AddDate(0, 0, offset)
			nextDeadline = &shifted
		}
	}

	var autoPinCopy *int
	if sourceBlock.Task.AutoPinWithinDays != nil {
		v := *sourceBlock.Task.AutoPinWithinDays
		autoPinCopy = &v
	}

	nextBlk := roweBlock{
		ID:          crypto.NewID(),
		DocumentID:  targetDocID,
		Kind:        "text",
		Content:     sourceBlock.Content,
		TextStyle:   "body",
		ListStyle:   "todo",
		IndentLevel: sourceBlock.IndentLevel,
		Alignment:   "leading",
		Decoration:  "none",
		Color:       "Default",
		Task: &roweTaskMeta{
			State:             0,
			ScheduleDate:      &nextDay,
			DeadlineDate:      nextDeadline,
			RepeatRule:        &ruleCopy,
			Notes:             sourceBlock.Task.Notes,
			IsInbox:           isHiddenSource,
			IsPinned:          sourceBlock.Task.IsPinned,
			AutoPinWithinDays: autoPinCopy,
			Source:              sourceBlock.Task.Source,
			ExternalID:          sourceBlock.Task.ExternalID,
			ExternalURL:         sourceBlock.Task.ExternalURL,
			CourseName:          sourceBlock.Task.CourseName,
			OriginDocumentTitle: sourceBlock.Task.OriginDocumentTitle,
		},
		UpdatedAt: now,
		SortOrder: &maxOrder,
	}
	targetRaw = append(targetRaw, marshalBlockToRaw(nextBlk))
	targetDoc.UserID = userID
	targetDoc.IsTrashed = false
	targetDoc.PayloadJSON = encodePayloadWithBlocks(targetDoc.PayloadJSON, targetRaw, strings.HasPrefix(targetDocID, taskDayDocPrefix))
	targetDoc.UpdatedAt = now
	if _, err := h.store.UpsertDocument(ctx, targetDoc); err == nil {
		h.publishDocEvent(userID, targetDocID)
		return nextBlk.ID, nextKey
	}
	return "", ""
}

func (h *MCPHandler) toolDeleteTaskPolicy(ctx context.Context, p accessPolicy, rawArgs json.RawMessage) (string, bool) {
	if !p.canWrite() {
		return "this connection is Read Only and cannot delete tasks", true
	}
	var args struct {
		TaskID string `json:"task_id"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || args.TaskID == "" {
		return "task_id is required", true
	}
	docs, err := h.store.ListDocumentsSince(ctx, p.UserID, time.Time{})
	if err != nil {
		return "failed to load tasks: " + err.Error(), true
	}
	now := time.Now().UTC()
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || d.IsLocked || !p.canAccessTaskContainer(d) {
			continue
		}
		blocks := decodeRoweBlocks(d.PayloadJSON)
		rawBlocks, _ := decodeRawBlockSlice(d.PayloadJSON)
		for bi := range blocks {
			if blocks[bi].ID == args.TaskID && blocks[bi].DeletedAt == nil {
				blocks[bi].DeletedAt = &now
				blocks[bi].UpdatedAt = now
				if bi < len(rawBlocks) {
					rawBlocks[bi], _ = mergeBlockPatch(rawBlocks[bi], blocks[bi])
				} else {
					rawBlocks = marshalBlocksToRaw(blocks)
				}
				d.UserID = p.UserID
				d.PayloadJSON = encodePayloadWithBlocks(d.PayloadJSON, rawBlocks, strings.HasPrefix(d.ID, taskDayDocPrefix))
				d.UpdatedAt = now
				if _, err := h.store.UpsertDocument(ctx, d); err != nil {
					return "failed to delete task: " + err.Error(), true
				}
				h.publishDocEvent(p.UserID, d.ID)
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

// MARK: - Lossless Payload Envelope & Block Helpers

func decodeRawBlockSlice(payloadJSON string) ([]json.RawMessage, map[string]json.RawMessage) {
	trimmed := strings.TrimSpace(payloadJSON)
	if trimmed == "" {
		return nil, nil
	}
	if strings.HasPrefix(trimmed, "[") {
		var rawBlocks []json.RawMessage
		_ = json.Unmarshal([]byte(trimmed), &rawBlocks)
		return rawBlocks, nil
	}
	var env map[string]json.RawMessage
	if err := json.Unmarshal([]byte(trimmed), &env); err != nil {
		return nil, nil
	}
	var rawBlocks []json.RawMessage
	if bRaw, ok := env["blocks"]; ok {
		_ = json.Unmarshal(bRaw, &rawBlocks)
	}
	return rawBlocks, env
}

func decodeClassMetadata(payloadJSON string) roweClassMeta {
	var meta roweClassMeta
	if !strings.Contains(payloadJSON, `"isClassDocument"`) &&
		!strings.Contains(payloadJSON, `"classCardStyle"`) &&
		!strings.Contains(payloadJSON, `"lastClassPageDateKey"`) {
		return meta
	}
	trimmed := strings.TrimSpace(payloadJSON)
	if strings.HasPrefix(trimmed, "{") {
		_ = json.Unmarshal([]byte(trimmed), &meta)
	}
	return meta
}

func decodeHierarchyMetadata(payloadJSON string) roweHierarchyMeta {
	var meta roweHierarchyMeta
	if !strings.Contains(payloadJSON, `"parentDocumentId"`) &&
		!strings.Contains(payloadJSON, `"parentBlockId"`) {
		return meta
	}
	trimmed := strings.TrimSpace(payloadJSON)
	if strings.HasPrefix(trimmed, "{") {
		_ = json.Unmarshal([]byte(trimmed), &meta)
	}
	return meta
}

func countSubpageBlocks(blocks []roweBlock) int {
	count := 0
	for _, blk := range blocks {
		if blk.DeletedAt != nil {
			continue
		}
		if blk.TextStyle == "pageRegular" || blk.TextStyle == "pageCard" || strings.TrimSpace(blk.SubdocumentID) != "" {
			count++
		}
	}
	return count
}

// countSubpagesForDocument computes exact subpage_count for a single document without
// unmarshaling unrelated multi-MB documents in the workspace.
func countSubpagesForDocument(targetID string, targetBlocks []roweBlock, allDocs []model.SyncDocument) int {
	inactiveIDs := make(map[string]bool, 16)
	for i := range allDocs {
		if allDocs[i].DeletedAt != nil || allDocs[i].IsTrashed {
			inactiveIDs[allDocs[i].ID] = true
		}
	}
	refs := map[string]bool{}
	anon := 0
	for _, blk := range targetBlocks {
		if blk.DeletedAt != nil {
			continue
		}
		if blk.TextStyle == "pageRegular" || blk.TextStyle == "pageCard" || strings.TrimSpace(blk.SubdocumentID) != "" {
			if sid := strings.TrimSpace(blk.SubdocumentID); sid != "" {
				if !inactiveIDs[sid] {
					refs[sid] = true
				}
			} else {
				anon++
			}
		}
	}
	for i := range allDocs {
		d := &allDocs[i]
		if d.ID == targetID || d.DeletedAt != nil || d.IsTrashed || strings.HasPrefix(d.ID, taskDayDocPrefix) || isPinboardDocument(d) || isHabitCardDocument(d) {
			continue
		}
		if !strings.Contains(d.PayloadJSON, targetID) {
			continue
		}
		hier := decodeHierarchyMetadata(d.PayloadJSON)
		if strings.TrimSpace(hier.ParentDocumentID) == targetID {
			refs[d.ID] = true
		}
	}
	return len(refs) + anon
}

func buildSubpageCounts(docs []model.SyncDocument) map[string]int {
	inactiveIDs := map[string]bool{}
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed {
			inactiveIDs[d.ID] = true
		}
	}
	sets := map[string]map[string]bool{}
	anon := map[string]int{}
	addRef := func(parentID, childID string) {
		if parentID == "" || childID == "" || inactiveIDs[childID] {
			return
		}
		if sets[parentID] == nil {
			sets[parentID] = map[string]bool{}
		}
		sets[parentID][childID] = true
	}
	for i := range docs {
		d := &docs[i]
		if d.DeletedAt != nil || d.IsTrashed || strings.HasPrefix(d.ID, taskDayDocPrefix) || isPinboardDocument(d) || isHabitCardDocument(d) {
			continue
		}
		hier := decodeHierarchyMetadata(d.PayloadJSON)
		if pid := strings.TrimSpace(hier.ParentDocumentID); pid != "" {
			addRef(pid, d.ID)
		}
		if !d.IsLocked &&
			(strings.Contains(d.PayloadJSON, `"pageRegular"`) ||
				strings.Contains(d.PayloadJSON, `"pageCard"`) ||
				strings.Contains(d.PayloadJSON, `"subdocumentId"`)) {
			for _, blk := range decodeRoweBlocks(d.PayloadJSON) {
				if blk.DeletedAt != nil {
					continue
				}
				if blk.TextStyle == "pageRegular" || blk.TextStyle == "pageCard" || strings.TrimSpace(blk.SubdocumentID) != "" {
					if sid := strings.TrimSpace(blk.SubdocumentID); sid != "" {
						addRef(d.ID, sid)
					} else {
						anon[d.ID]++
					}
				}
			}
		}
	}
	counts := make(map[string]int, len(sets)+len(anon))
	for pid, s := range sets {
		counts[pid] = len(s)
	}
	for pid, c := range anon {
		counts[pid] += c
	}
	return counts
}

// normalizeClassPayloadForSync ensures classCardStyle always serializes all 5 fields
// (courseCode, subtitle, pattern, surface, showSolidBevel) so existing DB rows created
// before omitempty removal decode cleanly on all iOS/macOS client versions.
func normalizeClassPayloadForSync(payloadJSON string) string {
	trimmed := strings.TrimSpace(payloadJSON)
	if !strings.HasPrefix(trimmed, "{") || !strings.Contains(trimmed, `"isClassDocument"`) || !strings.Contains(trimmed, `"classCardStyle"`) {
		return payloadJSON
	}
	// Fast no-op path: if all 5 required keys are already present and neither pattern nor surface is empty,
	// avoid unmarshaling and re-marshaling multi-MB class document payloads on every sync read.
	if strings.Contains(trimmed, `"courseCode"`) &&
		strings.Contains(trimmed, `"subtitle"`) &&
		strings.Contains(trimmed, `"pattern"`) &&
		strings.Contains(trimmed, `"surface"`) &&
		strings.Contains(trimmed, `"showSolidBevel"`) &&
		!strings.Contains(trimmed, `"pattern":""`) &&
		!strings.Contains(trimmed, `"surface":""`) {
		return payloadJSON
	}
	var env map[string]json.RawMessage
	if err := json.Unmarshal([]byte(trimmed), &env); err != nil {
		return payloadJSON
	}
	styleRaw, ok := env["classCardStyle"]
	if !ok {
		return payloadJSON
	}
	var style roweClassCardStyle
	if err := json.Unmarshal(styleRaw, &style); err != nil {
		return payloadJSON
	}
	needsRewrite := false
	if style.Pattern == "" {
		style.Pattern = "Stacked Pages"
		needsRewrite = true
	}
	if style.Surface == "" {
		style.Surface = "Adaptive"
		needsRewrite = true
	}
	if !needsRewrite {
		var rawFields map[string]json.RawMessage
		if err := json.Unmarshal(styleRaw, &rawFields); err == nil {
			if _, ok1 := rawFields["courseCode"]; ok1 {
				if _, ok2 := rawFields["subtitle"]; ok2 {
					if _, ok3 := rawFields["pattern"]; ok3 {
						if _, ok4 := rawFields["surface"]; ok4 {
							if _, ok5 := rawFields["showSolidBevel"]; ok5 {
								return payloadJSON
							}
						}
					}
				}
			}
		}
	}
	normalizedStyle, err := json.Marshal(style)
	if err != nil {
		return payloadJSON
	}
	env["classCardStyle"] = json.RawMessage(normalizedStyle)
	out, err := json.Marshal(env)
	if err != nil {
		return payloadJSON
	}
	return string(out)
}

func decodeRoweBlocks(payloadJSON string) []roweBlock {
	trimmed := strings.TrimSpace(payloadJSON)
	if trimmed == "" {
		return nil
	}
	if strings.HasPrefix(trimmed, "[") {
		var blocks []roweBlock
		if err := json.Unmarshal([]byte(trimmed), &blocks); err == nil {
			return blocks
		}
		return nil
	}
	if strings.HasPrefix(trimmed, "{") {
		var env struct {
			Blocks []roweBlock `json:"blocks"`
		}
		if err := json.Unmarshal([]byte(trimmed), &env); err == nil {
			return env.Blocks
		}
	}
	return nil
}

func marshalBlockToRaw(blk roweBlock) json.RawMessage {
	b, _ := json.Marshal(blk)
	return json.RawMessage(b)
}

func marshalBlocksToRaw(blocks []roweBlock) []json.RawMessage {
	out := make([]json.RawMessage, 0, len(blocks))
	for _, blk := range blocks {
		out = append(out, marshalBlockToRaw(blk))
	}
	return out
}

func mergeBlockPatch(origRaw json.RawMessage, updated roweBlock) (json.RawMessage, error) {
	var m map[string]any
	if err := json.Unmarshal(origRaw, &m); err != nil {
		return marshalBlockToRaw(updated), nil
	}
	m["id"] = updated.ID
	m["documentId"] = updated.DocumentID
	m["content"] = updated.Content
	m["updatedAt"] = updated.UpdatedAt
	if updated.DeletedAt != nil {
		m["deletedAt"] = updated.DeletedAt
	} else {
		delete(m, "deletedAt")
	}
	if updated.Task != nil {
		m["task"] = updated.Task
	}
	b, err := json.Marshal(m)
	if err != nil {
		return nil, err
	}
	return json.RawMessage(b), nil
}

// encodePayloadWithBlocks preserves the document's existing style/envelope object if present
// and writes the WorkspaceStore-compatible {"blocks": [...], "style": ...} format for regular documents.
func encodePayloadWithBlocks(existingPayloadJSON string, blocksRaw []json.RawMessage, isTaskDay bool) string {
	if blocksRaw == nil {
		blocksRaw = []json.RawMessage{}
	}
	blocksBytes, _ := json.Marshal(blocksRaw)
	if isTaskDay {
		return string(blocksBytes)
	}
	_, env := decodeRawBlockSlice(existingPayloadJSON)
	if env == nil {
		env = map[string]json.RawMessage{}
	}
	env["blocks"] = json.RawMessage(blocksBytes)
	out, _ := json.Marshal(env)
	return string(out)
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
		case "image":
			cap := strings.TrimSpace(blk.Content)
			if cap == "" {
				cap = "Photo"
			}
			b.WriteString(fmt.Sprintf("%s![%s](rowe://image/%s)\n", indent, cap, blk.ID))
		case "audio":
			title := strings.TrimSpace(blk.Content)
			if title == "" {
				title = "Voice Note"
			}
			secs := 0
			if blk.AudioDurationSeconds != nil {
				secs = int(*blk.AudioDurationSeconds + 0.5)
			}
			b.WriteString(fmt.Sprintf("%s[Voice Note: %s (%02d:%02d)](rowe://audio/%s)\n", indent, title, secs/60, secs%60, blk.ID))
		case "code":
			b.WriteString("```")
			b.WriteString(blk.CodeLanguage)
			b.WriteString("\n")
			b.WriteString(blk.Content)
			b.WriteString("\n```\n\n")
		case "table":
			if blk.TableData != nil && len(blk.TableData.Cells) > 0 {
				for idx, row := range blk.TableData.Cells {
					vals := make([]string, 0, len(row))
					for _, cell := range row {
						vals = append(vals, cell.RawContent)
					}
					b.WriteString(indent + "| " + strings.Join(vals, " | ") + " |\n")
					if idx == 0 {
						seps := make([]string, len(row))
						for i := range seps {
							seps[i] = "---"
						}
						b.WriteString(indent + "| " + strings.Join(seps, " | ") + " |\n")
					}
				}
				b.WriteString("\n")
			}
		case "url":
			label := strings.TrimSpace(blk.Content)
			u := strings.TrimSpace(blk.URLString)
			if label == "" && u != "" {
				b.WriteString(indent + u + "\n")
			} else if u == "" {
				b.WriteString(indent + label + "\n")
			} else {
				b.WriteString(fmt.Sprintf("%s[%s](%s)\n", indent, label, u))
			}
		case "objectList":
			if blk.CollectionData != nil {
				col := blk.CollectionData
				colTitle := strings.TrimSpace(col.Title)
				if colTitle == "" {
					colTitle = "Collection"
				}
				b.WriteString(fmt.Sprintf("%s### %s\n", indent, colTitle))
				if len(col.Columns) > 0 {
					headers := make([]string, 0, len(col.Columns))
					seps := make([]string, 0, len(col.Columns))
					for _, c := range col.Columns {
						headers = append(headers, c.Title)
						seps = append(seps, "---")
					}
					b.WriteString(indent + "| " + strings.Join(headers, " | ") + " |\n")
					b.WriteString(indent + "| " + strings.Join(seps, " | ") + " |\n")
					for _, row := range col.Rows {
						vals := make([]string, 0, len(col.Columns))
						for _, c := range col.Columns {
							vals = append(vals, row.Values[c.ID])
						}
						b.WriteString(indent + "| " + strings.Join(vals, " | ") + " |\n")
					}
				}
				b.WriteString("\n")
			}
		case "file", "video", "drawing", "object", "whiteboard":
			label := strings.TrimSpace(blk.FileName)
			if label == "" {
				label = strings.TrimSpace(blk.Content)
			}
			if label == "" {
				label = blk.Kind
			}
			kindLabel := strings.ToUpper(blk.Kind[:1]) + blk.Kind[1:]
			b.WriteString(fmt.Sprintf("%s[%s: %s]\n", indent, kindLabel, label))
		default:
			if blk.TextStyle == "pageRegular" || blk.TextStyle == "pageCard" || strings.TrimSpace(blk.SubdocumentID) != "" {
				subTitle := strings.TrimSpace(blk.Content)
				if subTitle == "" {
					subTitle = "Untitled Page"
				}
				if sid := strings.TrimSpace(blk.SubdocumentID); sid != "" {
					kindLabel := ""
					if blk.TextStyle == "pageCard" {
						kindLabel = " _(Card)_"
					}
					b.WriteString(fmt.Sprintf("%s- [%s](rowe://doc/%s)%s\n", indent, subTitle, sid, kindLabel))
				} else {
					b.WriteString(fmt.Sprintf("%s## %s\n", indent, subTitle))
				}
				continue
			}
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
			if blk.ListStyle == "todo" && blk.Task != nil {
				var tags []string
				if isTaskEffectivelyPinned(blk.Task, time.Now().UTC()) {
					tags = append(tags, "Pinned")
				}
				if normalizeTaskSource(blk.Task.Source) == "teams" {
					tags = append(tags, "Teams")
				}
				if blk.Task.DeadlineDate != nil {
					tags = append(tags, "Due "+blk.Task.DeadlineDate.UTC().Format("2006-01-02"))
				}
				if len(tags) > 0 {
					b.WriteString(" _(" + strings.Join(tags, " · ") + ")_")
				}
			}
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
