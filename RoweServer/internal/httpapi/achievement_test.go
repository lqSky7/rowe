package httpapi_test

import (
	"encoding/json"
	"fmt"
	"net/http"
	"testing"

	"rowe-server/internal/model"
)

func TestAchievementJournalIsPrivateAndMergeable(t *testing.T) {
	h, stop := newTestServer(t)
	defer stop()
	const path = "/api/v1/achievements"
	signup := func(email string) string {
		r := doJSON(t, h, "POST", "/api/v1/auth/register", "", map[string]string{"email": email, "password": "AccountPassword123!", "displayName": "Writer"})
		var auth struct {
			AccessToken string `json:"accessToken"`
		}
		if r.Code != http.StatusCreated || json.Unmarshal(r.Body.Bytes(), &auth) != nil || auth.AccessToken == "" {
			t.Fatalf("register: %d", r.Code)
		}
		return auth.AccessToken
	}
	a := signup("author-a@example.com")
	b := signup("author-b@example.com")
	if r := doJSON(t, h, "GET", path, "", nil); r.Code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated: %d", r.Code)
	}
	read := func(token string) model.AchievementLedger {
		r := doJSON(t, h, "GET", path, token, nil)
		var result model.AchievementLedger
		if r.Code != 200 || json.Unmarshal(r.Body.Bytes(), &result) != nil {
			t.Fatalf("read: %d %s", r.Code, r.Body.String())
		}
		return result
	}
	if l := read(a); len(l.Evidence) != 0 {
		t.Fatal("unexpected starter progress")
	}
	key := func(i int) string { return fmt.Sprintf("%064x", i) }
	one := "notes.1"
	l := model.AchievementLedger{Evidence: map[string]map[string]int64{"notes": {key(1): 1000}}, Wear: &model.AchievementWear{BadgeID: &one, ChangedAt: 1000}}
	for i := 0; i < 2; i++ {
		if r := doJSON(t, h, "PUT", path, a, l); r.Code != 200 {
			t.Fatalf("write %d %s", r.Code, r.Body.String())
		}
	}
	other := model.AchievementLedger{Evidence: map[string]map[string]int64{"notes": {key(1): 900, key(2): 1200}}}
	if r := doJSON(t, h, "PUT", path, a, other); r.Code != 200 {
		t.Fatalf("merge: %d", r.Code)
	}
	live := read(a)
	if got := live.Evidence["notes"]; len(got) != 2 || got[key(1)] != 900 {
		t.Fatalf("retry/overlap %v", got)
	}
	if live.Wear == nil || live.Wear.BadgeID == nil || *live.Wear.BadgeID != one {
		t.Fatal("missing worn badge")
	}
	if l := read(b); len(l.Evidence) != 0 || l.Wear != nil {
		t.Fatal("cross-user state")
	}
	other.Wear = &model.AchievementWear{ChangedAt: 2000}
	if r := doJSON(t, h, "PUT", path, a, other); r.Code != 200 {
		t.Fatalf("unequip %d", r.Code)
	}
	if r := doJSON(t, h, "PUT", path, a, l); r.Code != 200 {
		t.Fatalf("retry %d", r.Code)
	}
	if got := read(a).Wear; got == nil || got.BadgeID != nil {
		t.Fatal("stale device re-equipped badge")
	}
	locked := "notes.15"
	l.Wear = &model.AchievementWear{BadgeID: &locked, ChangedAt: 2500}
	if r := doJSON(t, h, "PUT", path, a, l); r.Code != http.StatusBadRequest {
		t.Fatalf("locked selection accepted %d", r.Code)
	}
	l.Wear = nil
	l.Evidence = map[string]map[string]int64{"notes": {"title should not be accepted": 1234}}
	if r := doJSON(t, h, "PUT", path, a, l); r.Code != http.StatusBadRequest {
		t.Fatalf("invalid ID %d", r.Code)
	}
}
