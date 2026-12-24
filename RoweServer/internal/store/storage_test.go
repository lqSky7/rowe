package store

import (
	"context"
	"errors"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"rowe-server/internal/model"
)

func TestTrialGrandfatheringAndAtomicWrites(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "trial.db")
	open := func(trial bool) *SQLiteStore {
		s, err := OpenWorkspace(path, trial)
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	s := open(false)
	add := func(id string) {
		if err := s.CreateUser(ctx, &model.User{ID: id, Email: id + "@example.test"}); err != nil {
			t.Fatal(err)
		}
	}
	add("legacy")
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	s = open(true)
	add("new")
	large := model.SyncDocument{UserID: "legacy", ID: "a", Title: "é", PayloadJSON: strings.Repeat("x", TrialBytes)}
	if _, err := s.UpsertDocument(ctx, &large); err != nil {
		t.Fatal("legacy", err)
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	s = open(false)
	defer s.Close()
	add("self")
	large.UserID = "self"
	if _, err := s.UpsertDocument(ctx, &large); err != nil {
		t.Fatal("self-host", err)
	}
	large.UserID = "new"
	large.PayloadJSON = large.PayloadJSON[:TrialBytes-3]
	if _, err := s.UpsertDocument(ctx, &large); err != nil {
		t.Fatal("exact limit", err)
	}
	if err := s.UpdateUserAvatar(ctx, "new", "x", ""); !errors.Is(err, ErrStorageFull) {
		t.Fatalf("extra byte: %v", err)
	}
	large.Title = "é!"
	if _, err := s.UpsertDocument(ctx, &large); !errors.Is(err, ErrStorageFull) {
		t.Fatalf("replacement: %v", err)
	}
	before, _, _ := s.GetUserWatermark(ctx, "new")
	_, err := s.UpsertDocumentsBatchWithOptions(ctx, "new", []model.SyncDocument{
		{ID: "a", PayloadJSON: "small"},
		{ID: "b", IsLocked: true, EncryptedPayload: strings.Repeat("z", TrialBytes)},
	}, PushBatchOptions{})
	if !errors.Is(err, ErrStorageFull) {
		t.Fatalf("batch: %v", err)
	}
	after, _, _ := s.GetUserWatermark(ctx, "new")
	old, err := s.GetDocument(ctx, "new", "a")
	if err != nil || old.Title != "é" || old.PayloadJSON != large.PayloadJSON || before != after {
		t.Fatal("rejected batch changed data or watermark")
	}
	if err := s.DeleteDocument(ctx, "new", "a"); err != nil {
		t.Fatal(err)
	}
	if err := s.UpdateUserAvatar(ctx, "new", "x", ""); err != nil {
		t.Fatal("reclaim", err)
	}
}

func TestTrialConcurrentWriters(t *testing.T) {
	s, err := OpenWorkspace(filepath.Join(t.TempDir(), "trial.db"), true)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	ctx := context.Background()
	if err := s.CreateUser(ctx, &model.User{ID: "a", Email: "a@example.test"}); err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	results := make(chan error, 2)
	for _, id := range []string{"a", "b"} {
		wg.Add(1)
		go func(id string) {
			defer wg.Done()
			_, err := s.UpsertDocument(ctx, &model.SyncDocument{ID: id, UserID: "a", PayloadJSON: strings.Repeat("x", TrialBytes/2)})
			results <- err
		}(id)
	}
	wg.Wait()
	a, b := <-results, <-results
	if a == nil {
		a, b = b, a
	}
	if b != nil || !errors.Is(a, ErrStorageFull) {
		t.Fatalf("expected one rejection: %v %v", a, b)
	}
}
