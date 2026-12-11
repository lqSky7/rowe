package httpapi_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"rowe-server/internal/config"
	"rowe-server/internal/httpapi"
	"rowe-server/internal/store"
)

func newTestServer(t *testing.T) (http.Handler, func()) {
	t.Helper()
	st, err := store.NewSQLiteStore(":memory:")
	if err != nil {
		t.Fatalf("open in-memory sqlite: %v", err)
	}
	cfg := config.Config{
		Addr:               ":0",
		DBPath:             ":memory:",
		JWTSecret:          []byte("0123456789abcdef0123456789abcdef_test_secret"),
		AccessTokenTTL:     15 * time.Minute,
		RefreshTokenTTL:    24 * time.Hour,
		CORSAllowedOrigins: "*",
		RateLimitPerMin:               500,
		AuthRatePerMin:                100,
		DisableCloudAllowlistForTests: true,
	}
	return httpapi.NewRouter(st, cfg), func() { _ = st.Close() }
}

func doJSON(t *testing.T, handler http.Handler, method, path, bearer string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var buf bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&buf).Encode(body); err != nil {
			t.Fatalf("encode json: %v", err)
		}
	}
	req := httptest.NewRequest(method, path, &buf)
	req.Header.Set("Content-Type", "application/json")
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func TestEndToEndAuthVaultAndZeroKnowledgeSync(t *testing.T) {
	handler, cleanup := newTestServer(t)
	defer cleanup()

	// 1. Health check
	res := doJSON(t, handler, http.MethodGet, "/healthz", "", nil)
	if res.Code != http.StatusOK {
		t.Fatalf("healthz expected 200, got %d", res.Code)
	}

	// 2. Register
	res = doJSON(t, handler, http.MethodPost, "/api/v1/auth/register", "", map[string]any{
		"email":       "diljot@rowe.app",
		"password":    "SuperSecurePass123",
		"displayName": "Diljot",
		"device":      "MacBook Pro",
	})
	if res.Code != http.StatusCreated {
		t.Fatalf("register expected 201, got %d: %s", res.Code, res.Body.String())
	}
	var regResp struct {
		AccessToken  string `json:"accessToken"`
		RefreshToken string `json:"refreshToken"`
		User         struct {
			ID    string `json:"id"`
			Email string `json:"email"`
		} `json:"user"`
	}
	if err := json.Unmarshal(res.Body.Bytes(), &regResp); err != nil {
		t.Fatalf("decode register: %v", err)
	}
	if regResp.AccessToken == "" || regResp.RefreshToken == "" {
		t.Fatalf("expected non-empty access & refresh tokens")
	}

	// 3. Duplicate email rejected
	dup := doJSON(t, handler, http.MethodPost, "/api/v1/auth/register", "", map[string]any{
		"email":    "diljot@rowe.app",
		"password": "AnotherPassword123",
	})
	if dup.Code != http.StatusConflict {
		t.Fatalf("duplicate register expected 409, got %d", dup.Code)
	}

	// 4. Idempotent refresh token (keeps refresh token valid across retries/restarts until logout)
	ref := doJSON(t, handler, http.MethodPost, "/api/v1/auth/refresh", "", map[string]any{
		"refreshToken": regResp.RefreshToken,
	})
	if ref.Code != http.StatusOK {
		t.Fatalf("refresh expected 200, got %d: %s", ref.Code, ref.Body.String())
	}
	var refResp struct {
		AccessToken  string `json:"accessToken"`
		RefreshToken string `json:"refreshToken"`
	}
	_ = json.Unmarshal(ref.Body.Bytes(), &refResp)

	// Reusing refresh token must continue succeeding until explicit logout
	reused := doJSON(t, handler, http.MethodPost, "/api/v1/auth/refresh", "", map[string]any{
		"refreshToken": regResp.RefreshToken,
	})
	if reused.Code != http.StatusOK {
		t.Fatalf("idempotent refresh token expected 200, got %d", reused.Code)
	}

	token := refResp.AccessToken

	// 5. Save Zero-Knowledge Vault Key Envelope (PIN-wrapped on client)
	putVault := doJSON(t, handler, http.MethodPut, "/api/v1/vault", token, map[string]any{
		"wrappedKey":    "BASE64_CIPHERTEXT_WRAPPED_VAULT_KEY",
		"salt":          "BASE64_RANDOM_SALT",
		"nonce":         "BASE64_GCM_NONCE",
		"kdfIterations": 210000,
		"pinLength":     6,
	})
	if putVault.Code != http.StatusOK {
		t.Fatalf("put vault expected 200, got %d: %s", putVault.Code, putVault.Body.String())
	}

	// 6. Push both an unlocked note and a locked E2EE note (even if payloadJson is accidentally sent, server strips it)
	push := doJSON(t, handler, http.MethodPost, "/api/v1/sync/push", token, map[string]any{
		"documents": []map[string]any{
			{
				"id":          "doc-normal",
				"spaceId":     "space-1",
				"title":       "Daily Notes",
				"isLocked":    false,
				"payloadJson": `{"blocks":[{"content":"hello"}]}`,
			},
			{
				"id":               "doc-secret",
				"spaceId":          "space-1",
				"title":            "Private Journal",
				"isLocked":         true,
				"payloadJson":      `{"blocks":[{"content":"SHOULD_BE_STRIPPED"}]}`,
				"encryptedPayload": "AES256GCM_OPAQUE_CIPHERTEXT_BASE64",
			},
		},
	})
	if push.Code != http.StatusOK {
		t.Fatalf("sync push expected 200, got %d: %s", push.Code, push.Body.String())
	}

	// 7. Pull and verify zero-knowledge invariant on locked note
	pull := doJSON(t, handler, http.MethodGet, "/api/v1/sync/pull?since=0", token, nil)
	if pull.Code != http.StatusOK {
		t.Fatalf("sync pull expected 200, got %d: %s", pull.Code, pull.Body.String())
	}
	var pullResp struct {
		Documents []struct {
			ID               string `json:"id"`
			IsLocked         bool   `json:"isLocked"`
			PayloadJSON      string `json:"payloadJson"`
			EncryptedPayload string `json:"encryptedPayload"`
		} `json:"documents"`
	}
	_ = json.Unmarshal(pull.Body.Bytes(), &pullResp)
	if len(pullResp.Documents) != 2 {
		t.Fatalf("expected 2 synced docs, got %d", len(pullResp.Documents))
	}
	for _, d := range pullResp.Documents {
		if d.ID == "doc-secret" {
			if !d.IsLocked || d.PayloadJSON != "" || d.EncryptedPayload != "AES256GCM_OPAQUE_CIPHERTEXT_BASE64" {
				t.Fatalf("zero-knowledge invariant violated: %+v", d)
			}
		}
	}

	// 8. Adaptive Focus State round-trip (GET empty -> PUT -> GET persisted)
	emptyFocus := doJSON(t, handler, http.MethodGet, "/api/v1/focus/state", token, nil)
	if emptyFocus.Code != http.StatusOK {
		t.Fatalf("get empty focus state expected 200, got %d", emptyFocus.Code)
	}
	sampleFocusJSON := `{"isEnabled":true,"intervals":[{"id":"i1","deviceId":"mac-1","canonicalTarget":"canon:instagram"}]}`
	putFocus := doJSON(t, handler, http.MethodPut, "/api/v1/focus/state", token, map[string]any{
		"stateJson": sampleFocusJSON,
		"updatedAt": time.Now().UTC().UnixMilli(),
	})
	if putFocus.Code != http.StatusOK {
		t.Fatalf("put focus state expected 200, got %d: %s", putFocus.Code, putFocus.Body.String())
	}
	getFocus := doJSON(t, handler, http.MethodGet, "/api/v1/focus/state", token, nil)
	if getFocus.Code != http.StatusOK {
		t.Fatalf("get focus state expected 200, got %d", getFocus.Code)
	}
	var focusResp struct {
		StateJSON string `json:"stateJson"`
		UpdatedAt int64  `json:"updatedAt"`
	}
	if err := json.Unmarshal(getFocus.Body.Bytes(), &focusResp); err != nil {
		t.Fatalf("decode focus state: %v", err)
	}
	if focusResp.StateJSON != sampleFocusJSON || focusResp.UpdatedAt == 0 {
		t.Fatalf("unexpected focus state response: %+v", focusResp)
	}
}

func TestCloudStorageHardcodedAllowlist(t *testing.T) {
	st, err := store.NewSQLiteStore(":memory:")
	if err != nil {
		t.Fatalf("open in-memory sqlite: %v", err)
	}
	defer func() { _ = st.Close() }()

	// Production default config (DisableCloudAllowlistForTests == false)
	cfg := config.Config{
		Addr:               ":0",
		DBPath:             ":memory:",
		JWTSecret:          []byte("0123456789abcdef0123456789abcdef_test_secret"),
		AccessTokenTTL:     15 * time.Minute,
		RefreshTokenTTL:    24 * time.Hour,
		CORSAllowedOrigins: "*",
		RateLimitPerMin:    500,
		AuthRatePerMin:     100,
	}
	handler := httpapi.NewRouter(st, cfg)

	// Unauthorized email cannot register
	blocked := doJSON(t, handler, http.MethodPost, "/api/v1/auth/register", "", map[string]any{
		"email":       "stranger@example.com",
		"password":    "SuperSecurePass123",
		"displayName": "Stranger",
	})
	if blocked.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for unauthorized register, got %d: %s", blocked.Code, blocked.Body.String())
	}

	// Both hardcoded authorized accounts succeed
	for _, allowed := range []string{"cafkeemail@gmail.com", "achubadyal4@gmail.com"} {
		res := doJSON(t, handler, http.MethodPost, "/api/v1/auth/register", "", map[string]any{
			"email":       allowed,
			"password":    "SuperSecurePass123",
			"displayName": "Allowed",
		})
		if res.Code != http.StatusCreated {
			t.Fatalf("expected 201 for %s, got %d: %s", allowed, res.Code, res.Body.String())
		}
		var reg struct {
			AccessToken string `json:"accessToken"`
		}
		_ = json.Unmarshal(res.Body.Bytes(), &reg)
		pull := doJSON(t, handler, http.MethodGet, "/api/v1/sync/pull?since=0", reg.AccessToken, nil)
		if pull.Code != http.StatusOK {
			t.Fatalf("expected 200 sync pull for %s, got %d", allowed, pull.Code)
		}
	}
}
