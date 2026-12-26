package store

import "errors"

const TrialBytes = 10_000_000

var ErrStorageFull = errors.New("10 MB cloud trial full. Free cloud space or connect your own Rowe server in Settings.")

// Called on the writer after all changes, before commit. Checking the final
// state allows replacements and mixed shrink/grow batches at the limit.
// Unlimited accounts do one indexed lookup and never scan their documents.
func (s *SQLiteStore) checkStorageLocked(userID string) error {
	var limit int64
	if err := s.db.queryRowsLocked("SELECT bytes FROM storage_limits WHERE user_id=?", []any{userID}, func(row []any) error {
		limit = asInt64(row[0])
		return nil
	}); err != nil || limit == 0 {
		return err
	}
	// Match GetDocument's legacy inline fallback. BLOB length counts bytes,
	// including UTF-8, embedded media and ciphertext, rather than characters.
	return s.db.queryRowsLocked(`SELECT
  length(CAST(avatar_base64 AS BLOB))
  + COALESCE((SELECT SUM(length(CAST(d.title AS BLOB)) +
    length(CAST(COALESCE(p.payload_json,d.payload_json) AS BLOB)) +
    length(CAST(COALESCE(p.encrypted_payload,d.encrypted_payload) AS BLOB)) +
    length(CAST(d.id AS BLOB)) + length(CAST(d.space_id AS BLOB)) + length(CAST(d.folder_id AS BLOB)))
    FROM documents d LEFT JOIN document_payloads p ON p.user_id=d.user_id AND p.id=d.id
    WHERE d.user_id=?1 AND d.deleted_at IS NULL),0)
  + COALESCE((SELECT SUM(length(CAST(name AS BLOB))+length(CAST(icon_name AS BLOB))+length(CAST(id AS BLOB)))
    FROM folders WHERE user_id=?1 AND deleted_at IS NULL),0)
  + COALESCE((SELECT length(CAST(state_json AS BLOB)) FROM focus_states WHERE user_id=?1),0)
  + COALESCE((SELECT SUM(length(CAST(name AS BLOB))+length(CAST(selected_folder_ids_json AS BLOB)))
    FROM connections WHERE user_id=?1 AND revoked_at IS NULL),0)
  FROM users WHERE id=?1`, []any{userID}, func(row []any) error {
		if asInt64(row[0]) > limit {
			return ErrStorageFull
		}
		return nil
	})
}

func (s *SQLiteStore) workspaceWrite(userID, query string, args ...any) error {
	return s.db.withTx(func() error {
		if err := s.db.execLocked(query, args...); err != nil {
			return err
		}
		return s.checkStorageLocked(userID)
	})
}
