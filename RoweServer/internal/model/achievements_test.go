package model

import (
	"fmt"
	"reflect"
	"testing"
	"time"
)

func TestAchievementBoundedUnion(t *testing.T) {
	makeLedger := func(start int) AchievementLedger {
		bucket := map[string]int64{}
		for i := start; i < start+AchievementEvidenceLimit; i++ {
			bucket[fmt.Sprintf("%064x", i)] = int64(i + 1)
		}
		return AchievementLedger{Evidence: map[string]map[string]int64{"notes": bucket}}
	}
	a, b, c := makeLedger(0), makeLedger(35), makeLedger(70)
	x := a.Merge(b).Merge(c)
	if !reflect.DeepEqual(x, c.Merge(b.Merge(a))) || !reflect.DeepEqual(x, x.Merge(x)) || !reflect.DeepEqual(x, a) {
		t.Fatal("bounded journal must converge and retain the earliest evidence")
	}
	if err := x.Validate(time.Now()); err != nil {
		t.Fatal(err)
	}
}

func TestFourthTierWear(t *testing.T) {
	for _, metric := range []string{"notes", "tasks", "pins", "habits", "classes"} {
		id := metric + ".30"
		bucket := map[string]int64{}
		l := AchievementLedger{Wear: &AchievementWear{BadgeID: &id, ChangedAt: 31}, Evidence: map[string]map[string]int64{metric: bucket}}
		for i := 1; i < 30; i++ {
			bucket[fmt.Sprintf("%064x", i)] = int64(i)
		}
		if l.Validate(time.Now()) == nil {
			t.Fatalf("accepted premature %s", id)
		}
		bucket[fmt.Sprintf("%064x", 30)] = 30
		if err := l.Validate(time.Now()); err != nil || l.Earned(metric+".29") {
			t.Fatalf("invalid tier validation for %s: %v", id, err)
		}
	}
}
