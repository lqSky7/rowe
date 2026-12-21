package store

import (
	"context"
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

func (s *SQLiteStore) LeaveBoard(_ context.Context, user string) error {
	// Explicit deletion in the same transaction also protects databases opened with FK checks disabled.
	return s.db.withTx(func() error {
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
         ) SELECT r.alias,r.n,r.place,r.pos,r.user_id=viewer.user_id
           FROM leaderboard_members viewer CROSS JOIN ranked r
           WHERE viewer.user_id=? AND ((r.pos>? AND r.pos<=?) OR r.user_id=viewer.user_id)
           ORDER BY r.pos`,
		[]any{out.StartUTC, out.EndUTC, user, offset, offset + model.BoardPageSize + 1}, func(c []any) error {
			out.Joined = true
			pos := int(asInt64(c[3]))
			row := model.BoardRow{Alias: asString(c[0]), ActiveDays: int(asInt64(c[1])), Rank: int(asInt64(c[2])), IsMe: asInt64(c[4]) != 0}
			if row.IsMe {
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
