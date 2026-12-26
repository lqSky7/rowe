package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"rowe-server/internal/config"
	"rowe-server/internal/crypto"
	"rowe-server/internal/middleware"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

func TestAuthMeETag304FastPath(t *testing.T) {
	st, err := store.NewSQLiteStore(filepath.Join(t.TempDir(), "me_etag.db"))
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer st.Close()

	u := &model.User{
		ID:           "user-etag-1",
		Email:        "etag@rowe.test",
		DisplayName:  "ETag User",
		PasswordHash: "hash",
	}
	if err := st.CreateUser(context.Background(), u); err != nil {
		t.Fatalf("create user: %v", err)
	}
	if err := st.UpdateUserAvatar(context.Background(), u.ID, "AAAA", "image/jpeg"); err != nil {
		t.Fatalf("update avatar: %v", err)
	}

	secret := []byte("test-secret-key-for-etag-test")
	token, err := crypto.SignJWT(secret, crypto.JWTClaims{
		Subject:   u.ID,
		Email:     u.Email,
		TokenType: "access",
		IssuedAt:  time.Now().UTC().Unix(),
		ExpiresAt: time.Now().UTC().Add(time.Hour).Unix(),
	})
	if err != nil {
		t.Fatalf("sign jwt: %v", err)
	}

	h := NewAuthHandler(st, config.Config{JWTSecret: secret})
	handler := middleware.RequireAuth(secret)(http.HandlerFunc(h.Me))

	req1 := httptest.NewRequest(http.MethodGet, "/api/v1/auth/me", nil)
	req1.Header.Set("Authorization", "Bearer "+token)
	rec1 := httptest.NewRecorder()
	handler.ServeHTTP(rec1, req1)

	if rec1.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", rec1.Code)
	}
	etag := rec1.Header().Get("ETag")
	if etag == "" {
		t.Fatalf("expected non-empty ETag on /api/v1/auth/me")
	}

	req2 := httptest.NewRequest(http.MethodGet, "/api/v1/auth/me", nil)
	req2.Header.Set("Authorization", "Bearer "+token)
	req2.Header.Set("If-None-Match", etag)
	rec2 := httptest.NewRecorder()
	handler.ServeHTTP(rec2, req2)

	if rec2.Code != http.StatusNotModified {
		t.Fatalf("expected 304 Not Modified on matching ETag, got %d", rec2.Code)
	}
	if rec2.Body.Len() != 0 {
		t.Fatalf("expected empty body on 304, got %d bytes", rec2.Body.Len())
	}

	// Updating avatar must invalidate ETag
	if err := st.UpdateUserAvatar(context.Background(), u.ID, "BBBB", "image/jpeg"); err != nil {
		t.Fatalf("update avatar 2: %v", err)
	}
	req3 := httptest.NewRequest(http.MethodGet, "/api/v1/auth/me", nil)
	req3.Header.Set("Authorization", "Bearer "+token)
	req3.Header.Set("If-None-Match", etag)
	rec3 := httptest.NewRecorder()
	handler.ServeHTTP(rec3, req3)

	if rec3.Code != http.StatusOK {
		t.Fatalf("expected 200 after avatar change, got %d", rec3.Code)
	}
	if rec3.Header().Get("ETag") == etag {
		t.Fatalf("expected new ETag after avatar change")
	}
}

func TestNormalizeClassPayloadFastPathAndLegacyBackfill(t *testing.T) {
	normalized := `{"blocks":[],"isClassDocument":true,"classCardStyle":{"courseCode":"CS101","subtitle":"Fall","pattern":"Stacked Pages","surface":"Adaptive","showSolidBevel":true}}`
	out := normalizeClassPayloadForSync(normalized)
	if out != normalized {
		t.Fatalf("expected already-normalized class payload to bypass re-marshal")
	}

	legacy := `{"blocks":[],"isClassDocument":true,"classCardStyle":{"courseCode":"CS101"}}`
	fixed := normalizeClassPayloadForSync(legacy)
	if !strings.Contains(fixed, `"pattern":"Stacked Pages"`) || !strings.Contains(fixed, `"surface":"Adaptive"`) {
		t.Fatalf("expected legacy class payload to backfill defaults, got: %s", fixed)
	}
}

func TestUpsertDocumentsBatchTruncationStopsCleanly(t *testing.T) {
	st, err := store.NewSQLiteStore(filepath.Join(t.TempDir(), "trunc.db"))
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer st.Close()

	u := &model.User{ID: "u-trunc", Email: "trunc@rowe.test", DisplayName: "Trunc", PasswordHash: "h"}
	if err := st.CreateUser(context.Background(), u); err != nil {
		t.Fatalf("create user: %v", err)
	}

	// Insert 30 remote docs so inline limit (24) is exceeded
	seedDocs := make([]model.SyncDocument, 0, 30)
	for i := 0; i < 30; i++ {
		seedDocs = append(seedDocs, model.SyncDocument{
			ID:          "doc-" + string(rune('a'+i/26)) + string(rune('a'+i%26)),
			UserID:      u.ID,
			SpaceID:     "space",
			Title:       "Doc",
			PayloadJSON: `{"blocks":[]}`,
			UpdatedAt:   time.Now().UTC(),
		})
	}
	if _, err := st.UpsertDocumentsBatchWithOptions(context.Background(), u.ID, seedDocs, store.PushBatchOptions{}); err != nil {
		t.Fatalf("seed batch: %v", err)
	}

	// Push one new doc with SinceMs = 1 so server sees 30 unseen docs and hits inline truncation cap cleanly
	res, err := st.UpsertDocumentsBatchWithOptions(context.Background(), u.ID, []model.SyncDocument{{
		ID:          "doc-new",
		UserID:      u.ID,
		SpaceID:     "space",
		Title:       "New",
		PayloadJSON: `{"blocks":[]}`,
		UpdatedAt:   time.Now().UTC(),
	}}, store.PushBatchOptions{SinceMs: 1, FastPush: true})
	if err != nil {
		t.Fatalf("push batch: %v", err)
	}
	if !res.HasMoreRemoteChanges {
		t.Fatalf("expected HasMoreRemoteChanges=true when >24 remote docs exist")
	}
	if res.WatermarkSafe {
		t.Fatalf("expected WatermarkSafe=false when truncated")
	}
	if len(res.RemoteUpdates) != 20 {
		t.Fatalf("expected exactly 20 inline remote updates, got %d", len(res.RemoteUpdates))
	}
	_ = json.Valid([]byte(res.RemoteUpdates[0].PayloadJSON))
}
