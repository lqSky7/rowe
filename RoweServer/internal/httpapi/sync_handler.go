package httpapi

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"rowe-server/internal/middleware"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

type SyncHandler struct {
	store store.Store
	hub   *EventHub
}

func NewSyncHandler(st store.Store, hub *EventHub) *SyncHandler {
	return &SyncHandler{store: st, hub: hub}
}

type syncPullResponse struct {
	ServerTime int64                `json:"serverTime"`
	Documents  []model.SyncDocument `json:"documents"`
}

type syncPushResponse struct {
	ServerTime           int64                `json:"serverTime"`
	Documents            []model.SyncDocument `json:"documents"`
	Conflicts            []model.SyncDocument `json:"conflicts,omitempty"`
	WatermarkSafe        *bool                `json:"watermarkSafe,omitempty"`
	RemoteUpdates        []model.SyncDocument `json:"remoteUpdates,omitempty"`
	HasMoreRemoteChanges bool                 `json:"hasMoreRemoteChanges,omitempty"`
}

type syncGetDocResponse struct {
	Document      *model.SyncDocument `json:"document"`
	ServerTime    int64               `json:"serverTime"`
	WatermarkSafe *bool               `json:"watermarkSafe,omitempty"`
}

type syncPushRequest struct {
	Documents  []model.SyncDocument `json:"documents"`
	SinceMs    int64                `json:"sinceMs,omitempty"`
	FastPush   bool                 `json:"fastPush,omitempty"`
	CompactAck bool                 `json:"compactAck,omitempty"`
}

// Pull returns all documents updated strictly after `since` (Unix milliseconds, default 0 = full sync).
// Supports O(1) in-memory watermark short-circuiting and conditional ETag / 304 Not Modified validation.
func (h *SyncHandler) Pull(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	var sinceMs int64
	if raw := r.URL.Query().Get("since"); raw != "" {
		if ms, err := strconv.ParseInt(raw, 10, 64); err == nil && ms > 0 {
			sinceMs = ms
		}
	}

	// Fast path: O(1) RAM watermark check when nothing changed since sinceMs (zero SQLite queries).
	if sinceMs > 0 {
		if maxMs, seq, err := h.store.GetUserWatermark(r.Context(), userID); err == nil && maxMs <= sinceMs {
			etag := fmt.Sprintf(`"u-%d-%d"`, maxMs, seq)
			w.Header().Set("ETag", etag)
			if strings.TrimSpace(r.Header.Get("If-None-Match")) == etag {
				w.WriteHeader(http.StatusNotModified)
				return
			}
			serverTime := sinceMs
			if maxMs > serverTime {
				serverTime = maxMs
			}
			writeJSON(w, http.StatusOK, syncPullResponse{
				ServerTime: serverTime,
				Documents:  []model.SyncDocument{},
			})
			return
		}
	}

	docs, snapServerTime, seq, err := h.store.ListDocumentsSinceSnapshot(r.Context(), userID, sinceMs)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not pull documents")
		return
	}
	for i := range docs {
		if !docs[i].IsLocked && strings.Contains(docs[i].PayloadJSON, `"isClassDocument"`) {
			docs[i].PayloadJSON = normalizeClassPayloadForSync(docs[i].PayloadJSON)
		}
	}
	etag := fmt.Sprintf(`"u-%d-%d"`, snapServerTime, seq)
	w.Header().Set("ETag", etag)
	if sinceMs > 0 && len(docs) == 0 && strings.TrimSpace(r.Header.Get("If-None-Match")) == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	writeJSON(w, http.StatusOK, syncPullResponse{
		ServerTime: snapServerTime,
		Documents:  docs,
	})
}

// Push upserts a batch of documents atomically with optional OCC version checks, compact ACKs,
// and single-RTT watermark safety (piggybacking unseen remote updates since `sinceMs`).
func (h *SyncHandler) Push(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	var req syncPushRequest
	if !decodeJSON(w, r, &req) {
		return
	}

	toSave := make([]model.SyncDocument, 0, len(req.Documents))
	for i := range req.Documents {
		doc := req.Documents[i]
		if doc.OfflinePurged {
			writeError(w, http.StatusBadRequest, "offlinePurged is server-managed")
			return
		}
		if doc.ID == "" {
			writeError(w, http.StatusBadRequest, "every document must have an id")
			return
		}
		if doc.IsLocked && doc.EncryptedPayload == "" {
			writeError(w, http.StatusBadRequest, "locked documents must include encryptedPayload")
			return
		}
		doc.UserID = userID
		if doc.IsLocked {
			// Enforce zero-knowledge: strip any accidental plaintext payload before persistence.
			doc.PayloadJSON = ""
		}
		toSave = append(toSave, doc)
	}

	res, err := h.store.UpsertDocumentsBatchWithOptions(r.Context(), userID, toSave, store.PushBatchOptions{
		SinceMs:  req.SinceMs,
		FastPush: req.FastPush,
	})
	if err != nil {
		if errors.Is(err, store.ErrStorageFull) {
			writeError(w, http.StatusInsufficientStorage, store.ErrStorageFull.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to sync document batch")
		return
	}

	originDeviceID := r.Header.Get("X-Rowe-Device-Id")
	if len(res.ChangedIDs) > 0 && h.hub != nil {
		evtDocID := ""
		if len(res.ChangedIDs) == 1 {
			evtDocID = res.ChangedIDs[0]
		}
		h.hub.Publish(userID, SyncEvent{
			Type:           "doc.updated",
			DocID:          evtDocID,
			OriginDeviceID: originDeviceID,
			ServerTime:     res.ServerTimeMs,
		})
	}

	ackDocs := res.Saved
	if req.CompactAck {
		ackDocs = make([]model.SyncDocument, len(res.Saved))
		for i := range res.Saved {
			d := res.Saved[i]
			d.PayloadJSON = ""
			d.EncryptedPayload = ""
			ackDocs[i] = d
		}
	}

	for i := range res.Conflicts {
		if !res.Conflicts[i].IsLocked && strings.Contains(res.Conflicts[i].PayloadJSON, `"isClassDocument"`) {
			res.Conflicts[i].PayloadJSON = normalizeClassPayloadForSync(res.Conflicts[i].PayloadJSON)
		}
	}
	for i := range res.RemoteUpdates {
		if !res.RemoteUpdates[i].IsLocked && strings.Contains(res.RemoteUpdates[i].PayloadJSON, `"isClassDocument"`) {
			res.RemoteUpdates[i].PayloadJSON = normalizeClassPayloadForSync(res.RemoteUpdates[i].PayloadJSON)
		}
	}

	resp := syncPushResponse{
		ServerTime: res.ServerTimeMs,
		Documents:  ackDocs,
		Conflicts:  res.Conflicts,
	}
	if req.SinceMs > 0 {
		wmSafe := res.WatermarkSafe
		resp.WatermarkSafe = &wmSafe
		resp.RemoteUpdates = res.RemoteUpdates
		resp.HasMoreRemoteChanges = res.HasMoreRemoteChanges
	}
	writeJSON(w, http.StatusOK, resp)
}

func (h *SyncHandler) GetDocument(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	docID := r.PathValue("id")
	doc, err := h.store.GetSyncDocument(r.Context(), userID, docID)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeError(w, http.StatusNotFound, "document not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "could not load document")
		return
	}
	if !doc.IsLocked && strings.Contains(doc.PayloadJSON, `"isClassDocument"`) {
		doc.PayloadJSON = normalizeClassPayloadForSync(doc.PayloadJSON)
	}
	resp := syncGetDocResponse{
		Document:   doc,
		ServerTime: doc.UpdatedAt.UTC().UnixMilli(),
	}
	if raw := r.URL.Query().Get("since"); raw != "" {
		if sinceMs, err := strconv.ParseInt(raw, 10, 64); err == nil && sinceMs > 0 {
			hasOther, err := h.store.HasOtherDocumentsSince(r.Context(), userID, docID, sinceMs)
			if err == nil {
				wmSafe := !hasOther
				resp.WatermarkSafe = &wmSafe
			}
		}
	}
	writeJSON(w, http.StatusOK, resp)
}

func (h *SyncHandler) DeleteDocument(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	docID := r.PathValue("id")
	if err := h.store.DeleteDocument(r.Context(), userID, docID); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeError(w, http.StatusNotFound, "document not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "could not delete document")
		return
	}
	if h.hub != nil {
		h.hub.Publish(userID, SyncEvent{
			Type:           "doc.deleted",
			DocID:          docID,
			OriginDeviceID: r.Header.Get("X-Rowe-Device-Id"),
			ServerTime:     time.Now().UTC().UnixMilli(),
		})
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// Events streams real-time Server-Sent Events (SSE) whenever any of the user's devices
// pushes a task/document update or deletes a document.
func (h *SyncHandler) Events(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming unsupported")
		return
	}

	// Disable the server's 30s WriteTimeout for this long-lived SSE connection.
	rc := http.NewResponseController(w)
	_ = rc.SetWriteDeadline(time.Time{})

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Content-Encoding", "identity")
	w.Header().Set("Cache-Control", "no-cache, no-transform")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)

	_, _ = fmt.Fprint(w, ": connected\n\n")
	flusher.Flush()

	deviceID := r.Header.Get("X-Rowe-Device-Id")
	ch, unsub := h.hub.Subscribe(userID, deviceID)
	defer unsub()

	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()

	ctx := r.Context()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if _, err := fmt.Fprint(w, ": ping\n\n"); err != nil {
				return
			}
			flusher.Flush()
		case evt := <-ch:
			payload, err := json.Marshal(evt)
			if err != nil {
				continue
			}
			if _, err := fmt.Fprintf(w, "event: sync\ndata: %s\n\n", payload); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}

// GetFocusState returns the user's cross-device Adaptive Focus behavioral state JSON.
func (h *SyncHandler) GetFocusState(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	stateJSON, updatedAt, err := h.store.GetFocusState(r.Context(), userID)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeJSON(w, http.StatusOK, map[string]any{
				"stateJson": "",
				"updatedAt": int64(0),
			})
			return
		}
		writeError(w, http.StatusInternalServerError, "could not load focus state")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"stateJson": stateJSON,
		"updatedAt": updatedAt,
	})
}

type putFocusStateRequest struct {
	StateJSON string `json:"stateJson"`
	UpdatedAt int64  `json:"updatedAt"`
}

// PutFocusState upserts the user's cross-device Adaptive Focus behavioral state JSON
// and notifies other connected devices over SSE ONLY when the state actually changed.
func (h *SyncHandler) PutFocusState(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	var req putFocusStateRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if existingJSON, existingAt, err := h.store.GetFocusState(r.Context(), userID); err == nil && existingJSON == req.StateJSON {
		writeJSON(w, http.StatusOK, map[string]any{
			"stateJson": existingJSON,
			"updatedAt": existingAt,
		})
		return
	}
	savedAt, err := h.store.UpsertFocusState(r.Context(), userID, req.StateJSON, req.UpdatedAt)
	if err != nil {
		if errors.Is(err, store.ErrStorageFull) {
			writeError(w, http.StatusInsufficientStorage, store.ErrStorageFull.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "could not save focus state")
		return
	}
	if h.hub != nil {
		h.hub.Publish(userID, SyncEvent{
			Type:           "focus.updated",
			OriginDeviceID: r.Header.Get("X-Rowe-Device-Id"),
			ServerTime:     savedAt,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"stateJson": req.StateJSON,
		"updatedAt": savedAt,
	})
}
