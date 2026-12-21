package httpapi_test

import (
	"encoding/json"
	"fmt"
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
		for _, text := range []string{"Secret Real Name", "example.com", "super-secret", "userId", "evidence", "deviceId", "earnedAt", "changedAt", fmt.Sprintf("%064x", 1), fmt.Sprintf("%064x", 2)} {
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
	const sharePath = board + "/badge-sharing"
	share := func(token string, data any, status int) {
		t.Helper()
		r := doJSON(t, h, "PUT", sharePath, token, data)
		if r.Code != status {
			t.Fatalf("visibility expected %d got %d %s", status, r.Code, r.Body.String())
		}
	}
	share("", map[string]bool{"share": true}, 401)
	share(c, map[string]bool{"share": true}, 403)
	share(a, map[string]any{"share": true, "wornBadgeId": "notes.15"}, 400)
	if p := read(c); p.Joined {
		t.Fatal("badge setting implicitly enrolled a nonmember")
	}
	id := "notes.1"
	ledger := model.AchievementLedger{Evidence: map[string]map[string]int64{"notes": {fmt.Sprintf("%064x", 1): 100}}, Wear: &model.AchievementWear{BadgeID: &id, ChangedAt: 200}}
	wear := func() {
		t.Helper()
		if r := doJSON(t, h, "PUT", "/api/v1/achievements", a, ledger); r.Code != 200 {
			t.Fatalf("wear: %d %s", r.Code, r.Body.String())
		}
	}
	visible := func(expected string) {
		t.Helper()
		p := read(b)
		if p.SharesWornBadge {
			t.Fatal("another user's settings leaked into the viewer's controls")
		}
		for _, r := range p.Rows {
			if r.Alias == "BlueFox" {
				if r.WornBadgeID != expected {
					t.Fatalf("unexpected badge: %q vs %q", r.WornBadgeID, expected)
				}
				return
			}
		}
		t.Fatal("missing participant")
	}
	wear()
	visible("")
	share(a, map[string]bool{"share": true}, 200)
	visible("notes.1")
	if !read(a).SharesWornBadge {
		t.Fatal("missing own opt-in")
	}
	ledger.Wear = &model.AchievementWear{ChangedAt: 300}
	wear()
	visible("")
	ledger.Wear = &model.AchievementWear{BadgeID: &id, ChangedAt: 400}
	wear()
	visible("notes.1")
	second := "pins.1"
	ledger.Evidence["pins"] = map[string]int64{fmt.Sprintf("%064x", 2): 450}
	ledger.Wear = &model.AchievementWear{BadgeID: &second, ChangedAt: 500}
	wear()
	visible("pins.1")
	locked := "pins.15"
	ledger.Wear = &model.AchievementWear{BadgeID: &locked, ChangedAt: 600}
	if r := doJSON(t, h, "PUT", "/api/v1/achievements", a, ledger); r.Code != 400 {
		t.Fatalf("locked badge accepted: %d", r.Code)
	}
	visible("pins.1")
	share(a, map[string]bool{"share": false}, 200)
	visible("")
	// Turn back on then leave; a rejoin must start hidden even if still privately wearing it.
	share(a, map[string]bool{"share": true}, 200)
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
	if p := read(a); p.Me.ActiveDays != 0 || p.Me.WornBadgeID != "" || p.SharesWornBadge {
		t.Fatal("rejoin recovered old scores")
	}
}
