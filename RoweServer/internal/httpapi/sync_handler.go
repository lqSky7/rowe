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

type syncPushRequest struct {
	Documents  []model.SyncDocument `json:"documents"`
	CompactAck bool                 `json:"compactAck,omitempty"`
}

// Pull returns all documents updated after `since` (Unix milliseconds, default 0 = full sync).
func (h *SyncHandler) Pull(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	var since time.Time
	if raw := r.URL.Query().Get("since"); raw != "" {
		if ms, err := strconv.ParseInt(raw, 10, 64); err == nil && ms > 0 {
			since = time.UnixMilli(ms).UTC()
		}
	}

	docs, err := h.store.ListDocumentsSince(r.Context(), userID, since)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not pull documents")
		return
	}
	for i := range docs {
		if !docs[i].IsLocked && strings.Contains(docs[i].PayloadJSON, `"isClassDocument"`) {
			docs[i].PayloadJSON = normalizeClassPayloadForSync(docs[i].PayloadJSON)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"serverTime": time.Now().UTC().UnixMilli(),
		"documents":  docs,
	})
}

// Push upserts a batch of documents, enforcing zero-knowledge rules on locked notes,
// and notifies all connected SSE clients for this user immediately.
func (h *SyncHandler) Push(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	var req syncPushRequest
	if !decodeJSON(w, r, &req) {
		return
	}

	toSave := make([]model.SyncDocument, 0, len(req.Documents))
	for i := range req.Documents {
		doc := req.Documents[i]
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

	beforePushMs := time.Now().UTC().UnixMilli()
	saved, err := h.store.UpsertDocumentsBatch(r.Context(), toSave)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to sync document batch")
		return
	}

	nowMs := time.Now().UTC().UnixMilli()
	originDeviceID := r.Header.Get("X-Rowe-Device-Id")
	changedCount := 0
	lastChangedID := ""
	for i := range saved {
		if saved[i].UpdatedAt.UTC().UnixMilli() >= beforePushMs {
			changedCount++
			lastChangedID = saved[i].ID
		}
	}
	if changedCount > 0 && h.hub != nil {
		evtDocID := ""
		if changedCount == 1 {
			evtDocID = lastChangedID
		}
		h.hub.Publish(userID, SyncEvent{
			Type:           "doc.updated",
			DocID:          evtDocID,
			OriginDeviceID: originDeviceID,
			ServerTime:     nowMs,
		})
	}

	ackDocs := saved
	if req.CompactAck {
		ackDocs = make([]model.SyncDocument, len(saved))
		for i := range saved {
			d := saved[i]
			d.PayloadJSON = ""
			d.EncryptedPayload = ""
			ackDocs[i] = d
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"serverTime": nowMs,
		"documents":  ackDocs,
	})
}

func (h *SyncHandler) GetDocument(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	docID := r.PathValue("id")
	doc, err := h.store.GetDocument(r.Context(), userID, docID)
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
	writeJSON(w, http.StatusOK, map[string]any{"document": doc})
}

func (h *SyncHandler) DeleteDocument(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	docID := r.PathValue("id")
	if err := h.store.DeleteDocument(r.Context(), userID, docID); err != nil {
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
