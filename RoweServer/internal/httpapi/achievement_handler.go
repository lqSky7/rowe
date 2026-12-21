package httpapi

import (
	"net/http"
	"time"

	"rowe-server/internal/middleware"
	"rowe-server/internal/model"
)

// This personal journal is never exposed over external connections/MCP.
func (h *SyncHandler) GetAchievements(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	result, err := h.store.GetAchievements(r.Context(), userID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not load achievements")
		return
	}
	w.Header().Set("Cache-Control", "private, no-store")
	writeJSON(w, http.StatusOK, result)
}

func (h *SyncHandler) MergeAchievements(w http.ResponseWriter, r *http.Request) {
	userID := middleware.UserIDFromContext(r.Context())
	r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
	var input model.AchievementLedger
	if !decodeJSON(w, r, &input) {
		return
	}
	now := time.Now()
	if err := input.Validate(now); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	result, changed, err := h.store.MergeAchievements(r.Context(), userID, input)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not save achievements")
		return
	}
	if changed {
		h.hub.Publish(userID, SyncEvent{Type: "achievements.updated", OriginDeviceID: r.Header.Get("X-Rowe-Device-ID"), ServerTime: now.UnixMilli()})
	}
	w.Header().Set("Cache-Control", "private, no-store")
	writeJSON(w, http.StatusOK, result)
}
