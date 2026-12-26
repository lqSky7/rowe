package store

import (
	"context"
	"errors"
	"fmt"
	"path/filepath"
	"reflect"
	"sync"
	"testing"
	"time"

	"rowe-server/internal/model"
)

func makeOfflineTestStore(t *testing.T) (*SQLiteStore, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "notes.sqlite")
	s, e := NewSQLiteStore(path)
	if e != nil {
		t.Fatal(e)
	}
	for _, id := range []string{"owner", "other"} {
		if err := s.CreateUser(context.Background(), &model.User{ID: id, Email: id + "@example.test"}); err != nil {
			t.Fatal(err)
		}
	}
	return s, path
}

func assertFence(t *testing.T, d model.SyncDocument) {
	t.Helper()
	if !d.OfflinePurged || d.ID == "" || d.UserID != "owner" || d.Version <= 0 || d.DeletedAt == nil || !d.UpdatedAt.Equal(*d.DeletedAt) || d.Title != "" || d.FolderID != "" || d.SpaceID != "" || d.PayloadJSON != "" || d.EncryptedPayload != "" || d.IsLocked || d.IsTrashed || d.IsStarred {
		t.Fatalf("invalid fence: %+v", d)
	}
}

func TestOfflinePurgeColdWarmReopenAndLegacyWrites(t *testing.T) {
	ctx := context.Background()
	s, path := makeOfflineTestStore(t)
	doc := model.SyncDocument{ID: "note", UserID: "owner", SpaceID: "workspace", FolderID: "folder", Title: "private title", IsLocked: true, EncryptedPayload: "inline media", IsStarred: true, IsTrashed: true}
	if _, e := s.UpsertDocument(ctx, &doc); e != nil {
		t.Fatal(e)
	}
	// Some old database versions retained an inline copy as well.
	if e := s.db.exec("UPDATE documents SET payload_json='old plaintext',encrypted_payload='old media' WHERE user_id='owner'"); e != nil {
		t.Fatal(e)
	}
	other := doc
	other.UserID = "other"
	if _, e := s.UpsertDocument(ctx, &other); e != nil {
		t.Fatal(e)
	}
	if _, _, _, e := s.ListDocumentsSinceSnapshot(ctx, "owner", 0); e != nil {
		t.Fatal(e)
	}
	marker, changed, e := s.PurgeOfflineDocument(ctx, "owner", "note")
	if e != nil || !changed {
		t.Fatal(changed, e)
	}
	assertFence(t, marker)
	if marker.Version != 2 {
		t.Fatal(marker.Version)
	}
	again, changed, e := s.PurgeOfflineDocument(ctx, "owner", "note")
	if e != nil || changed || !reflect.DeepEqual(again, marker) {
		t.Fatal(again, changed, e)
	}
	if got, e := s.GetDocument(ctx, "other", "note"); e != nil || got.Title != doc.Title || got.EncryptedPayload != doc.EncryptedPayload {
		t.Fatal(got, e)
	}
	if e := s.db.queryRows("SELECT payload_json,encrypted_payload, (SELECT count(*) FROM document_payloads WHERE user_id='owner') FROM documents WHERE user_id='owner'", nil, func(c []any) error {
		if asString(c[0]) != "" || asString(c[1]) != "" || asInt64(c[2]) != 0 {
			return fmt.Errorf("active payload retained")
		}
		return nil
	}); e != nil {
		t.Fatal(e)
	}
	if _, e := s.GetDocument(ctx, "owner", "note"); !errors.Is(e, ErrNotFound) {
		t.Fatal(e)
	}
	if d, e := s.ListDocumentsSince(ctx, "owner", time.Time{}); e != nil || len(d) != 0 {
		t.Fatal(d, e)
	}
	if d, e := s.GetSyncDocument(ctx, "owner", "note"); e != nil || !reflect.DeepEqual(*d, marker) {
		t.Fatal(d, e)
	}
	if e := s.DeleteDocument(ctx, "owner", "note"); !errors.Is(e, ErrNotFound) {
		t.Fatal(e)
	}
	if _, e := s.UpsertDocument(ctx, &doc); !errors.Is(e, ErrNotFound) {
		t.Fatal(e)
	}
	kept := model.SyncDocument{ID: "otherNote", UserID: "owner", Title: "keep"}
	for _, opts := range []PushBatchOptions{{}, {FastPush: true}, {SinceMs: marker.UpdatedAt.UnixMilli() - 1}} {
		res, e := s.UpsertDocumentsBatchWithOptions(ctx, "owner", []model.SyncDocument{doc, kept}, opts)
		if e != nil || len(res.Conflicts) != 1 || len(res.Saved) != 1 || res.Saved[0].ID != "otherNote" {
			t.Fatal(res, e)
		}
		assertFence(t, res.Conflicts[0])
	}
	// A writer unaware of the new API cannot change, replace, or delete a fence.
	for _, sql := range []string{
		"UPDATE documents SET title='leak' WHERE user_id='owner' AND id='note'",
		"INSERT OR REPLACE INTO documents(id,user_id,space_id,updated_at) VALUES('note','owner','old',8)",
		"INSERT INTO document_payloads(user_id,id,payload_json) VALUES('owner','note','secret')",
	} {
		if e := s.db.exec(sql); e == nil {
			t.Fatal("constraint missing: " + sql)
		}
	}
	if e := s.db.exec("DELETE FROM documents WHERE deleted_at IS NOT NULL"); e != nil {
		t.Fatal(e)
	}
	old := time.Now().Add(-31 * 24 * time.Hour)
	if _, e := s.UpsertDocument(ctx, &model.SyncDocument{ID: "ordinary", UserID: "owner", DeletedAt: &old}); e != nil {
		t.Fatal(e)
	}
	if e := s.Close(); e != nil {
		t.Fatal(e)
	}
	s, e = NewSQLiteStore(path)
	if e != nil {
		t.Fatal(e)
	}
	defer s.Close()
	if d, e := s.GetSyncDocument(ctx, "owner", "note"); e != nil || !reflect.DeepEqual(*d, marker) {
		t.Fatal(d, e)
	}
	if d, e := s.GetDocument(ctx, "owner", "ordinary"); !errors.Is(e, ErrNotFound) {
		t.Fatal(d, e)
	}
	if _, changed, e := s.PurgeOfflineDocument(ctx, "owner", "never-synced"); e != nil || !changed {
		t.Fatal(e)
	}
	if e := s.db.exec("DELETE FROM users WHERE id='owner'"); e != nil {
		t.Fatal(e)
	}
	if e := s.db.queryRows("SELECT count(*) FROM documents WHERE user_id='owner'", nil, func(c []any) error {
		if asInt64(c[0]) != 0 {
			return fmt.Errorf("account cascade retained markers")
		}
		return nil
	}); e != nil {
		t.Fatal(e)
	}
}

func TestOfflinePurgeRollbackPreservesPayloadAndWatermark(t *testing.T) {
	ctx := context.Background()
	s, _ := makeOfflineTestStore(t)
	defer s.Close()
	orig, e := s.UpsertDocument(ctx, &model.SyncDocument{ID: "d", UserID: "owner", Title: "secret", PayloadJSON: "old bytes"})
	if e != nil {
		t.Fatal(e)
	}
	if _, _, _, e = s.ListDocumentsSinceSnapshot(ctx, "owner", 0); e != nil {
		t.Fatal(e)
	}
	ms, seq, _ := s.GetUserWatermark(ctx, "owner")
	if e = s.db.exec(`CREATE TRIGGER fail_purge BEFORE UPDATE ON documents WHEN NEW.offline_purged=1 BEGIN SELECT RAISE(ABORT,'test write failure'); END`); e != nil {
		t.Fatal(e)
	}
	if _, changed, e := s.PurgeOfflineDocument(ctx, "owner", "d"); e == nil || changed {
		t.Fatal(changed, e)
	}
	if m, q, e := s.GetUserWatermark(ctx, "owner"); e != nil || m != ms || q != seq {
		t.Fatal(m, q, e)
	}
	if d, e := s.GetDocument(ctx, "owner", "d"); e != nil || !reflect.DeepEqual(d, orig) {
		t.Fatal(d, e)
	}
	var body string
	if e = s.db.queryRows(`SELECT payload_json FROM document_payloads WHERE user_id='owner' AND id='d'`, nil, func(c []any) error { body = asString(c[0]); return nil }); e != nil || body != "old bytes" {
		t.Fatal(body, e)
	}
	if e = s.db.exec("DROP TRIGGER fail_purge"); e != nil {
		t.Fatal(e)
	}
	if _, changed, e := s.PurgeOfflineDocument(ctx, "owner", "d"); e != nil || !changed {
		t.Fatal(changed, e)
	}
}

func TestOfflinePurgeAndColdReadersConverge(t *testing.T) {
	s, _ := makeOfflineTestStore(t)
	defer s.Close()
	ctx := context.Background()
	const n = 32
	for i := 0; i < n; i++ {
		id := fmt.Sprintf("race-%d", i)
		doc := model.SyncDocument{ID: id, UserID: "owner", Title: "secret", PayloadJSON: "stale writer"}
		if _, e := s.UpsertDocument(ctx, &doc); e != nil {
			t.Fatal(e)
		}
		var wg sync.WaitGroup
		start := make(chan struct{})
		for j := 0; j < 4; j++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				<-start
				_, _, _, e := s.ListDocumentsSinceSnapshot(ctx, "owner", 0)
				if e != nil {
					t.Error(e)
				}
			}()
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			_, e := s.UpsertDocumentsBatch(ctx, []model.SyncDocument{doc})
			if e != nil {
				t.Error(e)
			}
		}()
		close(start)
		if _, _, e := s.PurgeOfflineDocument(ctx, "owner", id); e != nil {
			t.Fatal(e)
		}
		wg.Wait()
		d, e := s.GetSyncDocument(ctx, "owner", id)
		if e != nil {
			t.Fatal(e)
		}
		assertFence(t, *d)
	}
}
