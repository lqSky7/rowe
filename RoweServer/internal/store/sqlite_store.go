package store

import (
	"context"
	"encoding/json"
	"errors"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"rowe-server/internal/model"
)

const maxGlobalDocCacheBytes = 64 << 20 // 64 MiB bounded write-through cache

var errStopScan = errors.New("stop scan")

type userWatermarkState struct {
	maxUpdatedAtMs int64
	seq            uint64
	loaded         bool
	fullDocsLoaded bool
	docs           map[string]model.SyncDocument
	docsBytes      int64
}

func approxDocBytes(d *model.SyncDocument) int64 {
	return int64(len(d.ID) + len(d.Title) + len(d.PayloadJSON) + len(d.EncryptedPayload) + 128)
}

type SQLiteStore struct {
	db                  *sqliteDB
	trialForNewAccounts bool
	txLastMs            map[string]int64 // guarded by s.db.mu (strict monotonic commit timestamps per user)
	wmMu                sync.RWMutex
	watermarks          map[string]*userWatermarkState
	totalCacheBytes     int64
	lastVacuumMs        atomic.Int64
}

func NewSQLiteStore(path string) (*SQLiteStore, error) {
	return OpenWorkspace(path, false)
}

// OpenWorkspace applies the trial only to accounts registered on this deployment.
func OpenWorkspace(path string, trialForNewAccounts bool) (*SQLiteStore, error) {
	db, err := openSQLite(path)
	if err != nil {
		return nil, err
	}
	s := &SQLiteStore{
		db:                  db,
		trialForNewAccounts: trialForNewAccounts,
		txLastMs:            make(map[string]int64),
		watermarks:          make(map[string]*userWatermarkState),
	}
	if err := s.migrate(); err != nil {
		_ = db.close()
		return nil, err
	}
	return s, nil
}

func (s *SQLiteStore) Close() error {
	s.wmMu.Lock()
	s.watermarks = make(map[string]*userWatermarkState)
	s.totalCacheBytes = 0
	s.wmMu.Unlock()
	return s.db.close()
}

func (s *SQLiteStore) migrate() error {
	stmts := []string{
		`CREATE TABLE IF NOT EXISTS users (
			id TEXT PRIMARY KEY,
			email TEXT NOT NULL UNIQUE,
			display_name TEXT NOT NULL DEFAULT '',
			avatar_base64 TEXT NOT NULL DEFAULT '',
			avatar_mime TEXT NOT NULL DEFAULT '',
			password_hash TEXT NOT NULL,
			created_at INTEGER NOT NULL,
			updated_at INTEGER NOT NULL
		);`,
		`CREATE TABLE IF NOT EXISTS storage_limits (
 user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
 bytes INTEGER NOT NULL CHECK(bytes > 0)
 );`,
		`CREATE TABLE IF NOT EXISTS refresh_sessions (
			id TEXT PRIMARY KEY,
			user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
			token_hash TEXT NOT NULL UNIQUE,
			device TEXT NOT NULL DEFAULT '',
			expires_at INTEGER NOT NULL,
			created_at INTEGER NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_refresh_user ON refresh_sessions(user_id);`,
		`CREATE INDEX IF NOT EXISTS idx_refresh_expires ON refresh_sessions(expires_at);`,
		`CREATE TABLE IF NOT EXISTS vault_keys (
			user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
			wrapped_key TEXT NOT NULL,
			salt TEXT NOT NULL,
			nonce TEXT NOT NULL DEFAULT '',
			kdf_iterations INTEGER NOT NULL,
			pin_length INTEGER NOT NULL DEFAULT 6,
			version INTEGER NOT NULL DEFAULT 1,
			updated_at INTEGER NOT NULL
		);`,
		`CREATE TABLE IF NOT EXISTS documents (
			id TEXT NOT NULL,
			user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
			space_id TEXT NOT NULL,
			folder_id TEXT NOT NULL DEFAULT '',
			title TEXT NOT NULL DEFAULT '',
			is_locked INTEGER NOT NULL DEFAULT 0,
			payload_json TEXT NOT NULL DEFAULT '',
			encrypted_payload TEXT NOT NULL DEFAULT '',
			is_starred INTEGER NOT NULL DEFAULT 0,
			is_trashed INTEGER NOT NULL DEFAULT 0,
			version INTEGER NOT NULL DEFAULT 1,
			updated_at INTEGER NOT NULL,
			deleted_at INTEGER,
			PRIMARY KEY (user_id, id)
		);`,
		`CREATE INDEX IF NOT EXISTS idx_docs_user_updated ON documents(user_id, updated_at);`,
		`CREATE INDEX IF NOT EXISTS idx_docs_user_folder ON documents(user_id, folder_id);`,
		`CREATE INDEX IF NOT EXISTS idx_docs_deleted_at ON documents(deleted_at) WHERE deleted_at IS NOT NULL;`,
		`CREATE TABLE IF NOT EXISTS document_payloads (
			user_id TEXT NOT NULL,
			id TEXT NOT NULL,
			payload_json TEXT NOT NULL DEFAULT '',
			encrypted_payload TEXT NOT NULL DEFAULT '',
			PRIMARY KEY (user_id, id),
			FOREIGN KEY (user_id, id) REFERENCES documents(user_id, id) ON DELETE CASCADE
		);`,
		`CREATE TABLE IF NOT EXISTS leaderboard_members (
            user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
            alias TEXT NOT NULL COLLATE NOCASE UNIQUE
        );`,
		`CREATE TABLE IF NOT EXISTS leaderboard_badge_shares (
            user_id TEXT PRIMARY KEY REFERENCES leaderboard_members(user_id) ON DELETE CASCADE,
            badge_id TEXT
        );`,
		`CREATE TABLE IF NOT EXISTS leaderboard_days (
            user_id TEXT NOT NULL REFERENCES leaderboard_members(user_id) ON DELETE CASCADE,
            day TEXT NOT NULL, PRIMARY KEY(user_id,day)
        ) WITHOUT ROWID;`,
		`CREATE TABLE IF NOT EXISTS achievement_ledgers (
			user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
			ledger_json TEXT NOT NULL
		);`,
		`CREATE TABLE IF NOT EXISTS focus_states (
			user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
			state_json TEXT NOT NULL DEFAULT '',
			updated_at INTEGER NOT NULL
		);`,
		`CREATE TABLE IF NOT EXISTS folders (
			id TEXT NOT NULL,
			user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
			name TEXT NOT NULL DEFAULT '',
			icon_name TEXT NOT NULL DEFAULT 'folder',
			sort_order REAL NOT NULL DEFAULT 0,
			updated_at INTEGER NOT NULL,
			deleted_at INTEGER,
			PRIMARY KEY (user_id, id)
		);`,
		`CREATE TABLE IF NOT EXISTS connections (
			id TEXT PRIMARY KEY,
			user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
			kind TEXT NOT NULL DEFAULT 'MCP',
			name TEXT NOT NULL DEFAULT '',
			document_scope TEXT NOT NULL DEFAULT 'All Documents',
			selected_folder_ids_json TEXT NOT NULL DEFAULT '[]',
			permission TEXT NOT NULL DEFAULT 'Read and Write',
			access_mode TEXT NOT NULL DEFAULT 'Token Required',
			endpoint_slug TEXT NOT NULL UNIQUE,
			token_prefix TEXT NOT NULL DEFAULT '',
			secret_hash TEXT NOT NULL DEFAULT '',
			created_at INTEGER NOT NULL,
			updated_at INTEGER NOT NULL,
			revoked_at INTEGER
		);`,
		`CREATE INDEX IF NOT EXISTS idx_connections_user ON connections(user_id);`,
		`CREATE INDEX IF NOT EXISTS idx_connections_slug ON connections(endpoint_slug);`,
	}
	for _, stmt := range stmts {
		if err := s.db.exec(stmt); err != nil {
			return err
		}
	}
	if err := s.migrateOfflineDocuments(); err != nil {
		return err
	}
	_ = s.db.exec(`ALTER TABLE users ADD COLUMN avatar_base64 TEXT NOT NULL DEFAULT ''`)
	_ = s.db.exec(`ALTER TABLE users ADD COLUMN avatar_mime TEXT NOT NULL DEFAULT ''`)
	nowMs := time.Now().UTC().UnixMilli()
	_ = s.db.exec(`DELETE FROM refresh_sessions WHERE expires_at < ?`, nowMs)
	// Purge soft-deleted document tombstones older than 30 days and reclaim freed SQLite pages.
	tombstoneCutoffMs := nowMs - 30*24*60*60*1000
	_ = s.db.exec(`DELETE FROM documents WHERE offline_purged = 0 AND deleted_at IS NOT NULL AND deleted_at < ?`, tombstoneCutoffMs)
	_ = s.db.exec(`PRAGMA incremental_vacuum(500);`)
	return nil
}

// MARK: - Users

func (s *SQLiteStore) CreateUser(_ context.Context, u *model.User) error {
	email := strings.ToLower(strings.TrimSpace(u.Email))
	now := time.Now().UTC()
	u.Email = email
	if u.CreatedAt.IsZero() {
		u.CreatedAt = now
	}
	u.UpdatedAt = now
	err := s.db.withTx(func() error {
		if err := s.db.execLocked(
			`INSERT INTO users (id, email, display_name, password_hash, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
			u.ID, u.Email, u.DisplayName, u.PasswordHash, u.CreatedAt.UnixMilli(), u.UpdatedAt.UnixMilli(),
		); err != nil {
			return err
		}
		if s.trialForNewAccounts {
			return s.db.execLocked("INSERT INTO storage_limits(user_id,bytes) VALUES (?,?)", u.ID, TrialBytes)
		}
		return nil
	})
	if errors.Is(err, ErrAlreadyExists) {
		return ErrAlreadyExists
	}
	return err
}

func (s *SQLiteStore) GetUserByEmail(_ context.Context, email string) (*model.User, error) {
	email = strings.ToLower(strings.TrimSpace(email))
	var out *model.User
	err := s.db.queryRows(
		`SELECT id, email, display_name, avatar_base64, avatar_mime, password_hash, created_at, updated_at FROM users WHERE email = ? LIMIT 1`,
		[]any{email},
		func(cols []any) error {
			out = &model.User{
				ID:           asString(cols[0]),
				Email:        asString(cols[1]),
				DisplayName:  asString(cols[2]),
				AvatarBase64: asString(cols[3]),
				AvatarMime:   asString(cols[4]),
				PasswordHash: asString(cols[5]),
				CreatedAt:    time.UnixMilli(asInt64(cols[6])).UTC(),
				UpdatedAt:    time.UnixMilli(asInt64(cols[7])).UTC(),
			}
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

func (s *SQLiteStore) GetUserByID(_ context.Context, id string) (*model.User, error) {
	var out *model.User
	err := s.db.queryRows(
		`SELECT id, email, display_name, avatar_base64, avatar_mime, password_hash, created_at, updated_at FROM users WHERE id = ? LIMIT 1`,
		[]any{id},
		func(cols []any) error {
			out = &model.User{
				ID:           asString(cols[0]),
				Email:        asString(cols[1]),
				DisplayName:  asString(cols[2]),
				AvatarBase64: asString(cols[3]),
				AvatarMime:   asString(cols[4]),
				PasswordHash: asString(cols[5]),
				CreatedAt:    time.UnixMilli(asInt64(cols[6])).UTC(),
				UpdatedAt:    time.UnixMilli(asInt64(cols[7])).UTC(),
			}
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

func (s *SQLiteStore) UpdateUserPassword(_ context.Context, userID, passwordHash string) error {
	return s.db.exec(
		`UPDATE users SET password_hash = ?, updated_at = ? WHERE id = ?`,
		passwordHash, time.Now().UTC().UnixMilli(), userID,
	)
}

func (s *SQLiteStore) UpdateUserProfile(_ context.Context, userID, displayName string) error {
	return s.db.exec(
		`UPDATE users SET display_name = ?, updated_at = ? WHERE id = ?`,
		displayName, time.Now().UTC().UnixMilli(), userID,
	)
}

func (s *SQLiteStore) UpdateUserAvatar(_ context.Context, userID, avatarBase64, avatarMime string) error {
	return s.workspaceWrite(userID,
		`UPDATE users SET avatar_base64 = ?, avatar_mime = ?, updated_at = ? WHERE id = ?`,
		avatarBase64, avatarMime, time.Now().UTC().UnixMilli(), userID,
	)
}

// MARK: - Refresh Sessions

func (s *SQLiteStore) CreateRefreshSession(_ context.Context, sess *model.RefreshSession) error {
	// Prune expired sessions so refresh_sessions never grows unbounded.
	_ = s.db.exec(`DELETE FROM refresh_sessions WHERE expires_at < ?`, time.Now().UTC().UnixMilli())
	return s.db.exec(
		`INSERT INTO refresh_sessions (id, user_id, token_hash, device, expires_at, created_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		sess.ID, sess.UserID, sess.TokenHash, sess.Device, sess.ExpiresAt.UnixMilli(), sess.CreatedAt.UnixMilli(),
	)
}

func (s *SQLiteStore) GetRefreshSessionByHash(_ context.Context, tokenHash string) (*model.RefreshSession, error) {
	var out *model.RefreshSession
	err := s.db.queryRows(
		`SELECT id, user_id, token_hash, device, expires_at, created_at FROM refresh_sessions WHERE token_hash = ? LIMIT 1`,
		[]any{tokenHash},
		func(cols []any) error {
			out = &model.RefreshSession{
				ID:        asString(cols[0]),
				UserID:    asString(cols[1]),
				TokenHash: asString(cols[2]),
				Device:    asString(cols[3]),
				ExpiresAt: time.UnixMilli(asInt64(cols[4])).UTC(),
				CreatedAt: time.UnixMilli(asInt64(cols[5])).UTC(),
			}
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

func (s *SQLiteStore) DeleteRefreshSessionByHash(_ context.Context, tokenHash string) error {
	return s.db.exec(`DELETE FROM refresh_sessions WHERE token_hash = ?`, tokenHash)
}

func (s *SQLiteStore) DeleteAllUserSessions(_ context.Context, userID string) error {
	return s.db.exec(`DELETE FROM refresh_sessions WHERE user_id = ?`, userID)
}

// MARK: - Zero-Knowledge Vault Key Envelope

func (s *SQLiteStore) UpsertVaultKey(_ context.Context, env *model.VaultKeyEnvelope) error {
	now := time.Now().UTC()
	env.UpdatedAt = now
	if env.Version < 1 {
		env.Version = 1
	}
	return s.db.exec(
		`INSERT INTO vault_keys (user_id, wrapped_key, salt, nonce, kdf_iterations, pin_length, version, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(user_id) DO UPDATE SET
		   wrapped_key = excluded.wrapped_key,
		   salt = excluded.salt,
		   nonce = excluded.nonce,
		   kdf_iterations = excluded.kdf_iterations,
		   pin_length = excluded.pin_length,
		   version = vault_keys.version + 1,
		   updated_at = excluded.updated_at`,
		env.UserID, env.WrappedKey, env.Salt, env.Nonce, env.KDFIterations, env.PinLength, env.Version, now.UnixMilli(),
	)
}

func (s *SQLiteStore) GetVaultKey(_ context.Context, userID string) (*model.VaultKeyEnvelope, error) {
	var out *model.VaultKeyEnvelope
	err := s.db.queryRows(
		`SELECT user_id, wrapped_key, salt, nonce, kdf_iterations, pin_length, version, updated_at
		 FROM vault_keys WHERE user_id = ? LIMIT 1`,
		[]any{userID},
		func(cols []any) error {
			out = &model.VaultKeyEnvelope{
				UserID:        asString(cols[0]),
				WrappedKey:    asString(cols[1]),
				Salt:          asString(cols[2]),
				Nonce:         asString(cols[3]),
				KDFIterations: int(asInt64(cols[4])),
				PinLength:     int(asInt64(cols[5])),
				Version:       int(asInt64(cols[6])),
				UpdatedAt:     time.UnixMilli(asInt64(cols[7])).UTC(),
			}
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

// MARK: - Documents & Delta Sync

// nextCommitTimestampLocked returns a strictly monotonic per-user Unix-millisecond timestamp.
// Must be called while holding s.db.mu (inside withTx or writer lock).
func (s *SQLiteStore) nextCommitTimestampLocked(userID string) (int64, int64, error) {
	prev, ok := s.txLastMs[userID]
	if !ok {
		if err := s.db.queryRowsLocked(
			`SELECT COALESCE(MAX(updated_at), 0) FROM documents WHERE user_id = ?`,
			[]any{userID},
			func(cols []any) error {
				prev = asInt64(cols[0])
				return nil
			},
		); err != nil {
			return 0, 0, err
		}
		s.txLastMs[userID] = prev
	}
	nowMs := time.Now().UTC().UnixMilli()
	if nowMs <= prev {
		nowMs = prev + 1
	}
	return prev, nowMs, nil
}

func (s *SQLiteStore) recordUserCommitWatermark(userID string, commitMs int64, upserted []model.SyncDocument, deletedID string, deletedAtMs int64) {
	s.wmMu.Lock()
	defer s.wmMu.Unlock()
	st, ok := s.watermarks[userID]
	if !ok {
		st = &userWatermarkState{}
		s.watermarks[userID] = st
	}
	if commitMs > st.maxUpdatedAtMs {
		st.maxUpdatedAtMs = commitMs
	}
	st.seq++
	st.loaded = true

	if st.fullDocsLoaded && st.docs != nil {
		if deletedID != "" {
			if existing, exists := st.docs[deletedID]; exists {
				oldB := approxDocBytes(&existing)
				existing.PayloadJSON = ""
				existing.EncryptedPayload = ""
				existing.Version++
				t := time.UnixMilli(deletedAtMs).UTC()
				existing.UpdatedAt = t
				existing.DeletedAt = &t
				st.docs[deletedID] = existing
				newB := approxDocBytes(&existing)
				st.docsBytes += newB - oldB
				s.totalCacheBytes += newB - oldB
			}
		}
		for i := range upserted {
			d := upserted[i]
			var oldB int64
			if prev, exists := st.docs[d.ID]; exists {
				oldB = approxDocBytes(&prev)
			}
			newB := approxDocBytes(&d)
			delta := newB - oldB
			if s.totalCacheBytes+delta > maxGlobalDocCacheBytes {
				// Evict this user's full cache cleanly to preserve strict global memory bound.
				s.totalCacheBytes -= st.docsBytes
				st.docs = nil
				st.docsBytes = 0
				st.fullDocsLoaded = false
				break
			}
			st.docs[d.ID] = d
			st.docsBytes += delta
			s.totalCacheBytes += delta
		}
	}
}

func (s *SQLiteStore) GetUserWatermark(_ context.Context, userID string) (int64, uint64, error) {
	s.wmMu.RLock()
	st, ok := s.watermarks[userID]
	if ok && st.loaded {
		ms, seq := st.maxUpdatedAtMs, st.seq
		s.wmMu.RUnlock()
		return ms, seq, nil
	}
	s.wmMu.RUnlock()

	var maxMs int64
	if err := s.db.queryRows(
		`SELECT COALESCE(MAX(updated_at), 0) FROM documents WHERE user_id = ?`,
		[]any{userID},
		func(cols []any) error {
			maxMs = asInt64(cols[0])
			return nil
		},
	); err != nil {
		return 0, 0, err
	}

	s.wmMu.Lock()
	st, ok = s.watermarks[userID]
	if !ok {
		st = &userWatermarkState{maxUpdatedAtMs: maxMs, seq: 1, loaded: true}
		s.watermarks[userID] = st
	} else {
		if maxMs > st.maxUpdatedAtMs {
			st.maxUpdatedAtMs = maxMs
		}
		if st.seq == 0 {
			st.seq = 1
		}
		st.loaded = true
	}
	ms, seq := st.maxUpdatedAtMs, st.seq
	s.wmMu.Unlock()
	return ms, seq, nil
}

func (s *SQLiteStore) HasOtherDocumentsSince(_ context.Context, userID, excludeDocID string, sinceMs int64) (bool, error) {
	s.wmMu.RLock()
	if st, ok := s.watermarks[userID]; ok && st.fullDocsLoaded && st.docs != nil {
		for id, d := range st.docs {
			if id != excludeDocID && d.UpdatedAt.UTC().UnixMilli() > sinceMs {
				s.wmMu.RUnlock()
				return true, nil
			}
		}
		s.wmMu.RUnlock()
		return false, nil
	}
	s.wmMu.RUnlock()

	found := false
	err := s.db.queryRows(
		`SELECT 1 FROM documents WHERE user_id = ? AND updated_at > ? AND id != ? LIMIT 1`,
		[]any{userID, sinceMs, excludeDocID},
		func(_ []any) error {
			found = true
			return nil
		},
	)
	return found, err
}

func (s *SQLiteStore) UpsertDocument(_ context.Context, doc *model.SyncDocument) (*model.SyncDocument, error) {
	// Strict zero-knowledge invariant: locked notes must NEVER store plaintext payload_json.
	if doc.OfflinePurged {
		return nil, ErrConflict
	}
	if doc.IsLocked {
		doc.PayloadJSON = ""
	}
	var deletedArg any = nil
	var incomingDeletedMs int64
	hasIncomingDeleted := false
	if doc.DeletedAt != nil {
		doc.PayloadJSON, doc.EncryptedPayload = "", ""
		incomingDeletedMs = doc.DeletedAt.UTC().UnixMilli()
		deletedArg = incomingDeletedMs
		hasIncomingDeleted = true
	}

	var commitMs int64
	var savedDoc model.SyncDocument
	err := s.db.withTxAfterCommit(func() error {
		_, nextMs, err := s.nextCommitTimestampLocked(doc.UserID)
		if err != nil {
			return err
		}
		commitMs = nextMs

		var existingVer int64
		hasExisting := false
		if err := s.db.queryRowsLocked(
			`SELECT version, offline_purged FROM documents WHERE user_id = ? AND id = ? LIMIT 1`,
			[]any{doc.UserID, doc.ID},
			func(cols []any) error {
				if asInt64(cols[1]) != 0 {
					return ErrNotFound
				}
				existingVer = asInt64(cols[0])
				hasExisting = true
				return nil
			},
		); err != nil {
			return err
		}

		if err := s.db.execLocked(
			`INSERT INTO documents (
				id, user_id, space_id, folder_id, title, is_locked,
				payload_json, encrypted_payload, is_starred, is_trashed,
				version, updated_at, deleted_at
			) VALUES (?, ?, ?, ?, ?, ?, '', '', ?, ?, ?, ?, ?)
			ON CONFLICT(user_id, id) DO UPDATE SET
				space_id = excluded.space_id,
				folder_id = excluded.folder_id,
				title = excluded.title,
				is_locked = excluded.is_locked,
				payload_json = '',
				encrypted_payload = '',
				is_starred = excluded.is_starred,
				is_trashed = excluded.is_trashed,
				version = documents.version + 1,
				updated_at = excluded.updated_at,
				deleted_at = excluded.deleted_at`,
			doc.ID, doc.UserID, doc.SpaceID, doc.FolderID, doc.Title, doc.IsLocked,
			doc.IsStarred, doc.IsTrashed,
			max64(1, doc.Version), commitMs, deletedArg,
		); err != nil {
			return err
		}
		if err := s.db.execLocked(
			`INSERT INTO document_payloads (user_id, id, payload_json, encrypted_payload)
			 VALUES (?, ?, ?, ?)
			 ON CONFLICT(user_id, id) DO UPDATE SET
				payload_json = excluded.payload_json,
				encrypted_payload = excluded.encrypted_payload`,
			doc.UserID, doc.ID, doc.PayloadJSON, doc.EncryptedPayload,
		); err != nil {
			return err
		}
		if err := s.checkStorageLocked(doc.UserID); err != nil {
			return err
		}
		savedDoc = *doc
		savedDoc.BaseVersion = 0
		if hasExisting {
			savedDoc.Version = existingVer + 1
		} else {
			savedDoc.Version = max64(1, doc.Version)
		}
		savedDoc.UpdatedAt = time.UnixMilli(commitMs).UTC()
		if hasIncomingDeleted {
			delT := time.UnixMilli(incomingDeletedMs).UTC()
			savedDoc.DeletedAt = &delT
		} else {
			savedDoc.DeletedAt = nil
		}
		return nil
	}, func() {
		s.txLastMs[doc.UserID] = commitMs
		s.recordUserCommitWatermark(doc.UserID, commitMs, []model.SyncDocument{savedDoc}, "", 0)
	})
	if err != nil {
		return nil, err
	}
	return &savedDoc, nil
}

// UpsertDocumentsBatch atomically upserts all documents in a single SQLite transaction.
// Identical no-op pushes skip the SQLite write so they never churn WAL/freelist pages or bump version/updated_at.
func (s *SQLiteStore) UpsertDocumentsBatch(ctx context.Context, docs []model.SyncDocument) ([]model.SyncDocument, error) {
	if len(docs) == 0 {
		return make([]model.SyncDocument, 0), nil
	}
	res, err := s.UpsertDocumentsBatchWithOptions(ctx, docs[0].UserID, docs, PushBatchOptions{})
	if err != nil {
		return nil, err
	}
	return res.Saved, nil
}

const (
	maxInlineRemoteUpdates      = 20
	maxInlineRemoteUpdatesBytes = 2 << 20 // 2 MiB cap for inline piggybacked remoteUpdates
)

// UpsertDocumentsBatchWithOptions executes an atomic batch upsert with optional Optimistic Concurrency Control (OCC)
// and single-RTT watermark safety (piggybacking unseen remote updates since opts.SinceMs when non-empty).
func (s *SQLiteStore) UpsertDocumentsBatchWithOptions(_ context.Context, userID string, docs []model.SyncDocument, opts PushBatchOptions) (*PushBatchResult, error) {
	res := &PushBatchResult{
		Saved: make([]model.SyncDocument, 0, len(docs)),
	}
	if len(docs) == 0 {
		maxMs, _, err := s.GetUserWatermark(context.Background(), userID)
		if err != nil {
			return nil, err
		}
		if maxMs == 0 {
			maxMs = max64(1, time.Now().UTC().UnixMilli()-1)
		}
		res.ServerTimeMs = maxMs
		res.WatermarkSafe = (opts.SinceMs > 0 && maxMs <= opts.SinceMs)
		return res, nil
	}

	var wroteAny bool
	var commitMs int64
	var prevUserMaxMs int64
	var writtenDocs []model.SyncDocument
	pushedIDs := make(map[string]struct{}, len(docs))

	err := s.db.withTxAfterCommit(func() error {
		prev, nextMs, err := s.nextCommitTimestampLocked(userID)
		if err != nil {
			return err
		}
		prevUserMaxMs = prev
		commitMs = nextMs

		var txLocalWritten map[string]model.SyncDocument

		for i := range docs {
			doc := docs[i]
			if doc.OfflinePurged || (doc.UserID != "" && doc.UserID != userID) {
				return ErrConflict
			}
			doc.UserID = userID
			pushedIDs[doc.ID] = struct{}{}
			if doc.IsLocked {
				doc.PayloadJSON = ""
			}
			var deletedArg any = nil
			var incomingDeletedMs int64
			hasIncomingDeleted := false
			if doc.DeletedAt != nil {
				doc.PayloadJSON, doc.EncryptedPayload = "", ""
				incomingDeletedMs = doc.DeletedAt.UTC().UnixMilli()
				deletedArg = incomingDeletedMs
				hasIncomingDeleted = true
			}

			var existing *model.SyncDocument
			usedCache := false
			if txLocalWritten != nil {
				if d, ok := txLocalWritten[doc.ID]; ok {
					cp := d
					existing = &cp
					usedCache = true
				}
			}
			if !usedCache {
				s.wmMu.RLock()
				if st, ok := s.watermarks[userID]; ok && st.fullDocsLoaded && st.docs != nil {
					usedCache = true
					if d, exists := st.docs[doc.ID]; exists {
						cp := d
						existing = &cp
					}
				}
				s.wmMu.RUnlock()
			}
			if !usedCache {
				if err := s.db.queryRowsLocked(
					`SELECT d.id, d.user_id, d.space_id, d.folder_id, d.title, d.is_locked,
					        CASE WHEN p.id IS NOT NULL THEN p.payload_json ELSE d.payload_json END,
					        CASE WHEN p.id IS NOT NULL THEN p.encrypted_payload ELSE d.encrypted_payload END,
					        d.is_starred, d.is_trashed,
					        d.version, d.updated_at, d.deleted_at, d.offline_purged
					 FROM documents d
					 LEFT JOIN document_payloads p ON p.user_id = d.user_id AND p.id = d.id
					 WHERE d.user_id = ? AND d.id = ? LIMIT 1`,
					[]any{doc.UserID, doc.ID},
					func(cols []any) error {
						d := scanDocument(cols)
						existing = &d
						return nil
					},
				); err != nil {
					return err
				}
			}

			if existing != nil && existing.OfflinePurged {
				res.Conflicts = append(res.Conflicts, *existing)
				continue
			}
			identicalToExisting := false
			if existing != nil {
				existingHasDeleted := existing.DeletedAt != nil
				sameDeleted := existingHasDeleted == hasIncomingDeleted &&
					(!existingHasDeleted || existing.DeletedAt.UTC().UnixMilli() == incomingDeletedMs)
				if existing.SpaceID == doc.SpaceID &&
					existing.FolderID == doc.FolderID &&
					existing.Title == doc.Title &&
					existing.IsLocked == doc.IsLocked &&
					existing.PayloadJSON == doc.PayloadJSON &&
					existing.EncryptedPayload == doc.EncryptedPayload &&
					existing.IsStarred == doc.IsStarred &&
					existing.IsTrashed == doc.IsTrashed &&
					sameDeleted {
					identicalToExisting = true
				}
			}

			if identicalToExisting {
				res.Saved = append(res.Saved, *existing)
				continue
			}

			// Optimistic Concurrency Control (OCC):
			// Protect concurrent edits from being silently clobbered during fastPush or versioned pushes.
			if existing != nil {
				versionMismatch := doc.BaseVersion > 0 && existing.Version != doc.BaseVersion
				firstWriteCollision := opts.FastPush && doc.BaseVersion == 0
				if versionMismatch || firstWriteCollision {
					res.Conflicts = append(res.Conflicts, *existing)
					continue
				}
			}

			payloadChanged := existing == nil || existing.PayloadJSON != doc.PayloadJSON || existing.EncryptedPayload != doc.EncryptedPayload
			if !payloadChanged {
				// Metadata-only update: leaves document_payloads (and any legacy inline payload) untouched,
				// avoiding multi-MB overflow page rewrites in SQLite WAL.
				if err := s.db.execLocked(
					`UPDATE documents SET
						space_id = ?,
						folder_id = ?,
						title = ?,
						is_locked = ?,
						is_starred = ?,
						is_trashed = ?,
						version = documents.version + 1,
						updated_at = ?,
						deleted_at = ?
					 WHERE user_id = ? AND id = ?`,
					doc.SpaceID, doc.FolderID, doc.Title, doc.IsLocked,
					doc.IsStarred, doc.IsTrashed, commitMs, deletedArg,
					doc.UserID, doc.ID,
				); err != nil {
					return err
				}
			} else {
				if err := s.db.execLocked(
					`INSERT INTO documents (
						id, user_id, space_id, folder_id, title, is_locked,
						payload_json, encrypted_payload, is_starred, is_trashed,
						version, updated_at, deleted_at
					) VALUES (?, ?, ?, ?, ?, ?, '', '', ?, ?, ?, ?, ?)
					ON CONFLICT(user_id, id) DO UPDATE SET
						space_id = excluded.space_id,
						folder_id = excluded.folder_id,
						title = excluded.title,
						is_locked = excluded.is_locked,
						payload_json = '',
						encrypted_payload = '',
						is_starred = excluded.is_starred,
						is_trashed = excluded.is_trashed,
						version = documents.version + 1,
						updated_at = excluded.updated_at,
						deleted_at = excluded.deleted_at`,
					doc.ID, doc.UserID, doc.SpaceID, doc.FolderID, doc.Title, doc.IsLocked,
					doc.IsStarred, doc.IsTrashed,
					max64(1, doc.Version), commitMs, deletedArg,
				); err != nil {
					return err
				}
				if err := s.db.execLocked(
					`INSERT INTO document_payloads (user_id, id, payload_json, encrypted_payload)
					 VALUES (?, ?, ?, ?)
					 ON CONFLICT(user_id, id) DO UPDATE SET
						payload_json = excluded.payload_json,
						encrypted_payload = excluded.encrypted_payload`,
					doc.UserID, doc.ID, doc.PayloadJSON, doc.EncryptedPayload,
				); err != nil {
					return err
				}
			}
			wroteAny = true
			res.ChangedIDs = append(res.ChangedIDs, doc.ID)

			newVersion := max64(1, doc.Version)
			if existing != nil {
				newVersion = existing.Version + 1
			}
			out := doc
			out.BaseVersion = 0
			out.Version = newVersion
			out.UpdatedAt = time.UnixMilli(commitMs).UTC()
			if hasIncomingDeleted {
				delT := time.UnixMilli(incomingDeletedMs).UTC()
				out.DeletedAt = &delT
			} else {
				out.DeletedAt = nil
			}
			res.Saved = append(res.Saved, out)
			writtenDocs = append(writtenDocs, out)
			if len(docs) > 1 {
				if txLocalWritten == nil {
					txLocalWritten = make(map[string]model.SyncDocument, len(docs))
				}
				txLocalWritten[out.ID] = out
			}
		}

		if wroteAny {
			if err := s.checkStorageLocked(userID); err != nil {
				return err
			}
			// Only successfully changed documents count. Empty, identical, conflict-only and
			// read/poll requests cannot earn activity; a later rollback also rolls back the day.
			if err := s.recordBoardDayLocked(userID, time.Now()); err != nil {
				return err
			}
			res.ServerTimeMs = commitMs
		} else if prevUserMaxMs > 0 {
			res.ServerTimeMs = prevUserMaxMs
		} else {
			res.ServerTimeMs = max64(1, time.Now().UTC().UnixMilli()-1)
		}

		// Single-RTT watermark safety: when client provides SinceMs, check if any other docs changed since SinceMs.
		if opts.SinceMs > 0 {
			if prevUserMaxMs <= opts.SinceMs {
				// Fast path (99% case): zero other documents changed since client's watermark -> zero SQL queries!
				res.WatermarkSafe = len(res.Conflicts) == 0
			} else {
				var inlineBytes int
				truncated := false
				if err := s.db.queryRowsLocked(
					`SELECT d.id, d.user_id, d.space_id, d.folder_id, d.title, d.is_locked,
					        CASE WHEN p.id IS NOT NULL THEN p.payload_json ELSE d.payload_json END,
					        CASE WHEN p.id IS NOT NULL THEN p.encrypted_payload ELSE d.encrypted_payload END,
					        d.is_starred, d.is_trashed,
					        d.version, d.updated_at, d.deleted_at, d.offline_purged
					 FROM documents d
					 LEFT JOIN document_payloads p ON p.user_id = d.user_id AND p.id = d.id
					 WHERE d.user_id = ? AND d.updated_at > ?
					 ORDER BY d.updated_at ASC`,
					[]any{userID, opts.SinceMs},
					func(cols []any) error {
						d := scanDocument(cols)
						if _, wasPushed := pushedIDs[d.ID]; wasPushed {
							return nil
						}
						if wroteAny && d.UpdatedAt.UTC().UnixMilli() >= commitMs {
							return nil
						}
						docBytes := len(d.PayloadJSON) + len(d.EncryptedPayload) + len(d.Title) + 128
						if len(res.RemoteUpdates) >= maxInlineRemoteUpdates ||
							(len(res.RemoteUpdates) > 0 && inlineBytes+docBytes > maxInlineRemoteUpdatesBytes) {
							truncated = true
							return errStopScan
						}
						res.RemoteUpdates = append(res.RemoteUpdates, d)
						inlineBytes += docBytes
						return nil
					},
				); err != nil && !errors.Is(err, errStopScan) {
					return err
				}
				res.HasMoreRemoteChanges = truncated
				res.WatermarkSafe = !truncated && len(res.Conflicts) == 0
			}
		}
		return nil
	}, func() {
		if wroteAny {
			s.txLastMs[userID] = commitMs
			s.recordUserCommitWatermark(userID, commitMs, writtenDocs, "", 0)
		}
	})
	if err != nil {
		return nil, err
	}
	return res, nil
}

func (s *SQLiteStore) GetSyncDocument(_ context.Context, userID, docID string) (*model.SyncDocument, error) {
	s.wmMu.RLock()
	if st, ok := s.watermarks[userID]; ok && st.fullDocsLoaded && st.docs != nil {
		if d, exists := st.docs[docID]; exists {
			s.wmMu.RUnlock()
			cp := d
			return &cp, nil
		}
		s.wmMu.RUnlock()
		return nil, ErrNotFound
	}
	s.wmMu.RUnlock()

	var out *model.SyncDocument
	err := s.db.queryRows(
		`SELECT d.id, d.user_id, d.space_id, d.folder_id, d.title, d.is_locked,
		        CASE WHEN p.id IS NOT NULL THEN p.payload_json ELSE d.payload_json END,
		        CASE WHEN p.id IS NOT NULL THEN p.encrypted_payload ELSE d.encrypted_payload END,
		        d.is_starred, d.is_trashed,
		        d.version, d.updated_at, d.deleted_at, d.offline_purged
		 FROM documents d
		 LEFT JOIN document_payloads p ON p.user_id = d.user_id AND p.id = d.id
		 WHERE d.user_id = ? AND d.id = ? LIMIT 1`,
		[]any{userID, docID},
		func(cols []any) error {
			d := scanDocument(cols)
			out = &d
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

func (s *SQLiteStore) ListDocumentsSince(_ context.Context, userID string, since time.Time) ([]model.SyncDocument, error) {
	docs, _, _, err := s.ListDocumentsSinceSnapshot(context.Background(), userID, since.UTC().UnixMilli())
	// Only sync-specific entry points expose deletion fences.
	out := docs[:0]
	for _, d := range docs {
		if !d.OfflinePurged {
			out = append(out, d)
		}
	}
	return out, err
}

// ListDocumentsSinceSnapshot returns all documents updated strictly after sinceMs along with an exact
// snapshot-consistent server watermark (guaranteed <= any uncommitted concurrent write's updated_at).
func (s *SQLiteStore) ListDocumentsSinceSnapshot(_ context.Context, userID string, sinceMs int64) ([]model.SyncDocument, int64, uint64, error) {
	// Fast path: serve from bounded write-through RAM cache when warm (zero SQLite / CGO overhead).
	s.wmMu.RLock()
	if st, ok := s.watermarks[userID]; ok && st.fullDocsLoaded && st.docs != nil {
		docs := make([]model.SyncDocument, 0, len(st.docs))
		var maxMs int64
		for _, d := range st.docs {
			ms := d.UpdatedAt.UTC().UnixMilli()
			if ms > sinceMs {
				docs = append(docs, d)
				if ms > maxMs {
					maxMs = ms
				}
			}
		}
		seq := st.seq
		s.wmMu.RUnlock()
		if seq == 0 {
			seq = 1
		}
		if len(docs) > 1 {
			sort.Slice(docs, func(i, j int) bool {
				ti := docs[i].UpdatedAt.UTC().UnixMilli()
				tj := docs[j].UpdatedAt.UTC().UnixMilli()
				if ti != tj {
					return ti < tj
				}
				return docs[i].ID < docs[j].ID
			})
		}
		var snapServerTime int64
		if len(docs) > 0 {
			snapServerTime = maxMs
		} else if sinceMs > 0 {
			snapServerTime = sinceMs
		} else {
			snapServerTime = max64(1, time.Now().UTC().UnixMilli()-1)
		}
		return docs, snapServerTime, seq, nil
	}
	var seqBefore uint64
	if st, ok := s.watermarks[userID]; ok {
		seqBefore = st.seq
	}
	s.wmMu.RUnlock()

	docs := make([]model.SyncDocument, 0)
	err := s.db.queryRows(
		`SELECT d.id, d.user_id, d.space_id, d.folder_id, d.title, d.is_locked,
		        CASE WHEN p.id IS NOT NULL THEN p.payload_json ELSE d.payload_json END,
		        CASE WHEN p.id IS NOT NULL THEN p.encrypted_payload ELSE d.encrypted_payload END,
		        d.is_starred, d.is_trashed,
		        d.version, d.updated_at, d.deleted_at, d.offline_purged
		 FROM documents d
		 LEFT JOIN document_payloads p ON p.user_id = d.user_id AND p.id = d.id
		 WHERE d.user_id = ? AND d.updated_at > ?
		 ORDER BY d.updated_at ASC`,
		[]any{userID, sinceMs},
		func(cols []any) error {
			docs = append(docs, scanDocument(cols))
			return nil
		},
	)
	if err != nil {
		return nil, 0, 0, err
	}

	var snapServerTime int64
	if len(docs) > 0 {
		snapServerTime = docs[len(docs)-1].UpdatedAt.UTC().UnixMilli()
	} else if sinceMs > 0 {
		snapServerTime = sinceMs
	} else {
		// Empty workspace full pull: return > 0 so client marks initial sync complete,
		// while staying strictly below any concurrent write starting at time.Now().
		snapServerTime = max64(1, time.Now().UTC().UnixMilli()-1)
	}

	// On cold full pull (sinceMs == 0), lazily warm the write-through cache if no concurrent write intervened
	// and total memory stays within maxGlobalDocCacheBytes.
	if sinceMs == 0 {
		var needed int64
		for i := range docs {
			needed += approxDocBytes(&docs[i])
		}
		if needed <= maxGlobalDocCacheBytes {
			s.wmMu.Lock()
			st, ok := s.watermarks[userID]
			if !ok {
				st = &userWatermarkState{}
				s.watermarks[userID] = st
			}
			// Only install if no concurrent commit mutated this user while our SQLite scan ran.
			if !st.fullDocsLoaded && st.seq == seqBefore && s.totalCacheBytes+needed <= maxGlobalDocCacheBytes {
				m := make(map[string]model.SyncDocument, len(docs))
				for i := range docs {
					m[docs[i].ID] = docs[i]
				}
				if st.seq == 0 {
					st.seq = 1
				}
				st.docs = m
				st.docsBytes = needed
				st.fullDocsLoaded = true
				st.loaded = true
				if len(docs) > 0 && snapServerTime > st.maxUpdatedAtMs {
					st.maxUpdatedAtMs = snapServerTime
				}
				s.totalCacheBytes += needed
			}
			seq := st.seq
			s.wmMu.Unlock()
			if seq == 0 {
				seq = 1
			}
			return docs, snapServerTime, seq, nil
		}
	}

	s.wmMu.RLock()
	var seq uint64
	if st, ok := s.watermarks[userID]; ok {
		seq = st.seq
	}
	s.wmMu.RUnlock()
	if seq == 0 {
		seq = 1
	}
	return docs, snapServerTime, seq, nil
}

func (s *SQLiteStore) DeleteDocument(_ context.Context, userID, docID string) error {
	var commitMs int64
	err := s.db.withTxAfterCommit(func() error {
		// A late ordinary delete must neither alter the permanent marker nor
		// publish a fictitious version/timestamp into the write-through cache.
		if err := s.db.queryRowsLocked(
			"SELECT 1 FROM documents WHERE user_id=? AND id=? AND offline_purged=1",
			[]any{userID, docID}, func([]any) error { return ErrNotFound },
		); err != nil {
			return err
		}
		_, nextMs, err := s.nextCommitTimestampLocked(userID)
		if err != nil {
			return err
		}
		commitMs = nextMs
		if err := s.db.execLocked(
			`UPDATE documents SET deleted_at = ?, updated_at = ?, payload_json = '', encrypted_payload = '', version = version + 1
			 WHERE user_id = ? AND id = ?`,
			commitMs, commitMs, userID, docID,
		); err != nil {
			return err
		}
		if err := s.db.execLocked(
			`DELETE FROM document_payloads WHERE user_id = ? AND id = ?`,
			userID, docID,
		); err != nil {
			return err
		}
		return nil
	}, func() {
		s.txLastMs[userID] = commitMs
		s.recordUserCommitWatermark(userID, commitMs, nil, docID, commitMs)
	})
	if err != nil {
		return err
	}
	// Throttle incremental_vacuum so burst deletes never stall the global write lock on every row.
	nowMs := time.Now().UTC().UnixMilli()
	prevVacuum := s.lastVacuumMs.Load()
	if nowMs-prevVacuum >= 60_000 && s.lastVacuumMs.CompareAndSwap(prevVacuum, nowMs) {
		_ = s.db.exec(`PRAGMA incremental_vacuum(200);`)
	}
	return nil
}

func scanDocument(cols []any) model.SyncDocument {
	doc := model.SyncDocument{
		ID:               asString(cols[0]),
		UserID:           asString(cols[1]),
		SpaceID:          asString(cols[2]),
		FolderID:         asString(cols[3]),
		Title:            asString(cols[4]),
		IsLocked:         asInt64(cols[5]) == 1,
		PayloadJSON:      asString(cols[6]),
		EncryptedPayload: asString(cols[7]),
		IsStarred:        asInt64(cols[8]) == 1,
		IsTrashed:        asInt64(cols[9]) == 1,
		Version:          asInt64(cols[10]),
		UpdatedAt:        time.UnixMilli(asInt64(cols[11])).UTC(),
	}
	doc.OfflinePurged = asInt64(cols[13]) != 0
	if cols[12] != nil {
		t := time.UnixMilli(asInt64(cols[12])).UTC()
		doc.DeletedAt = &t
	}
	return doc
}

// MARK: - Adaptive Focus Behavioral State

func (s *SQLiteStore) GetFocusState(_ context.Context, userID string) (string, int64, error) {
	var stateJSON string
	var updatedAt int64
	var found bool
	err := s.db.queryRows(
		`SELECT state_json, updated_at FROM focus_states WHERE user_id = ? LIMIT 1`,
		[]any{userID},
		func(cols []any) error {
			stateJSON = asString(cols[0])
			updatedAt = asInt64(cols[1])
			found = true
			return nil
		},
	)
	if err != nil {
		return "", 0, err
	}
	if !found {
		return "", 0, ErrNotFound
	}
	return stateJSON, updatedAt, nil
}

func (s *SQLiteStore) UpsertFocusState(_ context.Context, userID, stateJSON string, updatedAt int64) (int64, error) {
	now := time.Now().UTC().UnixMilli()
	if updatedAt > now {
		now = updatedAt
	}
	err := s.workspaceWrite(userID,
		`INSERT INTO focus_states (user_id, state_json, updated_at)
		 VALUES (?, ?, ?)
		 ON CONFLICT(user_id) DO UPDATE SET
		   state_json = excluded.state_json,
		   updated_at = excluded.updated_at`,
		userID, stateJSON, now,
	)
	if err != nil {
		return 0, err
	}
	return now, nil
}

// MARK: - Folders

func (s *SQLiteStore) ListFolders(_ context.Context, userID string) ([]model.SyncFolder, error) {
	folders := make([]model.SyncFolder, 0)
	err := s.db.queryRows(
		`SELECT id, user_id, name, icon_name, sort_order, updated_at, deleted_at
		 FROM folders WHERE user_id = ? AND deleted_at IS NULL
		 ORDER BY sort_order ASC, id ASC`,
		[]any{userID},
		func(cols []any) error {
			f := model.SyncFolder{
				ID:        asString(cols[0]),
				UserID:    asString(cols[1]),
				Name:      asString(cols[2]),
				IconName:  asString(cols[3]),
				SortOrder: asFloat64(cols[4]),
				UpdatedAt: time.UnixMilli(asInt64(cols[5])).UTC(),
			}
			if cols[6] != nil {
				t := time.UnixMilli(asInt64(cols[6])).UTC()
				f.DeletedAt = &t
			}
			folders = append(folders, f)
			return nil
		},
	)
	return folders, err
}

func (s *SQLiteStore) ReplaceFolders(ctx context.Context, userID string, incoming []model.SyncFolder) ([]model.SyncFolder, error) {
	now := time.Now().UTC().UnixMilli()
	keepIDs := make(map[string]struct{}, len(incoming))
	err := s.db.withTx(func() error {
		for _, f := range incoming {
			if f.ID == "" {
				continue
			}
			keepIDs[f.ID] = struct{}{}
			icon := f.IconName
			if icon == "" {
				icon = "folder"
			}
			upd := f.UpdatedAt.UTC().UnixMilli()
			if upd <= 0 {
				upd = now
			}
			if f.DeletedAt != nil {
				delMs := f.DeletedAt.UTC().UnixMilli()
				if err := s.db.execLocked(
					`INSERT INTO folders (id, user_id, name, icon_name, sort_order, updated_at, deleted_at)
					 VALUES (?, ?, ?, ?, ?, ?, ?)
					 ON CONFLICT(user_id, id) DO UPDATE SET
					   name = excluded.name,
					   icon_name = excluded.icon_name,
					   sort_order = excluded.sort_order,
					   updated_at = excluded.updated_at,
					   deleted_at = excluded.deleted_at`,
					f.ID, userID, f.Name, icon, f.SortOrder, upd, delMs,
				); err != nil {
					return err
				}
			} else {
				if err := s.db.execLocked(
					`INSERT INTO folders (id, user_id, name, icon_name, sort_order, updated_at, deleted_at)
					 VALUES (?, ?, ?, ?, ?, ?, NULL)
					 ON CONFLICT(user_id, id) DO UPDATE SET
					   name = excluded.name,
					   icon_name = excluded.icon_name,
					   sort_order = excluded.sort_order,
					   updated_at = excluded.updated_at,
					   deleted_at = NULL`,
					f.ID, userID, f.Name, icon, f.SortOrder, upd,
				); err != nil {
					return err
				}
			}
		}

		var existingIDs []string
		if err := s.db.queryRowsLocked(
			`SELECT id FROM folders WHERE user_id = ? AND deleted_at IS NULL`,
			[]any{userID},
			func(cols []any) error {
				existingIDs = append(existingIDs, asString(cols[0]))
				return nil
			},
		); err != nil {
			return err
		}
		for _, id := range existingIDs {
			if _, ok := keepIDs[id]; !ok {
				if err := s.db.execLocked(
					`UPDATE folders SET deleted_at = ?, updated_at = ? WHERE user_id = ? AND id = ?`,
					now, now, userID, id,
				); err != nil {
					return err
				}
			}
		}
		return s.checkStorageLocked(userID)
	})
	if err != nil {
		return nil, err
	}
	return s.ListFolders(ctx, userID)
}

// MARK: - Scoped MCP & REST API Connections

func (s *SQLiteStore) ListConnections(_ context.Context, userID string) ([]model.Connection, error) {
	items := make([]model.Connection, 0)
	err := s.db.queryRows(
		`SELECT id, user_id, kind, name, document_scope, selected_folder_ids_json,
		        permission, access_mode, endpoint_slug, token_prefix, secret_hash,
		        created_at, updated_at, revoked_at
		 FROM connections WHERE user_id = ? AND revoked_at IS NULL
		 ORDER BY created_at DESC`,
		[]any{userID},
		func(cols []any) error {
			items = append(items, scanConnection(cols))
			return nil
		},
	)
	return items, err
}

func (s *SQLiteStore) GetConnection(_ context.Context, userID, connID string) (*model.Connection, error) {
	var out *model.Connection
	err := s.db.queryRows(
		`SELECT id, user_id, kind, name, document_scope, selected_folder_ids_json,
		        permission, access_mode, endpoint_slug, token_prefix, secret_hash,
		        created_at, updated_at, revoked_at
		 FROM connections WHERE user_id = ? AND id = ? LIMIT 1`,
		[]any{userID, connID},
		func(cols []any) error {
			c := scanConnection(cols)
			out = &c
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

func (s *SQLiteStore) GetConnectionBySlug(_ context.Context, slug string) (*model.Connection, error) {
	var out *model.Connection
	err := s.db.queryRows(
		`SELECT id, user_id, kind, name, document_scope, selected_folder_ids_json,
		        permission, access_mode, endpoint_slug, token_prefix, secret_hash,
		        created_at, updated_at, revoked_at
		 FROM connections WHERE endpoint_slug = ? AND revoked_at IS NULL LIMIT 1`,
		[]any{slug},
		func(cols []any) error {
			c := scanConnection(cols)
			out = &c
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

func (s *SQLiteStore) GetConnectionByID(_ context.Context, connID string) (*model.Connection, error) {
	var out *model.Connection
	err := s.db.queryRows(
		`SELECT id, user_id, kind, name, document_scope, selected_folder_ids_json,
		        permission, access_mode, endpoint_slug, token_prefix, secret_hash,
		        created_at, updated_at, revoked_at
		 FROM connections WHERE id = ? AND revoked_at IS NULL LIMIT 1`,
		[]any{connID},
		func(cols []any) error {
			c := scanConnection(cols)
			out = &c
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	if out == nil {
		return nil, ErrNotFound
	}
	return out, nil
}

func (s *SQLiteStore) UpsertConnection(ctx context.Context, conn *model.Connection) (*model.Connection, error) {
	now := time.Now().UTC()
	if conn.CreatedAt.IsZero() {
		conn.CreatedAt = now
	}
	conn.UpdatedAt = now
	folderJSON, _ := json.Marshal(conn.SelectedFolderIDs)
	if len(folderJSON) == 0 {
		folderJSON = []byte("[]")
	}
	var revoked any = nil
	if conn.RevokedAt != nil {
		revoked = conn.RevokedAt.UTC().UnixMilli()
	}
	err := s.workspaceWrite(conn.UserID,
		`INSERT INTO connections (
		   id, user_id, kind, name, document_scope, selected_folder_ids_json,
		   permission, access_mode, endpoint_slug, token_prefix, secret_hash,
		   created_at, updated_at, revoked_at
		 ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(id) DO UPDATE SET
		   kind = excluded.kind,
		   name = excluded.name,
		   document_scope = excluded.document_scope,
		   selected_folder_ids_json = excluded.selected_folder_ids_json,
		   permission = excluded.permission,
		   access_mode = excluded.access_mode,
		   endpoint_slug = excluded.endpoint_slug,
		   token_prefix = excluded.token_prefix,
		   secret_hash = excluded.secret_hash,
		   updated_at = excluded.updated_at,
		   revoked_at = excluded.revoked_at`,
		conn.ID, conn.UserID, conn.Kind, conn.Name, conn.DocumentScope, string(folderJSON),
		conn.Permission, conn.AccessMode, conn.EndpointSlug, conn.TokenPrefix, conn.SecretHash,
		conn.CreatedAt.UTC().UnixMilli(), conn.UpdatedAt.UTC().UnixMilli(), revoked,
	)
	if err != nil {
		return nil, err
	}
	return s.GetConnection(ctx, conn.UserID, conn.ID)
}

func (s *SQLiteStore) DeleteConnection(_ context.Context, userID, connID string) error {
	now := time.Now().UTC().UnixMilli()
	return s.db.exec(
		`UPDATE connections SET revoked_at = ?, updated_at = ?, secret_hash = '' WHERE user_id = ? AND id = ?`,
		now, now, userID, connID,
	)
}

func scanConnection(cols []any) model.Connection {
	var folderIDs []string
	rawFolders := asString(cols[5])
	if rawFolders != "" {
		_ = json.Unmarshal([]byte(rawFolders), &folderIDs)
	}
	secretHash := asString(cols[10])
	c := model.Connection{
		ID:                asString(cols[0]),
		UserID:            asString(cols[1]),
		Kind:              asString(cols[2]),
		Name:              asString(cols[3]),
		DocumentScope:     asString(cols[4]),
		SelectedFolderIDs: folderIDs,
		Permission:        asString(cols[6]),
		AccessMode:        asString(cols[7]),
		EndpointSlug:      asString(cols[8]),
		TokenPrefix:       asString(cols[9]),
		SecretHash:        secretHash,
		HasSecret:         secretHash != "",
		CreatedAt:         time.UnixMilli(asInt64(cols[11])).UTC(),
		UpdatedAt:         time.UnixMilli(asInt64(cols[12])).UTC(),
	}
	if cols[13] != nil {
		t := time.UnixMilli(asInt64(cols[13])).UTC()
		c.RevokedAt = &t
	}
	return c
}

func asFloat64(v any) float64 {
	switch x := v.(type) {
	case float64:
		return x
	case int64:
		return float64(x)
	case int:
		return float64(x)
	default:
		return 0
	}
}

func max64(a, b int64) int64 {
	if a > b {
		return a
	}
	return b
}
