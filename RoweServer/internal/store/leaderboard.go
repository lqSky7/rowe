package store

import (
	"context"
	"encoding/json"
	"fmt"
	"time"

	"rowe-server/internal/model"
)

// The transaction accepting a non-identical document push is the only score writer.
// INSERT ... SELECT cannot enroll someone, and ignores writes before joining or after leaving.
func (s *SQLiteStore) recordBoardDayLocked(user string, now time.Time) error {
	return s.db.execLocked(`INSERT OR IGNORE INTO leaderboard_days(user_id, day)
       SELECT user_id, ? FROM leaderboard_members WHERE user_id = ?`, now.UTC().Format("2006-01-02"), user)
}

func (s *SQLiteStore) JoinBoard(_ context.Context, user, alias string) error {
	if !model.ValidBoardAlias(alias) {
		return fmt.Errorf("invalid alias")
	}
	return s.db.withTx(func() error {
		used := false
		if err := s.db.queryRowsLocked("SELECT 1 FROM leaderboard_members WHERE alias=? COLLATE NOCASE AND user_id<>?", []any{alias, user}, func(_ []any) error { used = true; return nil }); err != nil {
			return err
		}
		if used {
			return ErrAlreadyExists
		}
		return s.db.execLocked(`INSERT INTO leaderboard_members(user_id,alias) VALUES(?,?)
          ON CONFLICT(user_id) DO UPDATE SET alias=excluded.alias`, user, alias)
	})
}

// A share row is separate opt-in consent, not a second copy of someone's badge ledger.
func publicWearID(l model.AchievementLedger) any {
	if l.Wear != nil && l.Wear.BadgeID != nil && l.Earned(*l.Wear.BadgeID) {
		return *l.Wear.BadgeID
	}
	return nil
}

func (s *SQLiteStore) SetBoardBadgeSharing(_ context.Context, user string, share bool) error {
	return s.db.withTx(func() error {
		if !share {
			return s.db.execLocked("DELETE FROM leaderboard_badge_shares WHERE user_id=?", user)
		}
		member := false
		if err := s.db.queryRowsLocked("SELECT 1 FROM leaderboard_members WHERE user_id=?", []any{user}, func(_ []any) error { member = true; return nil }); err != nil {
			return err
		}
		if !member {
			return ErrNotFound
		}
		// Read only the requesting member's already-persisted private selection when enabling.
		var ledger model.AchievementLedger
		if err := s.db.queryRowsLocked("SELECT ledger_json FROM achievement_ledgers WHERE user_id=?", []any{user}, func(c []any) error { return json.Unmarshal([]byte(asString(c[0])), &ledger) }); err != nil {
			return err
		}
		return s.db.execLocked("INSERT INTO leaderboard_badge_shares(user_id,badge_id) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET badge_id=excluded.badge_id", user, publicWearID(ledger))
	})
}

func (s *SQLiteStore) LeaveBoard(_ context.Context, user string) error {
	// Explicit deletion in the same transaction also protects databases opened with FK checks disabled.
	return s.db.withTx(func() error {
		if err := s.db.execLocked("DELETE FROM leaderboard_badge_shares WHERE user_id=?", user); err != nil {
			return err
		}
		if err := s.db.execLocked("DELETE FROM leaderboard_days WHERE user_id=?", user); err != nil {
			return err
		}
		return s.db.execLocked("DELETE FROM leaderboard_members WHERE user_id=?", user)
	})
}

func (s *SQLiteStore) Board(_ context.Context, user, period string, offset int, now time.Time) (model.BoardPage, error) {
	start, end, ok := model.BoardPeriod(now, period)
	if !ok || offset < 0 || offset > model.BoardMaxOffset {
		return model.BoardPage{}, fmt.Errorf("invalid page")
	}
	out := model.BoardPage{Period: period, StartUTC: start.Format("2006-01-02"), EndUTC: end.Format("2006-01-02"), Offset: offset, Rows: []model.BoardRow{}}
	// Membership, ranks, user position outside the requested page, and hasMore all use one snapshot.
	// The outer indexed membership lookup gates the ranking subquery: a nonmember
	// never computes a score. One reader snapshot (not the document writer lock).
	err := s.db.queryRows(`WITH scores AS (
           SELECT m.user_id,m.alias,COUNT(d.day) AS n FROM leaderboard_members m
           LEFT JOIN leaderboard_days d ON d.user_id=m.user_id AND d.day>=? AND d.day<?
           GROUP BY m.user_id,m.alias
         ), ranked AS (
           SELECT *, RANK() OVER(ORDER BY n DESC) AS place,
           ROW_NUMBER() OVER(ORDER BY n DESC,alias COLLATE NOCASE ASC) AS pos FROM scores
         ) SELECT r.alias,r.n,r.place,r.pos,r.user_id=viewer.user_id,
           (SELECT badge_id FROM leaderboard_badge_shares WHERE user_id=r.user_id),
           CASE WHEN r.user_id=viewer.user_id THEN EXISTS(SELECT 1 FROM leaderboard_badge_shares WHERE user_id=viewer.user_id) ELSE 0 END
           FROM leaderboard_members viewer CROSS JOIN ranked r
           WHERE viewer.user_id=? AND ((r.pos>? AND r.pos<=?) OR r.user_id=viewer.user_id)
           ORDER BY r.pos`,
		[]any{out.StartUTC, out.EndUTC, user, offset, offset + model.BoardPageSize + 1}, func(c []any) error {
			out.Joined = true
			pos := int(asInt64(c[3]))
			row := model.BoardRow{WornBadgeID: asString(c[5]), Alias: asString(c[0]), ActiveDays: int(asInt64(c[1])), Rank: int(asInt64(c[2])), IsMe: asInt64(c[4]) != 0}
			if row.IsMe {
				out.SharesWornBadge = asInt64(c[6]) != 0
				cp := row
				out.Me = &cp
				out.MeOffset = ((pos - 1) / model.BoardPageSize) * model.BoardPageSize
			}
			if pos > offset && pos <= offset+model.BoardPageSize {
				out.Rows = append(out.Rows, row)
			}
			if pos > offset+model.BoardPageSize && offset+model.BoardPageSize <= model.BoardMaxOffset {
				out.HasMore = true
			}
			return nil
		})
	return out, err
}
