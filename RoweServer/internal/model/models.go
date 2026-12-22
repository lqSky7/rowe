package model

import "time"

// User represents an authenticated Rowe account.
type User struct {
	ID           string    `json:"id"`
	Email        string    `json:"email"`
	DisplayName  string    `json:"displayName"`
	AvatarBase64 string    `json:"avatarBase64,omitempty"`
	AvatarMime   string    `json:"avatarMime,omitempty"`
	PasswordHash string    `json:"-"`
	CreatedAt    time.Time `json:"createdAt"`
	UpdatedAt    time.Time `json:"updatedAt"`
}

// RefreshSession tracks a revocable refresh token (stored as SHA-256 hash).
type RefreshSession struct {
	ID        string
	UserID    string
	TokenHash string
	Device    string
	ExpiresAt time.Time
	CreatedAt time.Time
}

// VaultKeyEnvelope stores the client-side PIN-wrapped 256-bit Note Vault Key (NVK).
// The server NEVER receives the user's PIN or the plaintext NVK; it only relays
// this encrypted envelope so the user can unlock notes across all their devices.
type VaultKeyEnvelope struct {
	UserID        string    `json:"userId,omitempty"`
	WrappedKey    string    `json:"wrappedKey"`    // Base64 AES-256-GCM(KEK, NVK)
	Salt          string    `json:"salt"`          // Base64 16-byte PBKDF2 salt
	Nonce         string    `json:"nonce"`         // Base64 12-byte GCM nonce (or empty if combined in WrappedKey)
	KDFIterations int       `json:"kdfIterations"` // e.g. 210000
	PinLength     int       `json:"pinLength"`     // 4 or 6
	Version       int       `json:"version"`
	UpdatedAt     time.Time `json:"updatedAt"`
}

// SyncDocument is the server-side representation of a Rowe document.
// When IsLocked is true, PayloadJSON MUST be empty and EncryptedPayload holds
// opaque client-encrypted AES-256-GCM ciphertext so nobody with DB access can read it.
type SyncDocument struct {
	ID               string     `json:"id"`
	UserID           string     `json:"userId,omitempty"`
	SpaceID          string     `json:"spaceId"`
	FolderID         string     `json:"folderId,omitempty"`
	Title            string     `json:"title"`
	IsLocked         bool       `json:"isLocked"`
	PayloadJSON      string     `json:"payloadJson,omitempty"`
	EncryptedPayload string     `json:"encryptedPayload,omitempty"`
	IsStarred        bool       `json:"isStarred"`
	IsTrashed        bool       `json:"isTrashed"`
	Version          int64      `json:"version"`
	OfflinePurged    bool       `json:"offlinePurged,omitempty"`
	BaseVersion      int64      `json:"baseVersion,omitempty"`
	UpdatedAt        time.Time  `json:"updatedAt"`
	DeletedAt        *time.Time `json:"deletedAt,omitempty"`
}

// SyncFolder synchronizes workspace folders so Connections ("Selected Folders") and MCP/REST tools
// can filter and organize documents by folder across devices.
type SyncFolder struct {
	ID        string     `json:"id"`
	UserID    string     `json:"userId,omitempty"`
	Name      string     `json:"name"`
	IconName  string     `json:"iconName"`
	SortOrder float64    `json:"sortOrder"`
	UpdatedAt time.Time  `json:"updatedAt"`
	DeletedAt *time.Time `json:"deletedAt,omitempty"`
}

// Connection represents a server-backed, account-bound MCP or REST API integration endpoint
// configured from macOS or iOS. Each connection carries its own unique URL slug or Bearer secret hash,
// permission level ("Read Only" vs "Read and Write"), and document scope.
type Connection struct {
	ID                string     `json:"id"`
	UserID            string     `json:"userId,omitempty"`
	Kind              string     `json:"kind"` // "MCP" | "API"
	Name              string     `json:"name"`
	EndpointURL       string     `json:"endpointURL"`   // Computed external URL for the client
	DocumentScope     string     `json:"documentScope"` // "All Documents" | "Tasks Only" | "Selected Folders"
	SelectedFolderIDs []string   `json:"selectedFolderIds,omitempty"`
	Permission        string     `json:"permission"` // "Read Only" | "Read and Write"
	AccessMode        string     `json:"accessMode"` // "Public" | "Token Required" | "OAuth (Sign-In Required)"
	EndpointSlug      string     `json:"endpointSlug,omitempty"`
	TokenPrefix       string     `json:"tokenPrefix,omitempty"`
	SecretHash        string     `json:"-"`
	HasSecret         bool       `json:"hasSecret"`
	CreatedAt         time.Time  `json:"createdAt"`
	UpdatedAt         time.Time  `json:"updatedAt"`
	RevokedAt         *time.Time `json:"revokedAt,omitempty"`
}
