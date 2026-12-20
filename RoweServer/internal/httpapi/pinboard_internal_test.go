package httpapi

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"rowe-server/internal/config"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

func TestPinboardScopeAndToolVisibility(t *testing.T) {
	allPolicy := accessPolicy{UserID: "u1", DocumentScope: scopeAllDocuments, ReadOnly: false}
	if !allPolicy.canReadPins() {
		t.Fatalf("expected All Documents scope to allow reading pins")
	}

	pinOnlyPolicy := accessPolicy{UserID: "u1", DocumentScope: scopePinboardOnly, ReadOnly: false}
	if !pinOnlyPolicy.canReadPins() {
		t.Fatalf("expected Pinboard Only scope to allow reading pins")
	}
	if pinOnlyPolicy.canReadTasks() {
		t.Fatalf("expected Pinboard Only scope to restrict tasks")
	}
	if pinOnlyPolicy.canReadDocuments() {
		t.Fatalf("expected Pinboard Only scope to restrict regular documents")
	}

	tasksOnlyPolicy := accessPolicy{UserID: "u1", DocumentScope: scopeTasksOnly, ReadOnly: false}
	if tasksOnlyPolicy.canReadPins() {
		t.Fatalf("expected Tasks Only scope to exclude pins")
	}

	pinOnlyTools := mcpToolDefinitionsForPolicy(pinOnlyPolicy)
	var names []string
	for _, spec := range pinOnlyTools {
		if name, ok := spec["name"].(string); ok {
			names = append(names, name)
		}
	}
	joined := strings.Join(names, ",")
	for _, expected := range []string{"list_pins", "read_pin", "create_pin", "update_pin", "delete_pin"} {
		if !strings.Contains(joined, expected) {
			t.Fatalf("expected tool %s in Pinboard Only scope, got %v", expected, names)
		}
	}
}

func TestPinboardMCPHandlersAndZeroBase64Leakage(t *testing.T) {
	st, err := store.NewSQLiteStore(":memory:")
	if err != nil {
		t.Fatalf("open sqlite memory store: %v", err)
	}
	defer st.Close()

	h := NewMCPHandler(st, nil, config.Config{})
	policy := accessPolicy{UserID: "u-pin-test", DocumentScope: scopePinboardOnly, ReadOnly: false}
	ctx := context.Background()

	if err := st.CreateUser(ctx, &model.User{
		ID:          policy.UserID,
		Email:       "pin-test@example.com",
		DisplayName: "Pin Tester",
	}); err != nil {
		t.Fatalf("create test user: %v", err)
	}

	// Seed a media pin with a large raw base64 image payload and OCR text
	rawImagePayload := "SUPER_LARGE_RAW_BASE64_IMAGE_BYTES_MUST_NEVER_LEAK"
	now := time.Now().UTC()
	meta := rowePinMetadata{
		Kind: "media",
		Text: "Architecture elevation sketch",
		Attachments: []rowePinAttachment{
			{
				ID:          "att-1",
				ImageBase64: rawImagePayload,
				Width:       1280,
				Height:      960,
				DominantHex: "#1A2B3C",
			},
		},
		AutoTags:         []string{"architecture", "sketch"},
		ManualTags:       []string{"studio"},
		DismissedAutoTags: []string{},
		ExtractedOCRText: "Section A-A Elevation 2026",
		SortOrder:        float64(now.Unix()),
		CreatedAt:        now,
	}
	_, err = st.UpsertDocument(ctx, &model.SyncDocument{
		ID:          "pin-media-001",
		UserID:      policy.UserID,
		SpaceID:     "default-space",
		Title:       "Architecture elevation sketch",
		PayloadJSON: encodePinPayload(meta),
		UpdatedAt:   now,
	})
	if err != nil {
		t.Fatalf("seed pin: %v", err)
	}

	// Verify list_pins returns dimensions + OCR preview and ZERO raw base64
	listOut, isErr := h.toolListPinsPolicy(ctx, policy, json.RawMessage(`{"tag":"studio"}`))
	if isErr {
		t.Fatalf("toolListPinsPolicy error: %s", listOut)
	}
	if strings.Contains(listOut, rawImagePayload) {
		t.Fatalf("list_pins leaked raw imageBase64 payload")
	}
	if !strings.Contains(listOut, "Section A-A Elevation 2026") {
		t.Fatalf("list_pins missing OCR preview: %s", listOut)
	}

	// Verify read_pin returns dimensions + OCR text and ZERO raw base64
	readOut, isErr := h.toolReadPinPolicy(ctx, policy, json.RawMessage(`{"id":"pin-media-001"}`))
	if isErr {
		t.Fatalf("toolReadPinPolicy error: %s", readOut)
	}
	if strings.Contains(readOut, rawImagePayload) {
		t.Fatalf("read_pin leaked raw imageBase64 payload")
	}
	if !strings.Contains(readOut, "1280×960") {
		t.Fatalf("read_pin missing attachment dimensions: %s", readOut)
	}

	// Verify create_pin + update_pin + delete_pin lifecycle
	createOut, isErr := h.toolCreatePinPolicy(ctx, policy, json.RawMessage(`{"text":"Swift 6 concurrency notes","url":"https://swift.org","tags":["swift"]}`))
	if isErr {
		t.Fatalf("toolCreatePinPolicy error: %s", createOut)
	}
	var created struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(createOut), &created); err != nil || !strings.HasPrefix(created.ID, pinDocPrefix) {
		t.Fatalf("unexpected create_pin output: %s", createOut)
	}

	updateArgs, _ := json.Marshal(map[string]any{
		"id":       created.ID,
		"add_tags": []string{"concurrency"},
	})
	updateOut, isErr := h.toolUpdatePinPolicy(ctx, policy, updateArgs)
	if isErr || !strings.Contains(updateOut, "concurrency") {
		t.Fatalf("toolUpdatePinPolicy failed: %s", updateOut)
	}

	delArgs, _ := json.Marshal(map[string]any{"id": created.ID})
	if delOut, isErr := h.toolDeletePinPolicy(ctx, policy, delArgs); isErr {
		t.Fatalf("toolDeletePinPolicy failed: %s", delOut)
	}

	// Verify rich link metadata (X/Twitter) round-trips losslessly and never leaks avatar/preview/favicon base64
	isVid := true
	verified := true
	ver := 2
	dur := 42
	richMeta := rowePinMetadata{
		Kind: "link",
		Text: "https://x.com/roweapp/status/123",
		Link: &rowePinLinkMetadata{
			URLString:            "https://x.com/roweapp/status/123",
			Domain:               "x.com",
			CardType:             "post",
			SiteName:             "X",
			Summary:              "Shipping rich previews",
			AuthorName:           "Rowe",
			AuthorHandle:         "roweapp",
			AuthorVerified:       &verified,
			AuthorAvatarBase64:   "AVATAR_BASE64_SECRET_BLOB",
			FaviconBase64:        "FAVICON_BASE64_SECRET_BLOB",
			PreviewImageBase64:   "PREVIEW_BASE64_SECRET_BLOB",
			IsVideo:              &isVid,
			VideoDurationSeconds: &dur,
			QuotedAuthor:         "Jack (@jack)",
			QuotedText:           "just setting up my twttr",
			MetricsLabel:         "12K likes · 1.5K reposts",
			PreviewVersion:       &ver,
		},
		AutoTags:          []string{},
		ManualTags:        []string{"launch"},
		DismissedAutoTags: []string{},
		SortOrder:         float64(now.Unix()),
		CreatedAt:         now,
	}
	_, err = st.UpsertDocument(ctx, &model.SyncDocument{
		ID:          "pin-rich-x-001",
		UserID:      policy.UserID,
		SpaceID:     "default-space",
		Title:       "Rowe (@roweapp): Shipping rich previews",
		PayloadJSON: encodePinPayload(richMeta),
		UpdatedAt:   now,
	})
	if err != nil {
		t.Fatalf("seed rich link pin: %v", err)
	}

	richList, isErr := h.toolListPinsPolicy(ctx, policy, json.RawMessage(`{"query":"roweapp"}`))
	if isErr {
		t.Fatalf("toolListPinsPolicy rich error: %s", richList)
	}
	for _, secret := range []string{"AVATAR_BASE64_SECRET_BLOB", "FAVICON_BASE64_SECRET_BLOB", "PREVIEW_BASE64_SECRET_BLOB"} {
		if strings.Contains(richList, secret) {
			t.Fatalf("list_pins leaked base64 secret %s", secret)
		}
	}
	if !strings.Contains(richList, "just setting up my twttr") || !strings.Contains(richList, "12K likes") {
		t.Fatalf("list_pins missing rich link fields: %s", richList)
	}

	richRead, isErr := h.toolReadPinPolicy(ctx, policy, json.RawMessage(`{"id":"pin-rich-x-001"}`))
	if isErr {
		t.Fatalf("toolReadPinPolicy rich error: %s", richRead)
	}
	if strings.Contains(richRead, "PREVIEW_BASE64_SECRET_BLOB") {
		t.Fatalf("read_pin leaked previewImageBase64")
	}
	if !strings.Contains(richRead, "Shipping rich previews") || !strings.Contains(richRead, "Jack (@jack)") {
		t.Fatalf("read_pin missing rich tweet fields: %s", richRead)
	}

	// Ensure MCP tag update preserves client-only rich link fields losslessly
	if _, isErr := h.toolUpdatePinPolicy(ctx, policy, json.RawMessage(`{"id":"pin-rich-x-001","add_tags":["social"]}`)); isErr {
		t.Fatalf("update rich pin failed")
	}
	updatedDoc, err := st.GetDocument(ctx, policy.UserID, "pin-rich-x-001")
	if err != nil || updatedDoc == nil {
		t.Fatalf("get updated rich pin failed: %v", err)
	}
	decoded := decodePinMetadata(updatedDoc.PayloadJSON)
	if decoded.PinMetadata == nil || decoded.PinMetadata.Link == nil || decoded.PinMetadata.Link.AuthorAvatarBase64 != "AVATAR_BASE64_SECRET_BLOB" || decoded.PinMetadata.Link.PreviewImageBase64 != "PREVIEW_BASE64_SECRET_BLOB" {
		t.Fatalf("update_pin stripped rich preview base64 metadata!")
	}
}
