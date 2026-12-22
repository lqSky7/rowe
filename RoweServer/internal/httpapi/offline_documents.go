package httpapi

import (
	"net/http"
	"rowe-server/internal/middleware"
	"strings"
)

func (h *SyncHandler) PurgeOfflineDocument(w http.ResponseWriter, r *http.Request) {
	userID, id := middleware.UserIDFromContext(r.Context()), r.PathValue("id")
	if len(id) > 256 || id == "" || strings.ContainsAny(id, "/\\") || strings.TrimSpace(id) != id {
		writeError(w, http.StatusBadRequest, "invalid document id")
		return
	}
	marker, changed, err := h.store.PurgeOfflineDocument(r.Context(), userID, id)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not make the document offline")
		return
	}
	ms := marker.UpdatedAt.UnixMilli()
	if changed && h.hub != nil {
		h.hub.Publish(userID, SyncEvent{Type: "doc.deleted", DocID: id, OriginDeviceID: r.Header.Get("X-Rowe-Device-Id"), ServerTime: ms})
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "userId": userID, "offlinePurged": true, "version": marker.Version, "serverTime": ms})
}
