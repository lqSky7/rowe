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

func TestHabitCardMCPToolsAndCalendarRotation(t *testing.T) {
	st, err := store.NewSQLiteStore(":memory:")
	if err != nil {
		t.Fatalf("open sqlite memory store: %v", err)
	}
	defer st.Close()

	h := NewMCPHandler(st, nil, config.Config{})
	policy := accessPolicy{UserID: "u-habit-test", DocumentScope: scopeTasksOnly, ReadOnly: false}
	ctx := context.Background()

	if err := st.CreateUser(ctx, &model.User{
		ID:          policy.UserID,
		Email:       "habit-test@example.com",
		DisplayName: "Habit Tester",
	}); err != nil {
		t.Fatalf("create test user: %v", err)
	}

	// Verify Tasks Only scope exposes all habit MCP tools
	tools := mcpToolDefinitionsForPolicy(policy)
	var toolNames []string
	for _, spec := range tools {
		if n, ok := spec["name"].(string); ok {
			toolNames = append(toolNames, n)
		}
	}
	joined := strings.Join(toolNames, ",")
	for _, expected := range []string{"list_habits", "create_habit", "update_habit", "log_habit", "delete_habit"} {
		if !strings.Contains(joined, expected) {
			t.Fatalf("expected %s in Tasks Only tools, got %v", expected, toolNames)
		}
	}

	// 1. Create a calendar-anchored N-Day Cycle habit
	createOut, isErr := h.toolCreateHabitPolicy(ctx, policy, json.RawMessage(`{
		"title": "PM Skincare",
		"rotation_mode": "Cycle",
		"cycle_entries": ["Gentle Cleanser\nBHA 2%", "Oil Cleanser\nRetinol 0.5%", "Barrier Cream"],
		"cycle_anchor_date": "2026-12-12"
	}`))
	if isErr {
		t.Fatalf("create_habit error: %s", createOut)
	}
	var created struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(createOut), &created); err != nil || !strings.HasPrefix(created.ID, habitDocPrefix) {
		t.Fatalf("unexpected create_habit output: %s", createOut)
	}

	// 2. Log completion with quick note on 2026-12-13 (Day 2 = Retinol)
	logOut, isErr := h.toolLogHabitPolicy(ctx, policy, json.RawMessage(`{
		"id": "`+created.ID+`",
		"date": "2026-12-13",
		"completed": true,
		"note": "Buffered with ceramide"
	}`))
	if isErr {
		t.Fatalf("log_habit error: %s", logOut)
	}

	// 3. List habits for 2026-12-13 -> resolved Retinol + completed + note
	listDay2, isErr := h.toolListHabitsPolicy(ctx, policy, json.RawMessage(`{"date":"2026-12-13"}`))
	if isErr {
		t.Fatalf("list_habits day 2 error: %s", listDay2)
	}
	if !strings.Contains(listDay2, "Retinol 0.5%") || !strings.Contains(listDay2, "Buffered with ceramide") || !strings.Contains(listDay2, `"completed": true`) {
		t.Fatalf("unexpected day 2 list_habits output: %s", listDay2)
	}

	// 4. List habits for 2026-12-14 -> resolved Barrier Cream + NOT completed (no carry-over)
	listDay3, isErr := h.toolListHabitsPolicy(ctx, policy, json.RawMessage(`{"date":"2026-12-14"}`))
	if isErr {
		t.Fatalf("list_habits day 3 error: %s", listDay3)
	}
	if !strings.Contains(listDay3, "Barrier Cream") || !strings.Contains(listDay3, `"completed": false`) {
		t.Fatalf("unexpected day 3 list_habits output: %s", listDay3)
	}

	// 5. Verify habits are searchable via search_documents and excluded from list_documents
	allPolicy := accessPolicy{UserID: policy.UserID, DocumentScope: scopeAllDocuments, ReadOnly: false}
	docsOut, isErr := h.toolListDocumentsPolicy(ctx, allPolicy, json.RawMessage(`{}`))
	if isErr {
		t.Fatalf("list_documents error: %s", docsOut)
	}
	if strings.Contains(docsOut, created.ID) {
		t.Fatalf("habit card leaked into list_documents: %s", docsOut)
	}

	searchOut, isErr := h.toolSearchDocumentsPolicy(ctx, allPolicy, json.RawMessage(`{"query":"ceramide"}`))
	if isErr {
		t.Fatalf("search_documents error: %s", searchOut)
	}
	if !strings.Contains(searchOut, `"type": "habit"`) || !strings.Contains(searchOut, created.ID) {
		t.Fatalf("expected habit hit in search_documents, got: %s", searchOut)
	}

	// 6. Delete habit
	delOut, isErr := h.toolDeleteHabitPolicy(ctx, policy, json.RawMessage(`{"id":"`+created.ID+`"}`))
	if isErr || !strings.Contains(delOut, `"trashed":true`) {
		t.Fatalf("delete_habit failed: %s", delOut)
	}
}
