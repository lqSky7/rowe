package httpapi

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"rowe-server/internal/middleware"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
	"strconv"
	"time"
)

func (h *SyncHandler) Leaderboard(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	period := r.URL.Query().Get("period")
	if period == "" {
		period = "week"
	}
	offset := 0
	if v := r.URL.Query().Get("offset"); v != "" {
		n, e := strconv.Atoi(v)
		if e != nil || n < 0 || n > model.BoardMaxOffset {
			writeError(w, 400, "Invalid leaderboard page.")
			return
		}
		offset = n
	}
	now := time.Now()
	if _, _, ok := model.BoardPeriod(now, period); !ok {
		writeError(w, 400, "Choose week, month, or year.")
		return
	}
	page, err := h.store.Board(r.Context(), middleware.UserIDFromContext(r.Context()), period, offset, now)
	if err != nil {
		writeError(w, 500, "Could not load leaderboard.")
		return
	}
	writeJSON(w, 200, page)
}
func (h *SyncHandler) JoinLeaderboard(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	var input struct {
		Alias   string `json:"alias"`
		Consent bool   `json:"consent"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&input); err != nil || dec.Decode(&struct{}{}) != io.EOF || !input.Consent || !model.ValidBoardAlias(input.Alias) {
		writeError(w, 400, "Choose a 3–24 character alias (letters, numbers, - or _) and confirm sharing.")
		return
	}
	err := h.store.JoinBoard(r.Context(), middleware.UserIDFromContext(r.Context()), input.Alias)
	if errors.Is(err, store.ErrAlreadyExists) {
		writeError(w, 409, "That alias is taken. Try another.")
		return
	}
	if err != nil {
		writeError(w, 500, "Could not join leaderboard.")
		return
	}
	writeJSON(w, 200, map[string]bool{"joined": true})
}
func (h *SyncHandler) LeaveLeaderboard(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	if err := h.store.LeaveBoard(r.Context(), middleware.UserIDFromContext(r.Context())); err != nil {
		writeError(w, 500, "Could not leave leaderboard.")
		return
	}
	writeJSON(w, 200, map[string]bool{"joined": false})
}

func (h *SyncHandler) SetBoardBadgeSharing(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	var input struct {
		Share *bool `json:"share"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 256))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&input); err != nil || dec.Decode(&struct{}{}) != io.EOF || input.Share == nil {
		writeError(w, 400, "Choose whether to show your currently worn badge.")
		return
	}
	err := h.store.SetBoardBadgeSharing(r.Context(), middleware.UserIDFromContext(r.Context()), *input.Share)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, 403, "Join before sharing a badge.")
		return
	}
	if err != nil {
		writeError(w, 500, "Could not change badge sharing.")
		return
	}
	writeJSON(w, 200, map[string]bool{"sharesWornBadge": *input.Share})
}
