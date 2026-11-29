package httpapi

import (
	"sync"
)

// SyncEvent is pushed over Server-Sent Events (SSE) to all connected devices of a user
// whenever any mutation occurs (task check, document edit, delete, vault/profile update).
type SyncEvent struct {
	Type           string `json:"type"`
	DocID          string `json:"docId,omitempty"`
	OriginDeviceID string `json:"originDeviceId,omitempty"`
	ServerTime     int64  `json:"serverTime"`
}

type subscriber struct {
	ch       chan SyncEvent
	deviceID string
}

// EventHub is a lightweight, zero-dependency in-memory pub/sub broker keyed by userID.
type EventHub struct {
	mu          sync.RWMutex
	subscribers map[string]map[*subscriber]struct{}
}

func NewEventHub() *EventHub {
	return &EventHub{
		subscribers: make(map[string]map[*subscriber]struct{}),
	}
}

func (h *EventHub) Subscribe(userID, deviceID string) (chan SyncEvent, func()) {
	sub := &subscriber{
		ch:       make(chan SyncEvent, 64),
		deviceID: deviceID,
	}
	h.mu.Lock()
	if h.subscribers[userID] == nil {
		h.subscribers[userID] = make(map[*subscriber]struct{})
	}
	h.subscribers[userID][sub] = struct{}{}
	h.mu.Unlock()

	unsub := func() {
		h.mu.Lock()
		if set, ok := h.subscribers[userID]; ok {
			delete(set, sub)
			if len(set) == 0 {
				delete(h.subscribers, userID)
			}
		}
		h.mu.Unlock()
	}
	return sub.ch, unsub
}

// Publish fans out an event to every OTHER active SSE stream for userID without echoing back to the originating device.
func (h *EventHub) Publish(userID string, evt SyncEvent) {
	if h == nil || userID == "" {
		return
	}
	h.mu.RLock()
	set := h.subscribers[userID]
	for sub := range set {
		if evt.OriginDeviceID != "" && sub.deviceID != "" && sub.deviceID == evt.OriginDeviceID {
			continue
		}
		select {
		case sub.ch <- evt:
		default:
			// Slow consumer already has pending sync events; drop duplicate wakeup safely.
		}
	}
	h.mu.RUnlock()
}
