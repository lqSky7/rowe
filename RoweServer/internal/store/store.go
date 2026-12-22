package store

import (
	"context"
	"errors"
	"time"

	"rowe-server/internal/model"
)

var (
	ErrNotFound      = errors.New("not found")
	ErrAlreadyExists = errors.New("already exists")
	ErrConflict      = errors.New("version conflict")
)

// PushBatchOptions configures enterprise OCC and single-RTT watermark safety on batch pushes.
type PushBatchOptions struct {
	SinceMs  int64 // Client's last known server watermark (0 if omitted / legacy client)
	FastPush bool  // True when client skipped syncPull before pushing (strict OCC enabled)
}

// PushBatchResult returns atomically saved documents, OCC conflicts (without clobbering server rows),
// unseen remote updates since SinceMs, and whether advancing the client's watermark to ServerTime is lossless.
type PushBatchResult struct {
	Saved                []model.SyncDocument
	Conflicts            []model.SyncDocument
	RemoteUpdates        []model.SyncDocument
	HasMoreRemoteChanges bool
	WatermarkSafe        bool
	ChangedIDs           []string
	ServerTimeMs         int64
}

// Store defines the persistence contract for RoweServer.
// Implementing this interface allows swapping SQLite for PostgreSQL cleanly.
type Store interface {
	Close() error

	// Users & Auth
	CreateUser(ctx context.Context, user *model.User) error
	GetUserByEmail(ctx context.Context, email string) (*model.User, error)
	GetUserByID(ctx context.Context, id string) (*model.User, error)
	UpdateUserPassword(ctx context.Context, userID, passwordHash string) error
	UpdateUserProfile(ctx context.Context, userID, displayName string) error
	UpdateUserAvatar(ctx context.Context, userID, avatarBase64, avatarMime string) error

	// Refresh Sessions
	CreateRefreshSession(ctx context.Context, session *model.RefreshSession) error
	GetRefreshSessionByHash(ctx context.Context, tokenHash string) (*model.RefreshSession, error)
	DeleteRefreshSessionByHash(ctx context.Context, tokenHash string) error
	DeleteAllUserSessions(ctx context.Context, userID string) error

	// Zero-Knowledge Vault Key Envelope
	UpsertVaultKey(ctx context.Context, env *model.VaultKeyEnvelope) error
	GetVaultKey(ctx context.Context, userID string) (*model.VaultKeyEnvelope, error)

	// Documents & Delta Sync
	UpsertDocument(ctx context.Context, doc *model.SyncDocument) (*model.SyncDocument, error)
	UpsertDocumentsBatch(ctx context.Context, docs []model.SyncDocument) ([]model.SyncDocument, error)
	UpsertDocumentsBatchWithOptions(ctx context.Context, userID string, docs []model.SyncDocument, opts PushBatchOptions) (*PushBatchResult, error)
	ListDocumentsSince(ctx context.Context, userID string, since time.Time) ([]model.SyncDocument, error)
	ListDocumentsSinceSnapshot(ctx context.Context, userID string, sinceMs int64) ([]model.SyncDocument, int64, uint64, error)
	GetUserWatermark(ctx context.Context, userID string) (int64, uint64, error)
	HasOtherDocumentsSince(ctx context.Context, userID, excludeDocID string, sinceMs int64) (bool, error)
	GetDocument(ctx context.Context, userID, docID string) (*model.SyncDocument, error)
	GetSyncDocument(ctx context.Context, userID, docID string) (*model.SyncDocument, error)
	PurgeOfflineDocument(ctx context.Context, userID, docID string) (marker model.SyncDocument, changed bool, err error)
	DeleteDocument(ctx context.Context, userID, docID string) error

	// Private per-user achievement journal (bounded union, not last-writer-wins).
	GetAchievements(context.Context, string) (model.AchievementLedger, error)
	MergeAchievements(context.Context, string, model.AchievementLedger) (model.AchievementLedger, bool, error)

	// Opt-in community board. Only the authenticated account controls its membership.
	Board(context.Context, string, string, int, time.Time) (model.BoardPage, error)
	SetBoardBadgeSharing(context.Context, string, bool) error
	JoinBoard(context.Context, string, string) error
	LeaveBoard(context.Context, string) error

	// Adaptive Focus Behavioral State
	GetFocusState(ctx context.Context, userID string) (string, int64, error)
	UpsertFocusState(ctx context.Context, userID, stateJSON string, updatedAt int64) (int64, error)

	// Workspace Folders
	ListFolders(ctx context.Context, userID string) ([]model.SyncFolder, error)
	ReplaceFolders(ctx context.Context, userID string, folders []model.SyncFolder) ([]model.SyncFolder, error)

	// Scoped MCP & REST API Connections
	ListConnections(ctx context.Context, userID string) ([]model.Connection, error)
	GetConnection(ctx context.Context, userID, connID string) (*model.Connection, error)
	GetConnectionBySlug(ctx context.Context, slug string) (*model.Connection, error)
	GetConnectionByID(ctx context.Context, connID string) (*model.Connection, error)
	UpsertConnection(ctx context.Context, conn *model.Connection) (*model.Connection, error)
	DeleteConnection(ctx context.Context, userID, connID string) error
}
