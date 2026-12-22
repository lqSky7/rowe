package model

import (
	"errors"
	"sort"
	"strconv"
	"strings"
	"time"
)

// AchievementLedger is private, offline-first evidence, not a public score. Do
// not use a client-synced ledger for public leaderboards or authorization.
// Only a one-way identifier and the time of each milestone count are stored.
type AchievementWear struct {
	BadgeID   *string `json:"badgeId"`
	ChangedAt int64   `json:"changedAt"`
}
type AchievementLedger struct {
	Wear     *AchievementWear            `json:"wear,omitempty"`
	Evidence map[string]map[string]int64 `json:"evidence"`
}

// Enough independent events to award every tier. Keep in sync with RoweCore.
// First-K by (time,key) makes bounded union associative, commutative, idempotent.
const AchievementEvidenceLimit = 50

func ValidAchievementMetric(metric string) bool {
	switch metric {
	case "notes", "tasks", "pins", "habits", "classes":
		return true
	}
	return false
}

func (l AchievementLedger) Validate(now time.Time) error {
	if l.Evidence == nil || len(l.Evidence) > 5 {
		return errors.New("invalid achievement evidence")
	}
	if w := l.Wear; w != nil {
		if w.ChangedAt <= 0 || w.ChangedAt > now.Add(24*time.Hour).UnixMilli() {
			return errors.New("invalid wear timestamp")
		}
		if w.BadgeID != nil && !l.Earned(*w.BadgeID) {
			return errors.New("only earned badges can be worn")
		}
	}
	for metric, events := range l.Evidence {
		if !ValidAchievementMetric(metric) || len(events) > AchievementEvidenceLimit {
			return errors.New("unknown achievement metric or too many samples")
		}
		for key, ms := range events {
			if len(key) != 64 || ms <= 0 || ms > now.Add(24*time.Hour).UnixMilli() {
				return errors.New("invalid achievement sample")
			}
			for _, c := range key {
				if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
					return errors.New("invalid achievement identifier")
				}
			}
		}
	}
	return nil
}

func (l AchievementLedger) Earned(id string) bool {
	metric, raw, ok := strings.Cut(id, ".")
	if !ok || !ValidAchievementMetric(metric) {
		return false
	}
	switch raw {
	case "1", "5", "15", "30":
	default:
		return false
	}
	n, _ := strconv.Atoi(raw)
	return len(l.Evidence[metric]) >= n
}
func wearKey(w *AchievementWear) string {
	if w.BadgeID == nil {
		return "~"
	}
	return *w.BadgeID
}

func (l AchievementLedger) Merge(other AchievementLedger) AchievementLedger {
	result := AchievementLedger{Evidence: map[string]map[string]int64{}}
	for _, source := range []AchievementLedger{l, other} {
		if w := source.Wear; w != nil && (result.Wear == nil || w.ChangedAt > result.Wear.ChangedAt || w.ChangedAt == result.Wear.ChangedAt && wearKey(w) > wearKey(result.Wear)) {
			result.Wear = w
		}
		for metric, samples := range source.Evidence {
			if len(samples) == 0 {
				continue
			}
			bucket := result.Evidence[metric]
			if bucket == nil {
				bucket = map[string]int64{}
				result.Evidence[metric] = bucket
			}
			for key, ms := range samples {
				if old, ok := bucket[key]; !ok || ms < old {
					bucket[key] = ms
				}
			}
		}
	}
	for _, bucket := range result.Evidence {
		if len(bucket) <= AchievementEvidenceLimit {
			continue
		}
		keys := make([]string, 0, len(bucket))
		for key := range bucket {
			keys = append(keys, key)
		}
		sort.Slice(keys, func(i, j int) bool {
			if bucket[keys[i]] == bucket[keys[j]] {
				return keys[i] < keys[j]
			}
			return bucket[keys[i]] < bucket[keys[j]]
		})
		for _, key := range keys[AchievementEvidenceLimit:] {
			delete(bucket, key)
		}
	}
	return result
}
