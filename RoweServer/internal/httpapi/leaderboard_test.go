package httpapi_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"rowe-server/internal/model"
)

// Use real authenticated endpoints, not a mock clock, fixture board, or submitted client score.
func TestCommunityBoardHTTP(t *testing.T) {
	h, closeServer := newTestServer(t)
	defer closeServer()
	const board = "/api/v1/leaderboard"
	const membership = board + "/membership"
	signup := func(email string) string {
		t.Helper()
		r := doJSON(t, h, "POST", "/api/v1/auth/register", "", map[string]string{"email": email, "password": "AccountPassword123!", "displayName": "Secret Real Name"})
		var auth struct{ AccessToken string }
		if r.Code != http.StatusCreated || json.Unmarshal(r.Body.Bytes(), &auth) != nil || auth.AccessToken == "" {
			t.Fatalf("register %d", r.Code)
		}
		return auth.AccessToken
	}
	a, b, c := signup("board-a@example.com"), signup("board-b@example.com"), signup("board-c@example.com")
	read := func(token string) model.BoardPage {
		t.Helper()
		r := doJSON(t, h, "GET", board+"?period=year", token, nil)
		if r.Code != 200 || !strings.Contains(r.Header().Get("Cache-Control"), "no-store") {
			t.Fatalf("read %d: %s", r.Code, r.Body.String())
		}
		var p model.BoardPage
		if err := json.Unmarshal(r.Body.Bytes(), &p); err != nil {
			t.Fatal(err)
		}
		for _, text := range []string{"Secret Real Name", "example.com", "super-secret", "userId", "evidence", "deviceId", "earnedAt"} {
			if strings.Contains(r.Body.String(), text) {
				t.Fatalf("private field appeared: %s", text)
			}
		}
		return p
	}
	put := func(token string, body any, status int) {
		t.Helper()
		r := doJSON(t, h, "PUT", membership, token, body)
		if r.Code != status {
			t.Fatalf("join want %d got %d %s", status, r.Code, r.Body.String())
		}
	}
	for _, x := range []struct{ method, path string }{{"GET", board}, {"PUT", membership}, {"DELETE", membership}} {
		if r := doJSON(t, h, x.method, x.path, "", nil); r.Code != 401 {
			t.Fatalf("unauthenticated %s=%d", x.method, r.Code)
		}
	}
	for _, query := range []string{"?period=all", "?offset=-1", "?offset=100001", "?offset=x"} {
		if r := doJSON(t, h, "GET", board+query, a, nil); r.Code != 400 {
			t.Fatalf("invalid pagination: %d", r.Code)
		}
	}
	for _, body := range []any{
		map[string]any{"alias": "BlueFox"}, map[string]any{"alias": "BlueFox", "consent": false}, map[string]any{"alias": "BlueFox", "consent": true, "score": 999},
		map[string]any{"alias": "Red@example.com", "consent": true}, map[string]any{"alias": strings.Repeat("a", 2048), "consent": true},
	} {
		put(a, body, 400)
	}
	join := func(token, alias string) { put(token, map[string]any{"alias": alias, "consent": true}, 200) }
	push := func(token, title string) {
		t.Helper()
		r := doJSON(t, h, "POST", "/api/v1/sync/push", token, map[string]any{"documents": []map[string]any{{"id": "super-secret-doc", "spaceId": "super-secret-space", "title": title, "payloadJson": "{}", "isLocked": false}}})
		if r.Code != 200 {
			t.Fatalf("sync %d %s", r.Code, r.Body.String())
		}
	}
	push(a, "super-secret-title") // No backfill from work before consent.
	if p := read(a); p.Joined || p.Me != nil || len(p.Rows) > 0 {
		t.Fatalf("default %+v", p)
	}
	join(a, "BlueFox")
	join(a, "BlueFox")
	join(b, "AmberBee")
	put(b, map[string]any{"alias": "bLuEFox", "consent": true}, 409)
	push(a, "super-secret-title") // Identical after joining is not a scoring write.
	if p := read(a); p.Me == nil || p.Me.ActiveDays != 0 || len(p.Rows) != 2 || p.Rows[0].Alias != "AmberBee" || p.Rows[1].Rank != 1 {
		t.Fatalf("unexpected first board: %+v", p)
	}
	push(a, "super-secret-change")
	push(a, "super-secret-another")
	if p := read(b); len(p.Rows) != 2 || p.Rows[0].ActiveDays != 1 || p.Rows[0].IsMe || p.Me.Rank != 2 {
		t.Fatalf("bad score: %+v", p)
	}
	if p := read(c); p.Joined || len(p.Rows) != 0 || p.Me != nil || p.HasMore {
		t.Fatal("an outsider read member data")
	}
	for i := 0; i < 2; i++ {
		if r := doJSON(t, h, "DELETE", membership, a, nil); r.Code != 200 {
			t.Fatalf("leave %d", r.Code)
		}
	}
	if p := read(b); len(p.Rows) != 1 || p.Rows[0].Alias != "AmberBee" {
		t.Fatal("departed member remained visible")
	}
	push(a, "super-secret-after-leave")
	join(a, "BlueFox")
	if p := read(a); p.Me.ActiveDays != 0 {
		t.Fatal("rejoin recovered old scores")
	}
}
