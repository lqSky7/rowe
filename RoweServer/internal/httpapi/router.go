package httpapi

import (
	"net/http"
	"sync"
	"time"

	"rowe-server/internal/config"
	"rowe-server/internal/middleware"
	"rowe-server/internal/store"
)

// NewRouter builds the modular HTTP handler tree for RoweServer.
// Adding a new feature module (e.g. tasks, sharing, attachments) is simply mounting
// another handler group onto the versioned /api/v1 mux.
func NewRouter(st store.Store, cfg config.Config) http.Handler {
	mux := http.NewServeMux()

	hub := NewEventHub()
	authH := NewAuthHandler(st, cfg)
	vaultH := NewVaultHandler(st)
	syncH := NewSyncHandler(st, hub)
	mcpOAuthH := NewMCPOAuthHandler(st, cfg)
	mcpH := NewMCPHandler(st, hub, cfg)
	connH := NewConnectionsHandler(st, hub, cfg)
	teamsH := NewTeamsIntegrationHandler(st, hub, cfg)

	baseAuth := middleware.RequireAuth(cfg.JWTSecret)
	var allowedUserCache sync.Map // userID -> bool (avoids reading 200KB+ avatar_base64 from SQLite on every request)
	requireAuth := func(next http.Handler) http.Handler {
		return baseAuth(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if !cfg.HostedTrial && len(cfg.AllowedEmails) > 0 {
				userID := middleware.UserIDFromContext(r.Context())
				if cached, ok := allowedUserCache.Load(userID); ok {
					if !cached.(bool) {
						writeError(w, http.StatusForbidden, "cloud storage is restricted to authorized Rowe accounts")
						return
					}
				} else {
					user, err := st.GetUserByID(r.Context(), userID)
					allowed := err == nil && cfg.IsCloudEmailAllowed(user.Email)
					if err == nil {
						allowedUserCache.Store(userID, allowed)
					}
					if !allowed {
						writeError(w, http.StatusForbidden, "cloud storage is restricted to authorized Rowe accounts")
						return
					}
				}
			}
			next.ServeHTTP(w, r)
		}))
	}
	globalLimiter := middleware.NewRateLimiter(cfg.RateLimitPerMin)
	authLimiter := middleware.NewRateLimiter(cfg.AuthRatePerMin)

	// Health check (unauthenticated)
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{
			"status":  "ok",
			"service": "rowe-server",
			"time":    time.Now().UTC().Format(time.RFC3339),
		})
	})

	// OAuth 2.0 Discovery, Dynamic Client Registration & PKCE for Remote MCP (ChatGPT Web, Claude Web, etc.)
	mux.HandleFunc("GET /.well-known/oauth-protected-resource", mcpOAuthH.ProtectedResourceMetadata)
	mux.HandleFunc("GET /.well-known/oauth-protected-resource/{rest...}", mcpOAuthH.ProtectedResourceMetadata)
	mux.HandleFunc("GET /.well-known/oauth-authorization-server", mcpOAuthH.AuthorizationServerMetadata)
	mux.Handle("POST /oauth/register", authLimiter.Middleware(http.HandlerFunc(mcpOAuthH.RegisterClient)))
	mux.HandleFunc("GET /oauth/authorize", mcpOAuthH.AuthorizeGet)
	mux.Handle("POST /oauth/authorize", authLimiter.Middleware(http.HandlerFunc(mcpOAuthH.AuthorizePost)))
	mux.Handle("POST /oauth/token", authLimiter.Middleware(http.HandlerFunc(mcpOAuthH.Token)))

	// Backend-to-Backend Remote MCP Streamable HTTP endpoints:
	// - /mcp           (OAuth Bearer JWT for full account access)
	// - /mcp/c/{key}   (Account-bound Public capability slug OR Token Required OR OAuth scoped connection)
	mux.HandleFunc("/mcp", mcpH.Handle)
	mux.HandleFunc("/mcp/c/{connKey}", mcpH.HandleConnection)

	// Auth routes (stricter IP rate limit)
	mux.Handle("POST /api/v1/auth/register", authLimiter.Middleware(http.HandlerFunc(authH.Register)))
	mux.Handle("POST /api/v1/auth/login", authLimiter.Middleware(http.HandlerFunc(authH.Login)))
	mux.Handle("POST /api/v1/auth/refresh", authLimiter.Middleware(http.HandlerFunc(authH.Refresh)))
	mux.Handle("POST /api/v1/auth/logout", authLimiter.Middleware(http.HandlerFunc(authH.Logout)))
	mux.Handle("GET /api/v1/auth/me", requireAuth(http.HandlerFunc(authH.Me)))
	mux.Handle("PUT /api/v1/auth/avatar", requireAuth(http.HandlerFunc(authH.PutAvatar)))
	mux.Handle("DELETE /api/v1/auth/avatar", requireAuth(http.HandlerFunc(authH.DeleteAvatar)))

	// Zero-knowledge PIN Vault Key Envelope routes
	mux.Handle("GET /api/v1/vault", requireAuth(http.HandlerFunc(vaultH.GetVault)))
	mux.Handle("PUT /api/v1/vault", requireAuth(http.HandlerFunc(vaultH.PutVault)))

	// Delta Sync, Real-Time SSE Hooks, Focus State & Document routes
	mux.Handle("GET /api/v1/sync/events", requireAuth(http.HandlerFunc(syncH.Events)))
	mux.Handle("GET /api/v1/sync/pull", requireAuth(http.HandlerFunc(syncH.Pull)))
	mux.Handle("POST /api/v1/sync/push", requireAuth(http.HandlerFunc(syncH.Push)))
	mux.Handle("GET /api/v1/leaderboard", requireAuth(http.HandlerFunc(syncH.Leaderboard)))
	mux.Handle("PUT /api/v1/leaderboard/membership", requireAuth(http.HandlerFunc(syncH.JoinLeaderboard)))
	mux.Handle("PUT /api/v1/leaderboard/badge-sharing", requireAuth(http.HandlerFunc(syncH.SetBoardBadgeSharing)))
	// Removing an existing listing remains possible if account cloud eligibility changes.
	mux.Handle("DELETE /api/v1/leaderboard/membership", baseAuth(http.HandlerFunc(syncH.LeaveLeaderboard)))
	mux.Handle("GET /api/v1/achievements", requireAuth(http.HandlerFunc(syncH.GetAchievements)))
	mux.Handle("PUT /api/v1/achievements", requireAuth(http.HandlerFunc(syncH.MergeAchievements)))
	mux.Handle("GET /api/v1/focus/state", requireAuth(http.HandlerFunc(syncH.GetFocusState)))
	mux.Handle("PUT /api/v1/focus/state", requireAuth(http.HandlerFunc(syncH.PutFocusState)))
	mux.Handle("GET /api/v1/documents/{id}", requireAuth(http.HandlerFunc(syncH.GetDocument)))
	mux.Handle("DELETE /api/v1/documents/{id}/offline", requireAuth(http.HandlerFunc(syncH.PurgeOfflineDocument)))
	mux.Handle("DELETE /api/v1/documents/{id}", requireAuth(http.HandlerFunc(syncH.DeleteDocument)))

	// Folders Sync & Server-Backed Connections Management (macOS & iOS)
	mux.Handle("GET /api/v1/folders", requireAuth(http.HandlerFunc(connH.ListFolders)))
	mux.Handle("PUT /api/v1/folders", requireAuth(http.HandlerFunc(connH.PutFolders)))
	mux.Handle("GET /api/v1/connections", requireAuth(http.HandlerFunc(connH.ListConnections)))
	mux.Handle("POST /api/v1/connections", requireAuth(http.HandlerFunc(connH.CreateConnection)))
	mux.Handle("PUT /api/v1/connections/{id}", requireAuth(http.HandlerFunc(connH.UpdateConnection)))
	mux.Handle("DELETE /api/v1/connections/{id}", requireAuth(http.HandlerFunc(connH.DeleteConnection)))

	// Teams Assignments Extension Sync routes
	mux.Handle("POST /api/v1/integrations/teams/sync", requireAuth(http.HandlerFunc(teamsH.Sync)))
	mux.Handle("GET /api/v1/integrations/teams/status", requireAuth(http.HandlerFunc(teamsH.Status)))

	// Scoped External REST API endpoints for API Connections (/api/v1/ext/c/{connKey}/...)
	mux.HandleFunc("GET /api/v1/ext/c/{connKey}", connH.ExtManifest)
	mux.HandleFunc("GET /api/v1/ext/c/{connKey}/folders", connH.ExtListFolders)
	mux.HandleFunc("GET /api/v1/ext/c/{connKey}/documents", connH.ExtListDocuments)
	mux.HandleFunc("POST /api/v1/ext/c/{connKey}/documents", connH.ExtCreateDocument)
	mux.HandleFunc("GET /api/v1/ext/c/{connKey}/documents/{docId}", connH.ExtGetDocument)
	mux.HandleFunc("PATCH /api/v1/ext/c/{connKey}/documents/{docId}", connH.ExtUpdateDocument)
	mux.HandleFunc("DELETE /api/v1/ext/c/{connKey}/documents/{docId}", connH.ExtDeleteDocument)
	mux.HandleFunc("GET /api/v1/ext/c/{connKey}/tasks", connH.ExtListTasks)
	mux.HandleFunc("POST /api/v1/ext/c/{connKey}/tasks", connH.ExtCreateTask)
	mux.HandleFunc("PATCH /api/v1/ext/c/{connKey}/tasks/{taskId}", connH.ExtUpdateTask)
	mux.HandleFunc("DELETE /api/v1/ext/c/{connKey}/tasks/{taskId}", connH.ExtDeleteTask)
	mux.HandleFunc("POST /api/v1/ext/c/{connKey}/integrations/teams/sync", teamsH.ExtSync)
	mux.HandleFunc("GET /api/v1/ext/c/{connKey}/pins", connH.ExtListPins)
	mux.HandleFunc("POST /api/v1/ext/c/{connKey}/pins", connH.ExtCreatePin)
	mux.HandleFunc("DELETE /api/v1/ext/c/{connKey}/pins/{pinId}", connH.ExtDeletePin)

	var handler http.Handler = mux
	handler = gzipMiddleware(handler)
	handler = globalLimiter.Middleware(handler)
	handler = middleware.CORS(cfg.CORSAllowedOrigins)(handler)
	handler = middleware.SecurityHeaders(handler)
	handler = middleware.RecoverAndLog(handler)
	return handler
}
