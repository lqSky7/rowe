package model

import "time"

// Public rows have no account identifier, document identifiers or activity timestamps.
type BoardRow struct {
	WornBadgeID string `json:"wornBadgeId,omitempty"`
	Alias       string `json:"alias"`
	Rank        int    `json:"rank"`
	ActiveDays  int    `json:"activeDays"`
	IsMe        bool   `json:"isMe"`
}
type BoardPage struct {
	SharesWornBadge bool       `json:"sharesWornBadge"`
	MeOffset        int        `json:"meOffset"`
	Joined          bool       `json:"joined"`
	Period          string     `json:"period"`
	StartUTC        string     `json:"startUTC"`
	EndUTC          string     `json:"endUTC"` // exclusive
	Rows            []BoardRow `json:"rows"`
	Me              *BoardRow  `json:"me,omitempty"`
	HasMore         bool       `json:"hasMore"`
	Offset          int        `json:"offset"`
}

const BoardPageSize = 25
const BoardMaxOffset = 100000

func BoardPeriod(now time.Time, period string) (time.Time, time.Time, bool) {
	u := now.UTC()
	d := time.Date(u.Year(), u.Month(), u.Day(), 0, 0, 0, 0, time.UTC)
	switch period {
	case "week":
		start := d.AddDate(0, 0, -(int(d.Weekday())+6)%7)
		return start, start.AddDate(0, 0, 7), true
	case "month":
		start := time.Date(u.Year(), u.Month(), 1, 0, 0, 0, 0, time.UTC)
		return start, start.AddDate(0, 1, 0), true
	case "year":
		start := time.Date(u.Year(), 1, 1, 0, 0, 0, 0, time.UTC)
		return start, start.AddDate(1, 0, 0), true
	}
	return time.Time{}, time.Time{}, false
}

// Restrict public aliases to an easy-to-review alphabet. Never infer an alias from an email or profile.
func ValidBoardAlias(s string) bool {
	if len(s) < 3 || len(s) > 24 {
		return false
	}
	for i, c := range []byte(s) {
		if c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' {
			continue
		}
		if i > 0 && i < len(s)-1 && (c == '_' || c == '-') {
			continue
		}
		return false
	}
	return true
}
