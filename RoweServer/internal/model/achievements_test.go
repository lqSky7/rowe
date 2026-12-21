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
