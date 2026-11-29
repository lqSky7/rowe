package httpapi_test

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestRemoteMCPOAuthAndToolsEndToEnd(t *testing.T) {
	handler, cleanup := newTestServer(t)
	defer cleanup()

	doReq := func(method, path, contentType, bearer, body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, "https://rowe.example.test"+path, strings.NewReader(body))
		if contentType != "" {
			req.Header.Set("Content-Type", contentType)
		}
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	// 1. Register a Rowe account first
	reg := doReq(http.MethodPost, "/api/v1/auth/register", "application/json", "", `{"email":"mcpuser@example.com","password":"password123","displayName":"MCP User"}`)
	if reg.Code != http.StatusCreated {
		t.Fatalf("expected 201 register, got %d: %s", reg.Code, reg.Body.String())
	}

	// 2. Unauthenticated POST /mcp must return 401 + WWW-Authenticate pointing to resource metadata
	unauth := doReq(http.MethodPost, "/mcp", "application/json", "", `{"jsonrpc":"2.0","id":1,"method":"initialize"}`)
	wwwAuth := unauth.Header().Get("WWW-Authenticate")
	if unauth.Code != http.StatusUnauthorized || !strings.Contains(wwwAuth, ".well-known/oauth-protected-resource") {
		t.Fatalf("expected 401 with resource_metadata header, got %d (%q)", unauth.Code, wwwAuth)
	}

	// 3. Discovery endpoints
	for _, path := range []string{"/.well-known/oauth-protected-resource", "/.well-known/oauth-authorization-server"} {
		r := doReq(http.MethodGet, path, "", "", "")
		if r.Code != http.StatusOK {
			t.Fatalf("GET %s expected 200, got %d", path, r.Code)
		}
	}

	// 4. Dynamic Client Registration (RFC 7591)
	dcrRec := doReq(http.MethodPost, "/oauth/register", "application/json", "", `{
		"client_name": "RemoteClient",
		"redirect_uris": ["https://client.example/callback"]
	}`)
	if dcrRec.Code != http.StatusCreated {
		t.Fatalf("DCR expected 201, got %d: %s", dcrRec.Code, dcrRec.Body.String())
	}
	var dcr map[string]any
	_ = json.Unmarshal(dcrRec.Body.Bytes(), &dcr)
	clientID, _ := dcr["client_id"].(string)
	if clientID == "" {
		t.Fatalf("expected client_id from DCR, got %+v", dcr)
	}

	// 5. Authorize with PKCE (S256)
	verifier := "test-pkce-verifier-0123456789abcdefghijklmnopqrstuvwxyz"
	sum := sha256.Sum256([]byte(verifier))
	challenge := base64.RawURLEncoding.EncodeToString(sum[:])

	form := url.Values{
		"client_id":             {clientID},
		"redirect_uri":          {"https://client.example/callback"},
		"state":                 {"xyz123"},
		"code_challenge":        {challenge},
		"code_challenge_method": {"S256"},
		"scope":                 {"rowe:read rowe:write"},
		"email":                 {"mcpuser@example.com"},
		"password":              {"password123"},
	}
	authRec := doReq(http.MethodPost, "/oauth/authorize", "application/x-www-form-urlencoded", "", form.Encode())
	if authRec.Code != http.StatusFound {
		t.Fatalf("expected 302 redirect, got %d: %s", authRec.Code, authRec.Body.String())
	}
	loc := authRec.Header().Get("Location")
	parsedLoc, _ := url.Parse(loc)
	code := parsedLoc.Query().Get("code")
	if code == "" || parsedLoc.Query().Get("state") != "xyz123" {
		t.Fatalf("expected code and state in redirect %q", loc)
	}

	// 6. Exchange code + verifier at /oauth/token
	tokForm := url.Values{
		"grant_type":    {"authorization_code"},
		"code":          {code},
		"redirect_uri":  {"https://client.example/callback"},
		"code_verifier": {verifier},
	}
	tokRec := doReq(http.MethodPost, "/oauth/token", "application/x-www-form-urlencoded", "", tokForm.Encode())
	if tokRec.Code != http.StatusOK {
		t.Fatalf("expected 200 from /oauth/token, got %d: %s", tokRec.Code, tokRec.Body.String())
	}
	var tokData map[string]any
	_ = json.Unmarshal(tokRec.Body.Bytes(), &tokData)
	accessToken, _ := tokData["access_token"].(string)
	if accessToken == "" {
		t.Fatalf("expected access_token, got %+v", tokData)
	}

	callMCP := func(payload map[string]any) map[string]any {
		raw, _ := json.Marshal(payload)
		req := httptest.NewRequest(http.MethodPost, "https://rowe.example.test/mcp", bytes.NewReader(raw))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", "Bearer "+accessToken)
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("expected 200 from /mcp, got %d: %s", rec.Code, rec.Body.String())
		}
		var out map[string]any
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
		return out
	}

	// 7. MCP initialize + tools/list
	initRes := callMCP(map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize"})
	if initRes["error"] != nil {
		t.Fatalf("initialize error: %+v", initRes)
	}
	listRes := callMCP(map[string]any{"jsonrpc": "2.0", "id": 2, "method": "tools/list"})
	tools := listRes["result"].(map[string]any)["tools"].([]any)
	if len(tools) < 10 {
		t.Fatalf("expected 10 MCP tools, got %d", len(tools))
	}

	// 8. Create & read document via MCP
	createDocRes := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "tools/call",
		"params": map[string]any{
			"name": "create_document",
			"arguments": map[string]any{
				"title":    "ChatGPT Plan",
				"markdown": "## Goals\n- Ship Remote MCP\n```go\nfmt.Println(\"ok\")\n```",
			},
		},
	})
	docContent := createDocRes["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
	if !strings.Contains(docContent, `"ok": true`) {
		t.Fatalf("create_document failed: %s", docContent)
	}

	readDocRes := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 4, "method": "tools/call",
		"params": map[string]any{
			"name":      "read_document",
			"arguments": map[string]any{"title": "ChatGPT Plan"},
		},
	})
	readText := readDocRes["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
	if !strings.Contains(readText, "Ship Remote MCP") {
		t.Fatalf("read_document missing content: %s", readText)
	}

	// 9. Create, list, complete, and delete task via MCP
	createTaskRes := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 5, "method": "tools/call",
		"params": map[string]any{
			"name":      "create_task",
			"arguments": map[string]any{"title": "Connect ChatGPT to Rowe", "date": "2026-11-29"},
		},
	})
	taskText := createTaskRes["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
	var taskCreated map[string]any
	_ = json.Unmarshal([]byte(taskText), &taskCreated)
	taskID, _ := taskCreated["taskId"].(string)
	if taskID == "" {
		t.Fatalf("expected taskId from create_task, got %s", taskText)
	}

	updRes := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 6, "method": "tools/call",
		"params": map[string]any{
			"name":      "update_task",
			"arguments": map[string]any{"task_id": taskID, "state": "completed"},
		},
	})
	updText := updRes["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
	if !strings.Contains(updText, `"completed"`) {
		t.Fatalf("update_task failed: %s", updText)
	}

	delRes := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 7, "method": "tools/call",
		"params": map[string]any{
			"name":      "delete_task",
			"arguments": map[string]any{"task_id": taskID},
		},
	})
	delText := delRes["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
	if !strings.Contains(delText, `"deleted":true`) {
		t.Fatalf("delete_task failed: %s", delText)
	}

	_ = httptest.NewRecorder()
}
