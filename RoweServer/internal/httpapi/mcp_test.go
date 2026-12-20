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

	// 10. Repeating Daily task completed via MCP spawns tomorrow's occurrence cleanly
	repeatCreate := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 8, "method": "tools/call",
		"params": map[string]any{
			"name": "create_task",
			"arguments": map[string]any{
				"title":            "Daily Meditate",
				"date":             "today",
				"repeat_frequency": "Daily",
			},
		},
	})
	var repData map[string]any
	_ = json.Unmarshal([]byte(repeatCreate["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)), &repData)
	repID, _ := repData["taskId"].(string)
	repDone := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 9, "method": "tools/call",
		"params": map[string]any{
			"name":      "update_task",
			"arguments": map[string]any{"task_id": repID, "state": "completed"},
		},
	})
	repDoneText := repDone["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
	if !strings.Contains(repDoneText, "nextOccurrenceTaskId") {
		t.Fatalf("expected completing daily repeating task to spawn next occurrence, got: %s", repDoneText)
	}

	// 11. Resources/list + resources/read dynamic MCP documentation
	resList := callMCP(map[string]any{"jsonrpc": "2.0", "id": 10, "method": "resources/list"})
	resItems := resList["result"].(map[string]any)["resources"].([]any)
	if len(resItems) < 2 {
		t.Fatalf("expected 2 MCP resources, got %d", len(resItems))
	}
	resRead := callMCP(map[string]any{
		"jsonrpc": "2.0", "id": 11, "method": "resources/read",
		"params": map[string]any{"uri": "rowe://docs/agent-guide"},
	})
	guideText := resRead["result"].(map[string]any)["contents"].([]any)[0].(map[string]any)["text"].(string)
	if !strings.Contains(guideText, "Available Tools") || !strings.Contains(guideText, "Daily") {
		t.Fatalf("dynamic agent-guide missing expected sections: %s", guideText)
	}
}

func TestServerBackedConnectionsScopesTokensAndREST(t *testing.T) {
	handler, cleanup := newTestServer(t)
	defer cleanup()

	reqJSON := func(method, targetURL, bearer string, body any) *httptest.ResponseRecorder {
		var raw []byte
		if body != nil {
			raw, _ = json.Marshal(body)
		}
		req := httptest.NewRequest(method, targetURL, bytes.NewReader(raw))
		if body != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	// Register User A and User B
	regA := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/auth/register", "", map[string]any{
		"email": "usera@example.com", "password": "password123", "displayName": "User A",
	})
	var authA map[string]any
	_ = json.Unmarshal(regA.Body.Bytes(), &authA)
	jwtA, _ := authA["accessToken"].(string)

	regB := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/auth/register", "", map[string]any{
		"email": "userb@example.com", "password": "password123", "displayName": "User B",
	})
	var authB map[string]any
	_ = json.Unmarshal(regB.Body.Bytes(), &authB)
	jwtB, _ := authB["accessToken"].(string)

	// Push folders for User A and a stylized document {"blocks":[...],"style":{...}}
	putFolders := reqJSON(http.MethodPut, "https://rowe.example.test/api/v1/folders", jwtA, map[string]any{
		"folders": []map[string]any{
			{"id": "folder-work", "name": "Work", "iconName": "briefcase", "sortOrder": 1000},
			{"id": "folder-personal", "name": "Personal", "iconName": "house", "sortOrder": 2000},
		},
	})
	if putFolders.Code != http.StatusOK {
		t.Fatalf("putFolders expected 200, got %d: %s", putFolders.Code, putFolders.Body.String())
	}

	pushDocs := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/sync/push", jwtA, map[string]any{
		"documents": []map[string]any{
			{
				"id":       "doc-work-1",
				"spaceId":  "space-1",
				"folderId": "folder-work",
				"title":    "Work Spec",
				"payloadJson": `{"blocks":[{"id":"b1","documentId":"doc-work-1","kind":"text","content":"Original line","textStyle":"body","listStyle":"none","alignment":"leading","decoration":"none","color":"Default"}],"style":{"documentColorHex":"#1A1C22","fontFamily":"Serif"}}`,
			},
			{
				"id":          "doc-personal-1",
				"spaceId":     "space-1",
				"folderId":    "folder-personal",
				"title":       "Private Diary",
				"payloadJson": `{"blocks":[{"id":"b2","documentId":"doc-personal-1","kind":"text","content":"Secret personal thought","textStyle":"body","listStyle":"none","alignment":"leading","decoration":"none","color":"Default"}]}`,
			},
		},
	})
	if pushDocs.Code != http.StatusOK {
		t.Fatalf("pushDocs expected 200, got %d", pushDocs.Code)
	}

	// Push User B's doc to verify isolation
	_ = reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/sync/push", jwtB, map[string]any{
		"documents": []map[string]any{
			{"id": "doc-b-1", "spaceId": "space-b", "title": "User B Only", "payloadJson": `[{"id":"bb1","documentId":"doc-b-1","kind":"text","content":"User B data","textStyle":"body","listStyle":"none","alignment":"leading","decoration":"none","color":"Default"}]`},
		},
	})

	// 1. Token-Required MCP connection scoped to Selected Folders (folder-work) + Read and Write
	createMCP := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/connections", jwtA, map[string]any{
		"kind":              "MCP",
		"name":              "Work Agent",
		"documentScope":     "Selected Folders",
		"selectedFolderIds": []string{"folder-work"},
		"permission":        "Read and Write",
		"accessMode":        "Token Required",
	})
	if createMCP.Code != http.StatusCreated {
		t.Fatalf("CreateConnection expected 201, got %d: %s", createMCP.Code, createMCP.Body.String())
	}
	var mcpResp map[string]any
	_ = json.Unmarshal(createMCP.Body.Bytes(), &mcpResp)
	mcpConn := mcpResp["connection"].(map[string]any)
	mcpURL, _ := mcpConn["endpointURL"].(string)
	mcpSecret, _ := mcpResp["secretToken"].(string)
	if !strings.Contains(mcpURL, "/mcp/c/") || !strings.HasPrefix(mcpSecret, "rowe_mcp_") {
		t.Fatalf("unexpected MCP endpointURL=%q or token=%q", mcpURL, mcpSecret)
	}

	// Calling without Bearer token or with wrong token MUST 401
	if unauth := reqJSON(http.MethodPost, mcpURL, "", map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize"}); unauth.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on missing token, got %d", unauth.Code)
	}
	if bad := reqJSON(http.MethodPost, mcpURL, "rowe_mcp_wrong", map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize"}); bad.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on wrong token, got %d", bad.Code)
	}

	// List documents using User A's MCP token -> sees Work Spec ONLY (never Private Diary, never User B)
	listRes := reqJSON(http.MethodPost, mcpURL, mcpSecret, map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "tools/call",
		"params": map[string]any{"name": "list_documents", "arguments": map[string]any{}},
	})
	listText := listRes.Body.String()
	if !strings.Contains(listText, "Work Spec") || strings.Contains(listText, "Private Diary") || strings.Contains(listText, "User B Only") {
		t.Fatalf("Selected Folders scoping failed: %s", listText)
	}

	// Update Work Spec via MCP -> MUST preserve document style {"documentColorHex":"#1A1C22","fontFamily":"Serif"}
	updDoc := reqJSON(http.MethodPost, mcpURL, mcpSecret, map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "tools/call",
		"params": map[string]any{
			"name": "update_document",
			"arguments": map[string]any{
				"document_id": "doc-work-1",
				"markdown":    "Appended via MCP",
				"mode":        "append",
			},
		},
	})
	if updDoc.Code != http.StatusOK {
		t.Fatalf("update_document failed: %s", updDoc.Body.String())
	}
	fetchedDoc := reqJSON(http.MethodGet, "https://rowe.example.test/api/v1/documents/doc-work-1", jwtA, nil)
	if !strings.Contains(fetchedDoc.Body.String(), `#1A1C22`) || !strings.Contains(fetchedDoc.Body.String(), "Appended via MCP") {
		t.Fatalf("expected document style preserved after MCP update, got: %s", fetchedDoc.Body.String())
	}

	// 2. Public Read-Only Tasks-Only API connection -> secret slug URL works without header, blocks writes & docs
	createAPI := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/connections", jwtA, map[string]any{
		"kind":          "API",
		"name":          "ReadOnly Public Tasks API",
		"documentScope": "Tasks Only",
		"permission":    "Read Only",
		"accessMode":    "Public",
	})
	if createAPI.Code != http.StatusCreated {
		t.Fatalf("Create API Connection expected 201, got %d: %s", createAPI.Code, createAPI.Body.String())
	}
	var apiResp map[string]any
	_ = json.Unmarshal(createAPI.Body.Bytes(), &apiResp)
	apiURL, _ := apiResp["connection"].(map[string]any)["endpointURL"].(string)
	if !strings.Contains(apiURL, "/api/v1/ext/c/") {
		t.Fatalf("unexpected API URL: %q", apiURL)
	}

	// Manifest returns 200 without Bearer for Public slug
	manifestRec := reqJSON(http.MethodGet, apiURL, "", nil)
	if manifestRec.Code != http.StatusOK {
		t.Fatalf("expected 200 manifest, got %d: %s", manifestRec.Code, manifestRec.Body.String())
	}
	// Docs blocked on Tasks Only (403)
	docsBlocked := reqJSON(http.MethodGet, apiURL+"/documents", "", nil)
	if docsBlocked.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for Tasks Only /documents, got %d", docsBlocked.Code)
	}
	// Task creation blocked on Read Only (403)
	taskWriteBlocked := reqJSON(http.MethodPost, apiURL+"/tasks", "", map[string]any{"title": "Nope"})
	if taskWriteBlocked.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for Read Only POST /tasks, got %d", taskWriteBlocked.Code)
	}
	// Task listing works (200)
	tasksOK := reqJSON(http.MethodGet, apiURL+"/tasks", "", nil)
	if tasksOK.Code != http.StatusOK {
		t.Fatalf("expected 200 for GET /tasks, got %d: %s", tasksOK.Code, tasksOK.Body.String())
	}
}

func TestMCPClassCreateManageAndSmartPageBreaks(t *testing.T) {
	handler, cleanup := newTestServer(t)
	defer cleanup()

	reqJSON := func(method, targetURL, bearer string, body any) *httptest.ResponseRecorder {
		var raw []byte
		if body != nil {
			raw, _ = json.Marshal(body)
		}
		req := httptest.NewRequest(method, targetURL, bytes.NewReader(raw))
		if body != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	reg := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/auth/register", "", map[string]any{
		"email": "classmcp@example.com", "password": "password123", "displayName": "Class User",
	})
	var auth map[string]any
	_ = json.Unmarshal(reg.Body.Bytes(), &auth)
	jwt, _ := auth["accessToken"].(string)

	callTool := func(id int, name string, args map[string]any) map[string]any {
		res := reqJSON(http.MethodPost, "https://rowe.example.test/mcp", jwt, map[string]any{
			"jsonrpc": "2.0", "id": id, "method": "tools/call",
			"params": map[string]any{"name": name, "arguments": args},
		})
		if res.Code != http.StatusOK {
			t.Fatalf("tool %s expected 200, got %d: %s", name, res.Code, res.Body.String())
		}
		var env map[string]any
		_ = json.Unmarshal(res.Body.Bytes(), &env)
		txt := env["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
		var out map[string]any
		if err := json.Unmarshal([]byte(txt), &out); err != nil {
			t.Fatalf("tool %s returned non-JSON text %q", name, txt)
		}
		return out
	}

	// 1. Create an empty Class via MCP (with empty subtitle and show_solid_bevel: false)
	created := callTool(1, "create_class", map[string]any{
		"title":            "Operating Systems",
		"course_code":      "CS 320",
		"subtitle":         "",
		"pattern":          "Isometric Grid",
		"surface":          "Noir Ink",
		"show_solid_bevel": false,
	})
	docID, _ := created["documentId"].(string)
	if docID == "" || created["isClass"] != true {
		t.Fatalf("expected created class, got %+v", created)
	}

	// Verify sync pull payload ALWAYS includes all 5 classCardStyle keys (no omitted keys that break Swift Codable)
	pullRec := reqJSON(http.MethodGet, "https://rowe.example.test/api/v1/sync/pull?since=0", jwt, nil)
	if pullRec.Code != http.StatusOK {
		t.Fatalf("sync pull expected 200, got %d: %s", pullRec.Code, pullRec.Body.String())
	}
	var pullResp struct {
		Documents []struct {
			ID          string `json:"id"`
			PayloadJSON string `json:"payloadJson"`
		} `json:"documents"`
	}
	_ = json.Unmarshal(pullRec.Body.Bytes(), &pullResp)
	foundPulledClass := false
	for _, d := range pullResp.Documents {
		if d.ID == docID {
			foundPulledClass = true
			for _, key := range []string{`"isClassDocument":true`, `"courseCode":"CS 320"`, `"subtitle":""`, `"pattern":"Isometric Grid"`, `"surface":"Noir Ink"`, `"showSolidBevel":false`} {
				if !strings.Contains(d.PayloadJSON, key) {
					t.Fatalf("expected sync payload to contain %s, got: %s", key, d.PayloadJSON)
				}
			}
		}
	}
	if !foundPulledClass {
		t.Fatalf("expected created class %s in sync pull response", docID)
	}

	// 2. List classes -> should return CS 320 with 1 session
	listed := callTool(2, "list_classes", map[string]any{"query": "CS 320"})
	if int(listed["count"].(float64)) != 1 {
		t.Fatalf("expected 1 class matching CS 320, got %+v", listed)
	}

	// 3. Update class metadata & card style
	updated := callTool(3, "update_class", map[string]any{
		"document_id": docID,
		"subtitle":    "Tue/Thu 2:00 PM · Hall B",
		"pattern":     "Focus Rings",
	})
	styleMap := updated["classCardStyle"].(map[string]any)
	if styleMap["pattern"] != "Focus Rings" || styleMap["subtitle"] != "Tue/Thu 2:00 PM · Hall B" {
		t.Fatalf("update_class did not persist style updates: %+v", updated)
	}

	// 4. Append notes on a DIFFERENT day to an EMPTY class -> must NOT insert an empty page break!
	appendEmpty := callTool(4, "append_class_notes", map[string]any{
		"document_id": docID,
		"date":        "2026-12-04",
		"markdown":    "## Virtual Memory\n- Page tables and TLB shootdowns",
	})
	if appendEmpty["insertedPageBreak"] != false {
		t.Fatalf("expected NO page break when previous page was empty, got %+v", appendEmpty)
	}

	// 5. Append notes on the SAME day -> no page break
	appendSameDay := callTool(5, "append_class_notes", map[string]any{
		"document_id": docID,
		"date":        "2026-12-04",
		"markdown":    "- Multi-level radix page tables",
	})
	if appendSameDay["insertedPageBreak"] != false {
		t.Fatalf("expected NO page break on same day, got %+v", appendSameDay)
	}

	// 6. Append notes on the NEXT day (previous page now has real content) -> MUST insert Page Break!
	appendNextDay := callTool(6, "append_class_notes", map[string]any{
		"document_id": docID,
		"date":        "2026-12-05",
		"markdown":    "## Scheduling\n- CFS red-black tree",
	})
	if appendNextDay["insertedPageBreak"] != true {
		t.Fatalf("expected Page Break when previous page has content, got %+v", appendNextDay)
	}

	// Verify sessionCount is now 2
	listedAfter := callTool(7, "list_classes", map[string]any{})
	firstClass := listedAfter["classes"].([]any)[0].(map[string]any)
	if int(firstClass["sessionCount"].(float64)) != 2 {
		t.Fatalf("expected sessionCount=2 after 1 real page break, got %+v", firstClass)
	}

	// 7. Trash class via delete_class
	deleted := callTool(8, "delete_class", map[string]any{"document_id": docID})
	if deleted["trashed"] != true {
		t.Fatalf("expected trashed=true, got %+v", deleted)
	}
}

func TestMCPOAuthConnectionClientIDAndSecret(t *testing.T) {
	handler, cleanup := newTestServer(t)
	defer cleanup()

	reqJSON := func(method, targetURL, bearer string, body any) *httptest.ResponseRecorder {
		var raw []byte
		if body != nil {
			raw, _ = json.Marshal(body)
		}
		req := httptest.NewRequest(method, targetURL, bytes.NewReader(raw))
		if body != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	reg := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/auth/register", "", map[string]any{
		"email": "oauthconn@example.com", "password": "password123", "displayName": "OAuth Conn User",
	})
	var auth map[string]any
	_ = json.Unmarshal(reg.Body.Bytes(), &auth)
	jwt, _ := auth["accessToken"].(string)

	// 1. Create an OAuth MCP connection -> receives endpointURL, id (Client ID), and secretToken (Client Secret)
	createRec := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/connections", jwt, map[string]any{
		"kind":          "MCP",
		"name":          "Gemini Connected App",
		"documentScope": "All Documents",
		"permission":    "Read and Write",
		"accessMode":    "OAuth (Sign-In Required)",
	})
	if createRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 create OAuth MCP connection, got %d: %s", createRec.Code, createRec.Body.String())
	}
	var createResp map[string]any
	_ = json.Unmarshal(createRec.Body.Bytes(), &createResp)
	conn := createResp["connection"].(map[string]any)
	clientID, _ := conn["id"].(string)
	mcpURL, _ := conn["endpointURL"].(string)
	clientSecret, _ := createResp["secretToken"].(string)
	if clientID == "" || !strings.HasPrefix(clientSecret, "rowe_cs_") || !strings.Contains(mcpURL, "/mcp/c/"+clientID) {
		t.Fatalf("unexpected OAuth connection payload: id=%q secret=%q url=%q", clientID, clientSecret, mcpURL)
	}

	// 2. Wrong client_secret on client_credentials -> 401 invalid_client
	badForm := url.Values{
		"grant_type":    {"client_credentials"},
		"client_id":     {clientID},
		"client_secret": {"rowe_cs_wrong"},
	}
	badReq := httptest.NewRequest(http.MethodPost, "https://rowe.example.test/oauth/token", strings.NewReader(badForm.Encode()))
	badReq.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	badRec := httptest.NewRecorder()
	handler.ServeHTTP(badRec, badReq)
	if badRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for wrong client_secret, got %d: %s", badRec.Code, badRec.Body.String())
	}

	// 3. Valid client_credentials via HTTP Basic (client_secret_basic) -> 200 + working MCP JWT
	basicForm := url.Values{"grant_type": {"client_credentials"}}
	basicReq := httptest.NewRequest(http.MethodPost, "https://rowe.example.test/oauth/token", strings.NewReader(basicForm.Encode()))
	basicReq.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	basicReq.Header.Set("Authorization", "Basic "+base64.StdEncoding.EncodeToString([]byte(clientID+":"+clientSecret)))
	basicRec := httptest.NewRecorder()
	handler.ServeHTTP(basicRec, basicReq)
	if basicRec.Code != http.StatusOK {
		t.Fatalf("expected 200 for Basic client_credentials, got %d: %s", basicRec.Code, basicRec.Body.String())
	}
	var tokResp map[string]any
	_ = json.Unmarshal(basicRec.Body.Bytes(), &tokResp)
	accessTok, _ := tokResp["access_token"].(string)
	if accessTok == "" {
		t.Fatalf("expected access_token from client_credentials, got %+v", tokResp)
	}

	initRec := reqJSON(http.MethodPost, mcpURL, accessTok, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize"})
	if initRec.Code != http.StatusOK {
		t.Fatalf("expected 200 MCP initialize with OAuth token, got %d: %s", initRec.Code, initRec.Body.String())
	}

	// 4. Rotate secret -> old secret rejected, new secret works
	rotRec := reqJSON(http.MethodPut, "https://rowe.example.test/api/v1/connections/"+clientID, jwt, map[string]any{
		"kind":          "MCP",
		"name":          "Gemini Connected App",
		"documentScope": "All Documents",
		"permission":    "Read and Write",
		"accessMode":    "OAuth (Sign-In Required)",
		"rotateSecret":  true,
	})
	if rotRec.Code != http.StatusOK {
		t.Fatalf("expected 200 rotate secret, got %d: %s", rotRec.Code, rotRec.Body.String())
	}
	var rotResp map[string]any
	_ = json.Unmarshal(rotRec.Body.Bytes(), &rotResp)
	newSecret, _ := rotResp["secretToken"].(string)
	if newSecret == "" || newSecret == clientSecret {
		t.Fatalf("expected distinct rotated secret, got %q", newSecret)
	}

	// Old secret fails
	oldForm := url.Values{"grant_type": {"client_credentials"}, "client_id": {clientID}, "client_secret": {clientSecret}}
	oldReq := httptest.NewRequest(http.MethodPost, "https://rowe.example.test/oauth/token", strings.NewReader(oldForm.Encode()))
	oldReq.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	oldRec := httptest.NewRecorder()
	handler.ServeHTTP(oldRec, oldReq)
	if oldRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for rotated-out secret, got %d", oldRec.Code)
	}

	// New secret succeeds
	newForm := url.Values{"grant_type": {"client_credentials"}, "client_id": {clientID}, "client_secret": {newSecret}}
	newReq := httptest.NewRequest(http.MethodPost, "https://rowe.example.test/oauth/token", strings.NewReader(newForm.Encode()))
	newReq.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	newRec := httptest.NewRecorder()
	handler.ServeHTTP(newRec, newReq)
	if newRec.Code != http.StatusOK {
		t.Fatalf("expected 200 for rotated secret, got %d: %s", newRec.Code, newRec.Body.String())
	}
}

func TestMCPNestedDocumentsMarkdownAndCanceledTasks(t *testing.T) {
	handler, cleanup := newTestServer(t)
	defer cleanup()

	reqJSON := func(method, targetURL, bearer string, body any) *httptest.ResponseRecorder {
		var raw []byte
		if body != nil {
			raw, _ = json.Marshal(body)
		}
		req := httptest.NewRequest(method, targetURL, bytes.NewReader(raw))
		if body != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	reg := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/auth/register", "", map[string]any{
		"email": "nested@example.com", "password": "password123", "displayName": "Nested User",
	})
	var auth map[string]any
	_ = json.Unmarshal(reg.Body.Bytes(), &auth)
	jwt, _ := auth["accessToken"].(string)

	callTool := func(id int, name string, args map[string]any) map[string]any {
		res := reqJSON(http.MethodPost, "https://rowe.example.test/mcp", jwt, map[string]any{
			"jsonrpc": "2.0", "id": id, "method": "tools/call",
			"params": map[string]any{"name": name, "arguments": args},
		})
		if res.Code != http.StatusOK {
			t.Fatalf("tool %s expected 200, got %d: %s", name, res.Code, res.Body.String())
		}
		var env map[string]any
		_ = json.Unmarshal(res.Body.Bytes(), &env)
		txt := env["result"].(map[string]any)["content"].([]any)[0].(map[string]any)["text"].(string)
		var out map[string]any
		if err := json.Unmarshal([]byte(txt), &out); err != nil {
			t.Fatalf("tool %s returned non-JSON text %q", name, txt)
		}
		return out
	}

	// 1. Push a parent doc with pageRegular, pageCard (with pageCardStyle), table, url, objectList, and an image block with base64
	parentPayload := `{
		"blocks": [
			{"id":"b-pg","documentId":"doc-parent","kind":"text","content":"Sub Notes","textStyle":"pageRegular","listStyle":"none","indentLevel":0,"alignment":"leading","decoration":"none","color":"Default","subdocumentId":"doc-child-1"},
			{"id":"b-card","documentId":"doc-parent","kind":"text","content":"Design Card","textStyle":"pageCard","listStyle":"none","indentLevel":0,"alignment":"leading","decoration":"none","color":"Default","subdocumentId":"doc-child-2","pageCardStyle":{"theme":"noir","accent":"#112233","showBadge":true}},
			{"id":"b-tbl","documentId":"doc-parent","kind":"table","content":"","textStyle":"body","listStyle":"none","indentLevel":0,"alignment":"leading","decoration":"none","color":"Default","tableData":{"hasHeaderRow":true,"cells":[[{"rawContent":"Key"},{"rawContent":"Val"}],[{"rawContent":"A"},{"rawContent":"1"}]]}},
			{"id":"b-url","documentId":"doc-parent","kind":"url","content":"Rowe Site","textStyle":"body","listStyle":"none","indentLevel":0,"alignment":"leading","decoration":"none","color":"Default","urlString":"https://rowe.example.test"},
			{"id":"b-col","documentId":"doc-parent","kind":"objectList","content":"","textStyle":"body","listStyle":"none","indentLevel":0,"alignment":"leading","decoration":"none","color":"Default","collectionData":{"title":"Roadmap","columns":[{"id":"c1","title":"Item"},{"id":"c2","title":"Status"}],"rows":[{"id":"r1","values":{"c1":"Sync","c2":"Done"}}]}},
			{"id":"b-img","documentId":"doc-parent","kind":"image","content":"Diagram","textStyle":"body","listStyle":"none","indentLevel":0,"alignment":"leading","decoration":"none","color":"Default","imageBase64":"SUPERSECRETBASE64BLOB=="}
		],
		"style":{"fontFamily":"Sans"}
	}`
	childPayload := `{
		"blocks":[{"id":"bc1","documentId":"doc-child-1","kind":"text","content":"Child body keywordxyz","textStyle":"body","listStyle":"none","indentLevel":0,"alignment":"leading","decoration":"none","color":"Default"}],
		"parentDocumentId":"doc-parent",
		"parentBlockId":"b-pg"
	}`

	pushRes := reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/sync/push", jwt, map[string]any{
		"documents": []map[string]any{
			{"id": "doc-parent", "spaceId": "space-1", "title": "Parent Hub", "payloadJson": parentPayload},
			{"id": "doc-child-1", "spaceId": "space-1", "title": "Sub Notes", "payloadJson": childPayload},
		},
	})
	if pushRes.Code != http.StatusOK {
		t.Fatalf("push failed: %d %s", pushRes.Code, pushRes.Body.String())
	}

	// 2. read_document renders pageRegular, pageCard, table, url, objectList cleanly without dumping base64
	readParent := callTool(1, "read_document", map[string]any{"document_id": "doc-parent"})
	md, _ := readParent["markdown"].(string)
	for _, want := range []string{
		"- [Sub Notes](rowe://doc/doc-child-1)",
		"- [Design Card](rowe://doc/doc-child-2) _(Card)_",
		"| Key | Val |",
		"| A | 1 |",
		"[Rowe Site](https://rowe.example.test)",
		"### Roadmap",
		"| Item | Status |",
		"| Sync | Done |",
		"![Diagram](rowe://image/b-img)",
	} {
		if !strings.Contains(md, want) {
			t.Fatalf("expected markdown to contain %q, got:\n%s", want, md)
		}
	}
	if strings.Contains(md, "SUPERSECRETBASE64BLOB") {
		t.Fatalf("markdown must never dump raw base64, got:\n%s", md)
	}
	if int(readParent["subpage_count"].(float64)) != 2 {
		t.Fatalf("expected parent subpage_count=2, got %+v", readParent)
	}

	// 3. list_documents exposes parent_document_id and subpage_count
	listed := callTool(2, "list_documents", map[string]any{})
	docsArr := listed["documents"].([]any)
	foundParent, foundChild := false, false
	for _, item := range docsArr {
		m := item.(map[string]any)
		switch m["id"] {
		case "doc-parent":
			foundParent = true
			if int(m["subpage_count"].(float64)) != 2 {
				t.Fatalf("list_documents expected doc-parent subpage_count=2, got %+v", m)
			}
		case "doc-child-1":
			foundChild = true
			if m["parent_document_id"] != "doc-parent" {
				t.Fatalf("list_documents expected doc-child-1 parent_document_id=doc-parent, got %+v", m)
			}
		}
	}
	if !foundParent || !foundChild {
		t.Fatalf("expected both parent and child in list_documents, got %+v", docsArr)
	}

	// 4. search_documents exposes parent_document_id and subpage_count
	searchRes := callTool(3, "search_documents", map[string]any{"query": "keywordxyz"})
	hits := searchRes["hits"].([]any)
	if len(hits) != 1 {
		t.Fatalf("expected 1 search hit, got %+v", searchRes)
	}
	hit0 := hits[0].(map[string]any)
	if hit0["parent_document_id"] != "doc-parent" || int(hit0["subpage_count"].(float64)) != 0 {
		t.Fatalf("expected search hit hierarchy fields, got %+v", hit0)
	}

	// 5. create_document preserves parent_document_id in envelope
	createdChild := callTool(4, "create_document", map[string]any{
		"title":              "Created Subpage",
		"markdown":           "Nested body",
		"parent_document_id": "doc-parent",
	})
	if createdChild["parent_document_id"] != "doc-parent" {
		t.Fatalf("expected parent_document_id echoed from create_document, got %+v", createdChild)
	}
	createdChildID := createdChild["documentId"].(string)

	// 6. update_document (append) preserves parentDocumentId, parentBlockId, and pageCardStyle losslessly
	_ = callTool(5, "update_document", map[string]any{
		"document_id": "doc-parent",
		"markdown":    "Appended line",
		"mode":        "append",
	})
	fetchedParent := reqJSON(http.MethodGet, "https://rowe.example.test/api/v1/documents/doc-parent", jwt, nil)
	var fetchedParentResp struct {
		Document struct {
			PayloadJSON string `json:"payloadJson"`
		} `json:"document"`
	}
	if err := json.Unmarshal(fetchedParent.Body.Bytes(), &fetchedParentResp); err != nil {
		t.Fatalf("failed to decode fetched parent: %v", err)
	}
	if !strings.Contains(fetchedParentResp.Document.PayloadJSON, `"pageCardStyle"`) || !strings.Contains(fetchedParentResp.Document.PayloadJSON, `#112233`) || !strings.Contains(fetchedParentResp.Document.PayloadJSON, `"showBadge":true`) {
		t.Fatalf("expected pageCardStyle preserved after append update, got: %s", fetchedParentResp.Document.PayloadJSON)
	}

	_ = callTool(6, "update_document", map[string]any{
		"document_id": "doc-child-1",
		"markdown":    "Replaced content",
		"mode":        "replace",
	})
	fetchedChild := reqJSON(http.MethodGet, "https://rowe.example.test/api/v1/documents/doc-child-1", jwt, nil)
	var fetchedChildResp struct {
		Document struct {
			PayloadJSON string `json:"payloadJson"`
		} `json:"document"`
	}
	if err := json.Unmarshal(fetchedChild.Body.Bytes(), &fetchedChildResp); err != nil {
		t.Fatalf("failed to decode fetched child: %v", err)
	}
	if !strings.Contains(fetchedChildResp.Document.PayloadJSON, `"parentDocumentId":"doc-parent"`) || !strings.Contains(fetchedChildResp.Document.PayloadJSON, `"parentBlockId":"b-pg"`) {
		t.Fatalf("expected parentDocumentId/parentBlockId preserved after replace update, got: %s", fetchedChildResp.Document.PayloadJSON)
	}

	fetchedCreatedChild := reqJSON(http.MethodGet, "https://rowe.example.test/api/v1/documents/"+createdChildID, jwt, nil)
	var fetchedCreatedResp struct {
		Document struct {
			PayloadJSON string `json:"payloadJson"`
		} `json:"document"`
	}
	if err := json.Unmarshal(fetchedCreatedChild.Body.Bytes(), &fetchedCreatedResp); err != nil {
		t.Fatalf("failed to decode created child: %v", err)
	}
	if !strings.Contains(fetchedCreatedResp.Document.PayloadJSON, `"parentDocumentId":"doc-parent"`) {
		t.Fatalf("expected parentDocumentId stored in created subpage payload, got: %s", fetchedCreatedResp.Document.PayloadJSON)
	}

	// 7. Canceled task handling & originDocumentTitle
	taskDocPayload := `[{"id":"t-cancel-1","documentId":"tasks-day-2026-12-20","kind":"text","content":"Drop old task","textStyle":"body","listStyle":"todo","alignment":"leading","decoration":"none","color":"Default","task":{"state":0,"isInbox":true,"originDocumentTitle":"Parent Hub"}}]`
	_ = reqJSON(http.MethodPost, "https://rowe.example.test/api/v1/sync/push", jwt, map[string]any{
		"documents": []map[string]any{
			{"id": "tasks-day-2026-12-20", "spaceId": "space-1", "title": "Tasks", "payloadJson": taskDocPayload},
		},
	})

	canceled := callTool(7, "update_task", map[string]any{"task_id": "t-cancel-1", "state": "canceled"})
	if canceled["state"] != "canceled" || canceled["canceledDate"] == "" || canceled["canceledDate"] == nil {
		t.Fatalf("expected canceled state with canceledDate, got %+v", canceled)
	}
	if canceled["originDocumentTitle"] != "Parent Hub" {
		t.Fatalf("expected originDocumentTitle preserved, got %+v", canceled)
	}

	tasksAll := callTool(8, "list_tasks", map[string]any{"include_completed": true})
	allArr := tasksAll["tasks"].([]any)
	if len(allArr) != 1 {
		t.Fatalf("expected 1 task when include_completed=true, got %+v", tasksAll)
	}
	t0 := allArr[0].(map[string]any)
	if t0["state"] != "canceled" || t0["canceledDate"] == nil || t0["canceledDate"] == "" || t0["originDocumentTitle"] != "Parent Hub" {
		t.Fatalf("list_tasks did not expose canceled metadata properly: %+v", t0)
	}

	tasksPendingOnly := callTool(9, "list_tasks", map[string]any{"include_completed": false})
	if int(tasksPendingOnly["count"].(float64)) != 0 {
		t.Fatalf("expected 0 pending tasks when canceled excluded, got %+v", tasksPendingOnly)
	}

	// Verify canceled -> pending clears canceledDate
	reopened := callTool(10, "update_task", map[string]any{"task_id": "t-cancel-1", "state": "pending"})
	if reopened["state"] != "pending" {
		t.Fatalf("expected reopened state=pending, got %+v", reopened)
	}
	if _, hasCanceled := reopened["canceledDate"]; hasCanceled {
		t.Fatalf("expected canceledDate cleared when reopened, got %+v", reopened)
	}
}
