package store

import (
	"context"
	"fmt"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"rowe-server/internal/model"
)

func TestCommunityBoardPeriodsTiesPaginationAndIsolation(t *testing.T) {
	ctx := context.Background()
	s, err := NewSQLiteStore(filepath.Join(t.TempDir(), "board.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	account := func(id string) {
		if err := s.CreateUser(ctx, &model.User{ID: id, Email: id + "@example.test", DisplayName: "Private"}); err != nil {
			t.Fatal(err)
		}
		if err := s.JoinBoard(ctx, id, "Alias-"+id); err != nil {
			t.Fatal(err)
		}
	}
	for i := 0; i < 28; i++ {
		account(fmt.Sprintf("%02d", i))
	}
	// Monday 2024-01-01 in UTC, even though the supplied local timestamp is Sunday.
	now := time.Date(2023, 12, 31, 18, 30, 0, 0, time.FixedZone("west", -7*60*60))
	stamp := func(user, day string) {
		d, err := time.Parse(time.DateOnly, day)
		if err != nil {
			t.Fatal(err)
		}
		if err := s.db.withTx(func() error { return s.recordBoardDayLocked(user, d) }); err != nil {
			t.Fatal(err)
		}
	}
	stamp("00", "2023-12-31")
	stamp("00", "2024-01-01")
	stamp("00", "2024-01-01")
	stamp("01", "2024-01-01")
	stamp("01", "2024-01-08")
	stamp("02", "2024-02-01")
	board := func(period string, offset int, at time.Time) model.BoardPage {
		p, err := s.Board(ctx, "27", period, offset, at)
		if err != nil {
			t.Fatal(err)
		}
		return p
	}
	w := board("week", 0, now)
	if w.StartUTC != "2024-01-01" || w.EndUTC != "2024-01-08" || !w.HasMore || len(w.Rows) != 25 || w.Rows[0].Rank != 1 || w.Rows[0].Alias != "Alias-00" || w.Rows[1].Rank != 1 || w.Rows[2].Rank != 3 || w.MeOffset != 25 || w.Me.Rank != 3 || !w.Me.IsMe {
		t.Fatalf("week: %+v", w)
	}
	next := board("week", 25, now)
	if next.HasMore || len(next.Rows) != 3 || next.Rows[2].Alias != "Alias-27" || !next.Rows[2].IsMe || next.Rows[2].Rank != 3 {
		t.Fatalf("next: %+v", next)
	}
	far := board("week", 100, now)
	if len(far.Rows) != 0 || far.Me.Alias != "Alias-27" {
		t.Fatal("self lost off page")
	}
	m := board("month", 0, now)
	if m.EndUTC != "2024-02-01" || m.Rows[0].ActiveDays != 2 || m.Rows[1].ActiveDays != 1 || m.Rows[2].ActiveDays != 0 {
		t.Fatalf("month: %+v", m)
	}
	y := board("year", 0, now)
	if y.EndUTC != "2025-01-01" || y.Rows[2].ActiveDays != 1 || y.Rows[2].Rank != 2 {
		t.Fatalf("year: %+v", y)
	}
	previous := board("week", 0, now.Add(-3*time.Hour))
	if previous.StartUTC != "2023-12-25" || previous.EndUTC != "2024-01-01" || previous.Rows[0].ActiveDays != 1 {
		t.Fatalf("previous week: %+v", previous)
	}
}

func TestCommunityBoardLeaveAgainstAcceptedWriteAndConflict(t *testing.T) {
	ctx := context.Background()
	s, err := NewSQLiteStore(filepath.Join(t.TempDir(), "race.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	const id = "writer"
	if err := s.CreateUser(ctx, &model.User{ID: id, Email: "race@example.test"}); err != nil {
		t.Fatal(err)
	}
	doc := model.SyncDocument{ID: "doc", UserID: id, SpaceID: "local", Title: "pre"}
	push := func(d model.SyncDocument) (*PushBatchResult, error) {
		return s.UpsertDocumentsBatchWithOptions(ctx, id, []model.SyncDocument{d}, PushBatchOptions{})
	}
	if _, err := push(doc); err != nil {
		t.Fatal(err)
	}
	if err := s.JoinBoard(ctx, id, "Writer"); err != nil {
		t.Fatal(err)
	}
	doc.Title = "conflicting"
	doc.BaseVersion = 999
	result, err := push(doc)
	if err != nil || len(result.Conflicts) != 1 {
		t.Fatalf("conflict: %v %v", result, err)
	}
	p, err := s.Board(ctx, id, "year", 0, time.Now())
	if err != nil || p.Me.ActiveDays != 0 {
		t.Fatalf("conflict incorrectly credited: %+v %v", p, err)
	}
	for i := 0; i < 12; i++ {
		if err := s.JoinBoard(ctx, id, "Writer"); err != nil {
			t.Fatal(err)
		}
		doc.Title = fmt.Sprintf("change %d", i)
		doc.BaseVersion = 0
		start := make(chan struct{})
		var wg sync.WaitGroup
		wg.Add(2)
		errs := make(chan error, 2)
		go func(d model.SyncDocument) { defer wg.Done(); <-start; _, e := push(d); errs <- e }(doc)
		go func() { defer wg.Done(); <-start; errs <- s.LeaveBoard(ctx, id) }()
		close(start)
		wg.Wait()
		close(errs)
		for e := range errs {
			if e != nil {
				t.Fatal(e)
			}
		}
		var count int64
		err := s.db.queryRows("SELECT COUNT(*) FROM leaderboard_days WHERE user_id=?", []any{id}, func(c []any) error { count = asInt64(c[0]); return nil })
		if err != nil || count != 0 {
			t.Fatalf("leave race retained activity: %d %v", count, err)
		}
	}
}
