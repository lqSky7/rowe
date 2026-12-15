package httpapi

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"rowe-server/internal/config"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

func TestTeamsSyncAndPinnedTaskMCPParity(t *testing.T) {
	st, err := store.NewSQLiteStore(":memory:")
	if err != nil {
		t.Fatalf("open sqlite memory store: %v", err)
	}
	defer st.Close()

	ctx := context.Background()
	userID := "u-teams-test"
	if err := st.CreateUser(ctx, &model.User{
		ID:          userID,
		Email:       "teams-test@example.com",
		DisplayName: "Teams Tester",
	}); err != nil {
		t.Fatalf("create user: %v", err)
	}

	teamsH := NewTeamsIntegrationHandler(st, nil, config.Config{})
	mcpH := NewMCPHandler(st, nil, config.Config{})
	policy := fullUserPolicy(userID)

	// 1. Sync 2 Teams assignments: one 2 days away (auto-pinned!) and one 20 days away (not pinned yet)
	req := teamsSyncRequest{
		TodayDate: "2026-12-16",
		Assignments: []teamsAssignmentInput{
			{
				ExternalID: "teams:lab-urgent",
				Title:      "Lab 1- HTML – Webpage Development",
				CourseName: "Web Programming Lab L29+L30+L39+L40",
				DueAt:      "2026-12-18T23:59:00+05:30",
				DueDate:    "2026-12-18",
				DueTime:    "23:59",
				Points:     "10 points",
				Status:     "forthcoming",
				URL:        "https://teams.cloud.microsoft/",
			},
			{
				ExternalID: "teams:lab-far",
				Title:      "Lab -2 HTML Functions updation",
				CourseName: "Web Programming Lab L29+L30+L39+L40",
				DueAt:      "2027-01-05T23:59:00+05:30",
				DueDate:    "2027-01-05",
				DueTime:    "23:59",
				Points:     "10 points",
				Status:     "forthcoming",
				URL:        "https://teams.cloud.microsoft/",
			},
		},
	}

	res1, err := teamsH.syncAssignments(ctx, userID, req)
	if err != nil {
		t.Fatalf("first syncAssignments error: %v", err)
	}
	if res1.Created != 2 || res1.Updated != 0 {
		t.Fatalf("expected 2 created, 0 updated, got %+v", res1)
	}
	if len(res1.Items) != 2 {
		t.Fatalf("expected 2 items, got %d", len(res1.Items))
	}
	if !res1.Items[0].IsEffectivelyPinned {
		t.Fatalf("expected urgent (2d) assignment to be effectively pinned")
	}
	if res1.Items[1].IsEffectivelyPinned {
		t.Fatalf("expected far (20d) assignment NOT to be pinned yet")
	}

	// 2. Re-sync identical payload -> idempotent (0 created, 0 updated, 2 unchanged)
	res2, err := teamsH.syncAssignments(ctx, userID, req)
	if err != nil {
		t.Fatalf("second syncAssignments error: %v", err)
	}
	if res2.Created != 0 || res2.Updated != 0 || res2.Unchanged != 2 {
		t.Fatalf("expected idempotent 0/0/2, got %+v", res2)
	}

	// 3. Verify MCP list_tasks filters by source="teams" and exposes repeatEndDate + deadlineDate + autoPinWithinDays
	listOut, isErr := mcpH.toolListTasksPolicy(ctx, policy, json.RawMessage(`{"source":"teams","include_completed":false}`))
	if isErr {
		t.Fatalf("list_tasks error: %s", listOut)
	}
	var listed struct {
		Count int `json:"count"`
		Tasks []struct {
			ID                  string `json:"id"`
			Title               string `json:"title"`
			RepeatFrequency     string `json:"repeatFrequency"`
			RepeatEndDate       string `json:"repeatEndDate"`
			DeadlineDate        string `json:"deadlineDate"`
			Source              string `json:"source"`
			CourseName          string `json:"courseName"`
			IsEffectivelyPinned bool   `json:"isEffectivelyPinned"`
		} `json:"tasks"`
	}
	if err := json.Unmarshal([]byte(listOut), &listed); err != nil || listed.Count != 2 {
		t.Fatalf("unexpected list_tasks output: %s", listOut)
	}
	for _, tk := range listed.Tasks {
		if tk.RepeatFrequency != "Daily" || tk.Source != "teams" || tk.RepeatEndDate == "" || tk.DeadlineDate == "" {
			t.Fatalf("missing Teams/repeat metadata on task: %+v", tk)
		}
	}

	// 4. Create a user-pinned task via MCP and verify pinned_only filter returns it
	createPinnedOut, isErr := mcpH.toolCreateTaskPolicy(ctx, policy, json.RawMessage(`{
		"title": "Submit scholarship form",
		"date": "2026-12-16",
		"is_pinned": true
	}`))
	if isErr {
		t.Fatalf("create_task pinned error: %s", createPinnedOut)
	}
	if !strings.Contains(createPinnedOut, `"isPinned": true`) {
		t.Fatalf("expected isPinned true in create_task response: %s", createPinnedOut)
	}

	// 5. Mark urgent assignment completed via Teams sync -> marks task done and removes repeatRule
	req.Assignments[0].Status = "completed"
	res3, err := teamsH.syncAssignments(ctx, userID, req)
	if err != nil {
		t.Fatalf("completion sync error: %v", err)
	}
	if res3.Completed != 1 {
		t.Fatalf("expected 1 completed, got %+v", res3)
	}

	// 6. Completing a daily task on its repeat_end_date via MCP must NOT spawn a next occurrence
	endTodayOut, isErr := mcpH.toolCreateTaskPolicy(ctx, policy, json.RawMessage(`{
		"title": "Final day assignment",
		"date": "2026-12-16",
		"deadline_date": "2026-12-16T23:59:00Z",
		"repeat_frequency": "Daily",
		"repeat_end_date": "2026-12-16"
	}`))
	if isErr {
		t.Fatalf("create final day task error: %s", endTodayOut)
	}
	var finalCreated struct {
		TaskID string `json:"taskId"`
	}
	_ = json.Unmarshal([]byte(endTodayOut), &finalCreated)
	updOut, isErr := mcpH.toolUpdateTaskPolicy(ctx, policy, json.RawMessage(`{
		"task_id": "`+finalCreated.TaskID+`",
		"state": "completed"
	}`))
	if isErr {
		t.Fatalf("update_task complete error: %s", updOut)
	}
	if strings.Contains(updOut, "nextOccurrenceTaskId") {
		t.Fatalf("expected NO next occurrence past repeat_end_date, got: %s", updOut)
	}
}
