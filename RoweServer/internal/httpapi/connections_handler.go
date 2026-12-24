package httpapi

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"

	"rowe-server/internal/config"
	"rowe-server/internal/crypto"
	"rowe-server/internal/middleware"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

const (
	connKindMCP = "MCP"
	connKindAPI = "API"

	scopeAllDocuments    = "All Documents"
	scopeTasksOnly       = "Tasks Only"
	scopePinboardOnly    = "Pinboard Only"
	scopeSelectedFolders = "Selected Folders"

	permReadOnly     = "Read Only"
	permReadAndWrite = "Read and Write"

	accessPublic = "Public"
	accessToken  = "Token Required"
	accessOAuth  = "OAuth (Sign-In Required)"
)

// accessPolicy encapsulates the resolved user and connection permission/scope rules
// for both MCP endpoints (/mcp, /mcp/c/{key}) and scoped REST API endpoints (/api/v1/ext/c/{key}).
type accessPolicy struct {
	UserID            string
	Connection        *model.Connection
	DocumentScope     string
	SelectedFolderIDs map[string]bool
	ReadOnly          bool
}

func fullUserPolicy(userID string) accessPolicy {
	return accessPolicy{
		UserID:            userID,
		Connection:        nil,
		DocumentScope:     scopeAllDocuments,
		SelectedFolderIDs: nil,
		ReadOnly:          false,
	}
}

func policyFromConnection(c *model.Connection) accessPolicy {
	scope := normalizeDocumentScope(c.DocumentScope)
	folderMap := make(map[string]bool, len(c.SelectedFolderIDs))
	for _, id := range c.SelectedFolderIDs {
		if strings.TrimSpace(id) != "" {
			folderMap[id] = true
		}
	}
	return accessPolicy{
		UserID:            c.UserID,
		Connection:        c,
		DocumentScope:     scope,
		SelectedFolderIDs: folderMap,
		ReadOnly:          normalizePermission(c.Permission) == permReadOnly,
	}
}

func (p accessPolicy) canReadDocuments() bool {
	return p.DocumentScope != scopeTasksOnly && p.DocumentScope != scopePinboardOnly
}

func (p accessPolicy) canReadPins() bool {
	return p.DocumentScope == scopeAllDocuments || p.DocumentScope == scopePinboardOnly
}

func (p accessPolicy) canReadTasks() bool {
	return p.DocumentScope != scopePinboardOnly
}

func (p accessPolicy) canWrite() bool {
	return !p.ReadOnly
}

func (p accessPolicy) canAccessDocument(d *model.SyncDocument) bool {
	isTaskDay := strings.HasPrefix(d.ID, taskDayDocPrefix)
	isPin := strings.HasPrefix(d.ID, pinDocPrefix) || decodePinMetadata(d.PayloadJSON).IsPinboardItem
	switch p.DocumentScope {
	case scopeTasksOnly:
		return isTaskDay
	case scopePinboardOnly:
		return isPin
	case scopeSelectedFolders:
		if isTaskDay || isPin {
			return false
		}
		return d.FolderID != "" && p.SelectedFolderIDs[d.FolderID]
	default:
		return true
	}
}

func (p accessPolicy) canAccessTaskContainer(d *model.SyncDocument) bool {
	if p.DocumentScope == scopePinboardOnly {
		return false
	}
	isTaskDay := strings.HasPrefix(d.ID, taskDayDocPrefix)
	switch p.DocumentScope {
	case scopeSelectedFolders:
		if isTaskDay {
			return false
		}
		return d.FolderID != "" && p.SelectedFolderIDs[d.FolderID]
	default:
		return true
	}
}

func (p accessPolicy) canAccessFolder(folderID string) bool {
	if p.DocumentScope == scopeTasksOnly || p.DocumentScope == scopePinboardOnly {
		return false
	}
	if p.DocumentScope == scopeSelectedFolders {
		return p.SelectedFolderIDs[folderID]
	}
	return true
}

func (p accessPolicy) defaultTargetFolderID(requested string) (string, error) {
	if p.DocumentScope == scopeTasksOnly {
		return "", errors.New("this connection has 'Tasks Only' scope and cannot access or create documents")
	}
	if p.DocumentScope == scopeSelectedFolders {
		if len(p.SelectedFolderIDs) == 0 {
			return "", errors.New("this connection uses 'Selected Folders' scope, but no folders are selected yet")
		}
		if requested != "" {
			if !p.SelectedFolderIDs[requested] {
				return "", errors.New("requested folder_id is outside this connection's Selected Folders scope")
			}
			return requested, nil
		}
		// Pick deterministic single folder if exactly one is allowed, otherwise first sorted ID.
		var first string
		for id := range p.SelectedFolderIDs {
			if first == "" || id < first {
				first = id
			}
		}
		return first, nil
	}
	return requested, nil
}

func normalizeKind(raw string) string {
	if strings.EqualFold(strings.TrimSpace(raw), connKindAPI) {
		return connKindAPI
	}
	return connKindMCP
}

func normalizeDocumentScope(raw string) string {
	switch strings.TrimSpace(raw) {
	case scopeTasksOnly, "All Daily Notes and Tasks":
		return scopeTasksOnly
	case scopePinboardOnly:
		return scopePinboardOnly
	case scopeSelectedFolders:
		return scopeSelectedFolders
	default:
		return scopeAllDocuments
	}
}

func normalizePermission(raw string) string {
	if strings.TrimSpace(raw) == permReadOnly {
		return permReadOnly
	}
	return permReadAndWrite
}

func normalizeAccessMode(raw string) string {
	switch strings.TrimSpace(raw) {
	case accessPublic:
		return accessPublic
	case accessOAuth, "Local Only":
		return accessOAuth
	default:
		return accessToken
	}
}

func computeConnectionURL(origin string, c model.Connection) string {
	base := strings.TrimRight(origin, "/")
	isAPI := normalizeKind(c.Kind) == connKindAPI
	switch normalizeAccessMode(c.AccessMode) {
	case accessPublic:
		if isAPI {
			return base + "/api/v1/ext/c/" + c.EndpointSlug
		}
		return base + "/mcp/c/" + c.EndpointSlug
	case accessToken:
		if isAPI {
			return base + "/api/v1/ext/c/" + c.ID
		}
		return base + "/mcp/c/" + c.ID
	default: // accessOAuth
		if isAPI {
			return base + "/api/v1/ext/c/" + c.ID
		}
		return base + "/mcp/c/" + c.ID
	}
}

func resolveExternalConnection(
	ctx context.Context,
	st store.Store,
	cfg config.Config,
	w http.ResponseWriter,
	r *http.Request,
	connKey string,
	requiredKind string,
) (accessPolicy, bool) {
	connKey = strings.TrimSpace(connKey)
	if connKey == "" {
		writeError(w, http.StatusNotFound, "connection not found")
		return accessPolicy{}, false
	}

	var conn *model.Connection
	if bySlug, err := st.GetConnectionBySlug(ctx, connKey); err == nil {
		conn = bySlug
	} else if byID, err := st.GetConnectionByID(ctx, connKey); err == nil {
		conn = byID
	}
	if conn == nil || conn.RevokedAt != nil {
		writeError(w, http.StatusNotFound, "connection not found or revoked")
		return accessPolicy{}, false
	}
	if requiredKind != "" && normalizeKind(conn.Kind) != normalizeKind(requiredKind) {
		writeError(w, http.StatusNotFound, fmt.Sprintf("endpoint is a %s connection, not %s", conn.Kind, requiredKind))
		return accessPolicy{}, false
	}

	origin := requestOrigin(r)
	mode := normalizeAccessMode(conn.AccessMode)
	switch mode {
	case accessPublic:
		// Must use the high-entropy secret endpointSlug, not predictable UUID id.
		if subtle.ConstantTimeCompare([]byte(connKey), []byte(conn.EndpointSlug)) != 1 {
			writeError(w, http.StatusUnauthorized, "public connection requires its secret capability URL")
			return accessPolicy{}, false
		}
		return policyFromConnection(conn), true

	case accessToken:
		authHeader := r.Header.Get("Authorization")
		if !strings.HasPrefix(authHeader, "Bearer ") {
			w.Header().Set("WWW-Authenticate", `Bearer realm="Rowe Connection Token"`)
			writeError(w, http.StatusUnauthorized, "missing Bearer connection token (Authorization: Bearer <token>)")
			return accessPolicy{}, false
		}
		rawToken := strings.TrimSpace(strings.TrimPrefix(authHeader, "Bearer "))
		hashHex := crypto.SHA256Hex(rawToken)
		if conn.SecretHash == "" || subtle.ConstantTimeCompare([]byte(hashHex), []byte(conn.SecretHash)) != 1 {
			w.Header().Set("WWW-Authenticate", `Bearer error="invalid_token", realm="Rowe Connection Token"`)
			writeError(w, http.StatusUnauthorized, "invalid or rotated connection token")
			return accessPolicy{}, false
		}
		return policyFromConnection(conn), true

	default: // accessOAuth
		authHeader := r.Header.Get("Authorization")
		if !strings.HasPrefix(authHeader, "Bearer ") {
			w.Header().Set("WWW-Authenticate", fmt.Sprintf(`Bearer resource_metadata="%s/.well-known/oauth-protected-resource%s"`, origin, r.URL.Path))
			writeError(w, http.StatusUnauthorized, "missing OAuth Bearer token")
			return accessPolicy{}, false
		}
		rawToken := strings.TrimSpace(strings.TrimPrefix(authHeader, "Bearer "))
		claims, err := crypto.VerifyJWT(cfg.JWTSecret, rawToken)
		if err != nil {
			w.Header().Set("WWW-Authenticate", fmt.Sprintf(`Bearer error="invalid_token", resource_metadata="%s/.well-known/oauth-protected-resource%s"`, origin, r.URL.Path))
			writeError(w, http.StatusUnauthorized, "invalid or expired OAuth token")
			return accessPolicy{}, false
		}
		if claims.Subject != conn.UserID {
			writeError(w, http.StatusForbidden, "token account does not match connection owner")
			return accessPolicy{}, false
		}
		return policyFromConnection(conn), true
	}
}

// MARK: - Authenticated Connections & Folders Management Handler

type ConnectionsHandler struct {
	store store.Store
	hub   *EventHub
	cfg   config.Config
}

func NewConnectionsHandler(st store.Store, hub *EventHub, cfg config.Config) *ConnectionsHandler {
	return &ConnectionsHandler{store: st, hub: hub, cfg: cfg}
}

func (h *ConnectionsHandler) ListFolders(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	folders, err := h.store.ListFolders(r.Context(), userID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not list folders")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"folders": folders})
}

func (h *ConnectionsHandler) PutFolders(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	var req struct {
		Folders []model.SyncFolder `json:"folders"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	saved, err := h.store.ReplaceFolders(r.Context(), userID, req.Folders)
	if err != nil {
		if errors.Is(err, store.ErrStorageFull) {
			writeError(w, http.StatusInsufficientStorage, store.ErrStorageFull.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "could not save folders")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"folders": saved})
}

func (h *ConnectionsHandler) ListConnections(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	origin := requestOrigin(r)
	items, err := h.store.ListConnections(r.Context(), userID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not list connections")
		return
	}
	for i := range items {
		items[i].EndpointURL = computeConnectionURL(origin, items[i])
	}
	writeJSON(w, http.StatusOK, map[string]any{"connections": items})
}

type connectionUpsertRequest struct {
	ID                string   `json:"id"`
	Kind              string   `json:"kind"`
	Name              string   `json:"name"`
	DocumentScope     string   `json:"documentScope"`
	SelectedFolderIDs []string `json:"selectedFolderIds"`
	Permission        string   `json:"permission"`
	AccessMode        string   `json:"accessMode"`
	RotateSecret      bool     `json:"rotateSecret"`
}

func (h *ConnectionsHandler) CreateConnection(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	var req connectionUpsertRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	name := strings.TrimSpace(req.Name)
	if name == "" {
		writeError(w, http.StatusBadRequest, "connection name is required")
		return
	}
	id := strings.TrimSpace(req.ID)
	if id == "" {
		id = crypto.NewID()
	}
	kind := normalizeKind(req.Kind)
	mode := normalizeAccessMode(req.AccessMode)
	slug, err := crypto.NewOpaqueToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not generate connection slug")
		return
	}

	var plainSecret string
	var secretHash string
	var tokenPrefix string
	if mode == accessToken || mode == accessOAuth {
		rawTok, err := crypto.NewOpaqueToken()
		if err != nil {
			writeError(w, http.StatusInternalServerError, "could not generate secret token")
			return
		}
		pfx := "rowe_cs_"
		if mode == accessToken {
			pfx = "rowe_mcp_"
			if kind == connKindAPI {
				pfx = "rowe_api_"
			}
		}
		plainSecret = pfx + rawTok
		secretHash = crypto.SHA256Hex(plainSecret)
		tokenPrefix = plainSecret[:min(14, len(plainSecret))]
	}

	conn := &model.Connection{
		ID:                id,
		UserID:            userID,
		Kind:              kind,
		Name:              name,
		DocumentScope:     normalizeDocumentScope(req.DocumentScope),
		SelectedFolderIDs: req.SelectedFolderIDs,
		Permission:        normalizePermission(req.Permission),
		AccessMode:        mode,
		EndpointSlug:      slug,
		TokenPrefix:       tokenPrefix,
		SecretHash:        secretHash,
	}
	saved, err := h.store.UpsertConnection(r.Context(), conn)
	if err != nil {
		if errors.Is(err, store.ErrStorageFull) {
			writeError(w, http.StatusInsufficientStorage, store.ErrStorageFull.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "could not create connection")
		return
	}
	saved.EndpointURL = computeConnectionURL(requestOrigin(r), *saved)
	writeJSON(w, http.StatusCreated, map[string]any{
		"connection":  saved,
		"secretToken": plainSecret,
	})
}

func (h *ConnectionsHandler) UpdateConnection(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	connID := r.PathValue("id")
	existing, err := h.store.GetConnection(r.Context(), userID, connID)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeError(w, http.StatusNotFound, "connection not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "could not load connection")
		return
	}

	var req connectionUpsertRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if strings.TrimSpace(req.Name) != "" {
		existing.Name = strings.TrimSpace(req.Name)
	}
	if req.Kind != "" {
		existing.Kind = normalizeKind(req.Kind)
	}
	if req.DocumentScope != "" {
		existing.DocumentScope = normalizeDocumentScope(req.DocumentScope)
	}
	if req.SelectedFolderIDs != nil {
		existing.SelectedFolderIDs = req.SelectedFolderIDs
	}
	if req.Permission != "" {
		existing.Permission = normalizePermission(req.Permission)
	}
	newMode := existing.AccessMode
	if req.AccessMode != "" {
		newMode = normalizeAccessMode(req.AccessMode)
	}
	modeChanged := newMode != existing.AccessMode
	existing.AccessMode = newMode

	var plainSecret string
	if newMode == accessPublic && (req.RotateSecret || (modeChanged && existing.EndpointSlug == "")) {
		if slug, err := crypto.NewOpaqueToken(); err == nil {
			existing.EndpointSlug = slug
		}
		existing.SecretHash = ""
		existing.TokenPrefix = ""
	} else if newMode == accessToken || newMode == accessOAuth {
		if existing.SecretHash == "" || req.RotateSecret || modeChanged {
			rawTok, err := crypto.NewOpaqueToken()
			if err != nil {
				writeError(w, http.StatusInternalServerError, "could not generate secret token")
				return
			}
			pfx := "rowe_cs_"
			if newMode == accessToken {
				pfx = "rowe_mcp_"
				if existing.Kind == connKindAPI {
					pfx = "rowe_api_"
				}
			}
			plainSecret = pfx + rawTok
			existing.SecretHash = crypto.SHA256Hex(plainSecret)
			existing.TokenPrefix = plainSecret[:min(14, len(plainSecret))]
		}
	} else {
		existing.SecretHash = ""
		existing.TokenPrefix = ""
	}

	saved, err := h.store.UpsertConnection(r.Context(), existing)
	if err != nil {
		if errors.Is(err, store.ErrStorageFull) {
			writeError(w, http.StatusInsufficientStorage, store.ErrStorageFull.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "could not update connection")
		return
	}
	saved.EndpointURL = computeConnectionURL(requestOrigin(r), *saved)
	writeJSON(w, http.StatusOK, map[string]any{
		"connection":  saved,
		"secretToken": plainSecret,
	})
}

func (h *ConnectionsHandler) DeleteConnection(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	connID := r.PathValue("id")
	if err := h.store.DeleteConnection(r.Context(), userID, connID); err != nil {
		writeError(w, http.StatusInternalServerError, "could not delete connection")
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// MARK: - Scoped External REST API (/api/v1/ext/c/{connKey}/...)

func (h *ConnectionsHandler) resolvePolicy(w http.ResponseWriter, r *http.Request) (accessPolicy, bool) {
	return resolveExternalConnection(r.Context(), h.store, h.cfg, w, r, r.PathValue("connKey"), connKindAPI)
}

func (h *ConnectionsHandler) ExtManifest(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	origin := requestOrigin(r)
	base := origin + "/api/v1/ext/c/" + r.PathValue("connKey")
	routes := []map[string]string{
		{"method": "GET", "path": base, "description": "Read connection manifest & allowed operations"},
		{"method": "GET", "path": base + "/tasks", "description": "List tasks (?date=today|tomorrow|YYYY-MM-DD&include_completed=true)"},
	}
	if policy.canReadDocuments() {
		routes = append(routes,
			map[string]string{"method": "GET", "path": base + "/folders", "description": "List accessible folders"},
			map[string]string{"method": "GET", "path": base + "/documents", "description": "List accessible documents (?include_trashed=false&folder_id=&q=)"},
			map[string]string{"method": "GET", "path": base + "/documents/{docId}", "description": "Read document Markdown"},
		)
	}
	if policy.canReadPins() {
		routes = append(routes,
			map[string]string{"method": "GET", "path": base + "/pins", "description": "List Pinboard items (?tag=&kind=&q=&limit=)"},
		)
	}
	if policy.canWrite() {
		if policy.canReadTasks() {
			routes = append(routes,
				map[string]string{"method": "POST", "path": base + "/tasks", "description": "Create task {title, date?, deadlineDate?, notes?, repeatFrequency?, repeatEndDate?, isPinned?, autoPinWithinDays?, source?, externalId?, externalUrl?, courseName?}"},
				map[string]string{"method": "PATCH", "path": base + "/tasks/{taskId}", "description": "Update task {title?, state?, scheduleDate?, deadlineDate?, notes?, repeatFrequency?, repeatEndDate?, isPinned?, autoPinWithinDays?, source?, externalId?, externalUrl?, courseName?}"},
				map[string]string{"method": "DELETE", "path": base + "/tasks/{taskId}", "description": "Delete task"},
				map[string]string{"method": "POST", "path": base + "/integrations/teams/sync", "description": "Idempotently sync Microsoft Teams assignments into persistent daily repeating tasks"},
			)
		}
		if policy.canReadDocuments() {
			routes = append(routes,
				map[string]string{"method": "POST", "path": base + "/documents", "description": "Create document {title, markdown?, folderId?}"},
				map[string]string{"method": "PATCH", "path": base + "/documents/{docId}", "description": "Update document {title?, markdown?, mode?: append|replace}"},
				map[string]string{"method": "DELETE", "path": base + "/documents/{docId}", "description": "Move document to Trash"},
			)
		}
		if policy.canReadPins() {
			routes = append(routes,
				map[string]string{"method": "POST", "path": base + "/pins", "description": "Create Pinboard item {text?, url?, tags?}"},
				map[string]string{"method": "DELETE", "path": base + "/pins/{pinId}", "description": "Trash Pinboard item"},
			)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"name":          policy.Connection.Name,
		"kind":          policy.Connection.Kind,
		"permission":    policy.Connection.Permission,
		"documentScope": policy.DocumentScope,
		"routes":        routes,
	})
}

func (h *ConnectionsHandler) ExtListFolders(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canReadDocuments() {
		writeError(w, http.StatusForbidden, "this connection has 'Tasks Only' scope")
		return
	}
	folders, err := h.store.ListFolders(r.Context(), policy.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not list folders")
		return
	}
	filtered := make([]model.SyncFolder, 0, len(folders))
	for _, f := range folders {
		if policy.canAccessFolder(f.ID) {
			filtered = append(filtered, f)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"folders": filtered})
}

func (h *ConnectionsHandler) ExtListDocuments(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canReadDocuments() {
		writeError(w, http.StatusForbidden, "this connection has 'Tasks Only' scope and cannot access documents")
		return
	}
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	args, _ := json.Marshal(map[string]any{
		"include_trashed": r.URL.Query().Get("include_trashed") == "true",
		"folder_id":       r.URL.Query().Get("folder_id"),
		"query":           r.URL.Query().Get("q"),
	})
	res, isErr := mcpH.toolListDocumentsPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusBadRequest, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtGetDocument(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canReadDocuments() {
		writeError(w, http.StatusForbidden, "this connection has 'Tasks Only' scope and cannot access documents")
		return
	}
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	args, _ := json.Marshal(map[string]any{"document_id": r.PathValue("docId")})
	res, isErr := mcpH.toolReadDocumentPolicy(r.Context(), policy, args)
	if isErr {
		status := http.StatusNotFound
		if strings.Contains(res, "outside") || strings.Contains(res, "scope") {
			status = http.StatusForbidden
		}
		writeError(w, status, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtCreateDocument(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() || !policy.canReadDocuments() {
		writeError(w, http.StatusForbidden, "connection does not permit creating documents")
		return
	}
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	var raw map[string]any
	if !decodeJSON(w, r, &raw) {
		return
	}
	if v, ok := raw["folderId"]; ok {
		raw["folder_id"] = v
	}
	args, _ := json.Marshal(raw)
	res, isErr := mcpH.toolCreateDocumentPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusBadRequest, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusCreated)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtUpdateDocument(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() || !policy.canReadDocuments() {
		writeError(w, http.StatusForbidden, "connection does not permit modifying documents")
		return
	}
	var raw map[string]any
	if !decodeJSON(w, r, &raw) {
		return
	}
	raw["document_id"] = r.PathValue("docId")
	args, _ := json.Marshal(raw)
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolUpdateDocumentPolicy(r.Context(), policy, args)
	if isErr {
		status := http.StatusBadRequest
		if strings.Contains(res, "outside") || strings.Contains(res, "PIN-locked") {
			status = http.StatusForbidden
		}
		writeError(w, status, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtDeleteDocument(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() || !policy.canReadDocuments() {
		writeError(w, http.StatusForbidden, "connection does not permit deleting documents")
		return
	}
	args, _ := json.Marshal(map[string]any{"document_id": r.PathValue("docId")})
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolDeleteDocumentPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusForbidden, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtListTasks(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	includeDone := true
	if r.URL.Query().Get("include_completed") == "false" {
		includeDone = false
	}
	args, _ := json.Marshal(map[string]any{
		"date":              r.URL.Query().Get("date"),
		"include_completed": includeDone,
		"pinned_only":       r.URL.Query().Get("pinned_only") == "true" || r.URL.Query().Get("pinnedOnly") == "true",
		"source":            r.URL.Query().Get("source"),
	})
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolListTasksPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusBadRequest, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func normalizeExtTaskFields(raw map[string]any) {
	if raw == nil {
		return
	}
	aliases := [][2]string{
		{"scheduleDate", "schedule_date"},
		{"deadlineDate", "deadline_date"},
		{"repeatFrequency", "repeat_frequency"},
		{"repeatEndDate", "repeat_end_date"},
		{"isPinned", "is_pinned"},
		{"autoPinWithinDays", "auto_pin_within_days"},
		{"externalId", "external_id"},
		{"externalUrl", "external_url"},
		{"externalURL", "external_url"},
		{"courseName", "course_name"},
	}
	for _, pair := range aliases {
		if v, ok := raw[pair[0]]; ok {
			if _, exists := raw[pair[1]]; !exists {
				raw[pair[1]] = v
			}
		}
	}
}

func (h *ConnectionsHandler) ExtCreateTask(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() {
		writeError(w, http.StatusForbidden, "connection is Read Only")
		return
	}
	var raw map[string]any
	if !decodeJSON(w, r, &raw) {
		return
	}
	normalizeExtTaskFields(raw)
	args, _ := json.Marshal(raw)
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolCreateTaskPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusBadRequest, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusCreated)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtUpdateTask(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() {
		writeError(w, http.StatusForbidden, "connection is Read Only")
		return
	}
	var raw map[string]any
	if !decodeJSON(w, r, &raw) {
		return
	}
	raw["task_id"] = r.PathValue("taskId")
	normalizeExtTaskFields(raw)
	args, _ := json.Marshal(raw)
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolUpdateTaskPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusBadRequest, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtDeleteTask(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() || !policy.canReadTasks() {
		writeError(w, http.StatusForbidden, "connection does not permit deleting tasks")
		return
	}
	args, _ := json.Marshal(map[string]any{"task_id": r.PathValue("taskId")})
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolDeleteTaskPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusNotFound, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtListPins(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canReadPins() {
		writeError(w, http.StatusForbidden, "connection scope does not allow reading Pinboard items")
		return
	}
	args, _ := json.Marshal(map[string]any{
		"tag":   r.URL.Query().Get("tag"),
		"kind":  r.URL.Query().Get("kind"),
		"query": r.URL.Query().Get("q"),
	})
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolListPinsPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusBadRequest, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtCreatePin(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() || !policy.canReadPins() {
		writeError(w, http.StatusForbidden, "connection does not permit creating Pinboard items")
		return
	}
	var raw map[string]any
	if !decodeJSON(w, r, &raw) {
		return
	}
	args, _ := json.Marshal(raw)
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolCreatePinPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusBadRequest, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusCreated)
	_, _ = w.Write([]byte(res))
}

func (h *ConnectionsHandler) ExtDeletePin(w http.ResponseWriter, r *http.Request) {
	policy, ok := h.resolvePolicy(w, r)
	if !ok {
		return
	}
	if !policy.canWrite() || !policy.canReadPins() {
		writeError(w, http.StatusForbidden, "connection does not permit deleting Pinboard items")
		return
	}
	args, _ := json.Marshal(map[string]any{"id": r.PathValue("pinId")})
	mcpH := &MCPHandler{store: h.store, hub: h.hub, cfg: h.cfg}
	res, isErr := mcpH.toolDeletePinPolicy(r.Context(), policy, args)
	if isErr {
		writeError(w, http.StatusNotFound, res)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(res))
}
