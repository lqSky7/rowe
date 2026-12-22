package httpapi_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
)

func TestOfflinePurgeOwnerReceiptAndLegacyMixedPush(t *testing.T) {
	h, close := newTestServer(t)
	defer close()
	owner := registerAndGetToken(t, h, "owner@example.test")
	other := registerAndGetToken(t, h, "other@example.test")
	path := "/api/v1/documents/d/offline"
	doc := map[string]any{"id": "d", "spaceId": "secret-space", "folderId": "secret-folder", "title": "secret-title", "payloadJson": "secret-media"}
	push := func(token string, docs ...map[string]any) string {
		r := doJSON(t, h, http.MethodPost, "/api/v1/sync/push", token, map[string]any{"documents": docs})
		if r.Code != 200 {
			t.Fatalf("push: %d %s", r.Code, r.Body.String())
		}
		return r.Body.String()
	}
	push(owner, doc)
	push(other, doc)
	if r := doJSON(t, h, "DELETE", path, "", nil); r.Code != 401 {
		t.Fatal(r.Code)
	}
	first := doJSON(t, h, "DELETE", path, owner, nil)
	again := doJSON(t, h, "DELETE", path, owner, nil)
	if first.Code != 200 || first.Body.String() != again.Body.String() || strings.Contains(first.Body.String(), "secret-") {
		t.Fatal(first.Code, first.Body, again.Body)
	}
	var ack struct {
		ID, UserID          string
		OfflinePurged       bool
		Version, ServerTime int64
	}
	if e := json.Unmarshal(first.Body.Bytes(), &ack); e != nil || !ack.OfflinePurged || ack.ID != "d" || ack.UserID == "" || ack.Version != 2 || ack.ServerTime <= 0 {
		t.Fatal(ack, e)
	}
	if r := doJSON(t, h, "GET", "/api/v1/documents/d", other, nil); r.Code != 200 || !strings.Contains(r.Body.String(), "secret-media") {
		t.Fatal(r.Code, r.Body)
	}
	resp := push(owner, doc, map[string]any{"id": "ok", "spaceId": "workspace", "title": "okay"})
	if strings.Contains(resp, "secret-") || !strings.Contains(resp, `"conflicts":[{`) || !strings.Contains(resp, `"offlinePurged":true`) || !strings.Contains(resp, `"id":"ok"`) {
		t.Fatal(resp)
	}
	for _, p := range []string{"/api/v1/sync/pull", "/api/v1/documents/d"} {
		r := doJSON(t, h, "GET", p, owner, nil)
		if r.Code != 200 || strings.Contains(r.Body.String(), "secret-") || !strings.Contains(r.Body.String(), `"offlinePurged":true`) {
			t.Fatal(p, r.Code, r.Body)
		}
	}
	forged := doJSON(t, h, "POST", "/api/v1/sync/push", owner, map[string]any{"documents": []map[string]any{{"id": "unrelated", "offlinePurged": true}}})
	if forged.Code != 400 {
		t.Fatal(forged.Code, forged.Body)
	}
}
