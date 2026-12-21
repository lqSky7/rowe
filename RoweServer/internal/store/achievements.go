package store

import (
	"context"
	"encoding/json"
	"reflect"

	"rowe-server/internal/model"
)

func (s *SQLiteStore) GetAchievements(_ context.Context, userID string) (model.AchievementLedger, error) {
	ledger := model.AchievementLedger{Evidence: map[string]map[string]int64{}}
	err := s.db.queryRows("SELECT ledger_json FROM achievement_ledgers WHERE user_id = ?", []any{userID}, func(row []any) error {
		return json.Unmarshal([]byte(asString(row[0])), &ledger)
	})
	return ledger, err
}

// Atomic read/union/write prevents two offline devices overwriting each other.
func (s *SQLiteStore) MergeAchievements(_ context.Context, userID string, incoming model.AchievementLedger) (result model.AchievementLedger, changed bool, err error) {
	err = s.db.withTx(func() error {
		existing := model.AchievementLedger{Evidence: map[string]map[string]int64{}}
		if e := s.db.queryRowsLocked("SELECT ledger_json FROM achievement_ledgers WHERE user_id = ?", []any{userID}, func(row []any) error {
			return json.Unmarshal([]byte(asString(row[0])), &existing)
		}); e != nil {
			return e
		}
		result = existing.Merge(incoming)
		changed = !reflect.DeepEqual(existing, result)
		if !changed {
			return nil
		}
		raw, e := json.Marshal(result)
		if e != nil {
			return e
		}
		if e := s.db.execLocked("INSERT INTO achievement_ledgers(user_id,ledger_json) VALUES (?,?) ON CONFLICT(user_id) DO UPDATE SET ledger_json=excluded.ledger_json", userID, string(raw)); e != nil {
			return e
		}
		// Update only an existing consented projection. Never creates membership or a share.
		return s.db.execLocked("UPDATE leaderboard_badge_shares SET badge_id=? WHERE user_id=?", publicWearID(result), userID)
	})
	return
}
