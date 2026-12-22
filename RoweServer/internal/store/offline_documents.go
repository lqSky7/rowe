package store

import (
	"context"
	"time"

	"rowe-server/internal/model"
)

// The permanent fence carries no user content. Database-level guards also cover
// old binaries that only know how to write or expire ordinary tombstones.
func (s *SQLiteStore) migrateOfflineDocuments() error {
	return s.db.withTxAfterCommit(func() error {
		hasColumn := false
		if err := s.db.queryRowsLocked("PRAGMA table_info(documents)", nil, func(c []any) error {
			if asString(c[1]) == "offline_purged" {
				hasColumn = true
			}
			return nil
		}); err != nil {
			return err
		}
		if !hasColumn {
			if err := s.db.execLocked(`ALTER TABLE documents ADD COLUMN offline_purged INTEGER NOT NULL DEFAULT 0 CHECK(offline_purged IN (0,1))`); err != nil {
				return err
			}
		}
		for _, sql := range []string{
			`CREATE TRIGGER IF NOT EXISTS rowe_offline_immutable BEFORE UPDATE ON documents WHEN OLD.offline_purged=1 BEGIN SELECT RAISE(ABORT,'offline document is immutable'); END`,
			`CREATE TRIGGER IF NOT EXISTS rowe_offline_no_replace BEFORE INSERT ON documents WHEN EXISTS(SELECT 1 FROM documents WHERE user_id=NEW.user_id AND id=NEW.id AND offline_purged=1) BEGIN SELECT RAISE(ABORT,'offline document is immutable'); END`,
			`CREATE TRIGGER IF NOT EXISTS rowe_offline_no_expiry BEFORE DELETE ON documents WHEN OLD.offline_purged=1 AND EXISTS(SELECT 1 FROM users WHERE id=OLD.user_id) BEGIN SELECT RAISE(IGNORE); END`,
			`CREATE TRIGGER IF NOT EXISTS rowe_offline_no_payload BEFORE INSERT ON document_payloads WHEN EXISTS(SELECT 1 FROM documents WHERE user_id=NEW.user_id AND id=NEW.id AND offline_purged=1) BEGIN SELECT RAISE(ABORT,'offline document has no payload'); END`,
			`CREATE TRIGGER IF NOT EXISTS rowe_offline_no_payload_update BEFORE UPDATE ON document_payloads WHEN EXISTS(SELECT 1 FROM documents WHERE user_id=NEW.user_id AND id=NEW.id AND offline_purged=1) BEGIN SELECT RAISE(ABORT,'offline document has no payload'); END`,
		} {
			if err := s.db.execLocked(sql); err != nil {
				return err
			}
		}
		return nil
	}, nil)
}

func (s *SQLiteStore) GetDocument(ctx context.Context, userID, docID string) (*model.SyncDocument, error) {
	d, e := s.GetSyncDocument(ctx, userID, docID)
	if e == nil && d.OfflinePurged {
		return nil, ErrNotFound
	}
	return d, e
}

// Creates the permanent fence even if this device never got confirmation of its
// first upload. Thus an in-flight or offline legacy upload can never win.
func (s *SQLiteStore) PurgeOfflineDocument(_ context.Context, userID, docID string) (model.SyncDocument, bool, error) {
	var marker model.SyncDocument
	var changed bool
	err := s.db.withTxAfterCommit(func() error {
		var version int64
		err := s.db.queryRowsLocked(`SELECT version,offline_purged,updated_at FROM documents WHERE user_id=? AND id=?`, []any{userID, docID}, func(c []any) error {
			version = asInt64(c[0])
			if asInt64(c[1]) != 0 {
				t := time.UnixMilli(asInt64(c[2])).UTC()
				marker = model.SyncDocument{ID: docID, UserID: userID, Version: version, OfflinePurged: true, DeletedAt: &t, UpdatedAt: t}
			}
			return nil
		})
		if err != nil || marker.OfflinePurged {
			return err
		}
		_, ms, err := s.nextCommitTimestampLocked(userID)
		if err != nil {
			return err
		}
		if err = s.db.execLocked(`DELETE FROM document_payloads WHERE user_id=? AND id=?`, userID, docID); err != nil {
			return err
		}
		err = s.db.execLocked(`INSERT INTO documents(id,user_id,space_id,offline_purged,version,updated_at,deleted_at)
   VALUES(?,?,'',1,1,?,?) ON CONFLICT(user_id,id) DO UPDATE SET space_id='',folder_id='',title='',is_locked=0,
   payload_json='',encrypted_payload='',is_starred=0,is_trashed=0,offline_purged=1,version=documents.version+1,
   updated_at=excluded.updated_at,deleted_at=excluded.deleted_at`, docID, userID, ms, ms)
		if err != nil {
			return err
		}
		t := time.UnixMilli(ms).UTC()
		marker = model.SyncDocument{ID: docID, UserID: userID, Version: version + 1, OfflinePurged: true, DeletedAt: &t, UpdatedAt: t}
		changed = true
		return nil
	}, func() {
		if changed {
			ms := marker.UpdatedAt.UnixMilli()
			s.txLastMs[userID] = ms
			s.recordUserCommitWatermark(userID, ms, []model.SyncDocument{marker}, "", 0)
		}
	})
	if err != nil {
		return model.SyncDocument{}, false, err
	}
	return marker, changed, nil
}
