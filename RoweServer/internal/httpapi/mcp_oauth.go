package httpapi

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"html"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"rowe-server/internal/config"
	"rowe-server/internal/crypto"
	"rowe-server/internal/model"
	"rowe-server/internal/store"
)

type oauthClient struct {
	ClientID     string   `json:"client_id"`
	ClientName   string   `json:"client_name"`
	RedirectURIs []string `json:"redirect_uris"`
	CreatedAt    time.Time
}

type oauthAuthCode struct {
	Code                string
	ClientID            string
	UserID              string
	Email               string
	RedirectURI         string
	CodeChallenge       string
	CodeChallengeMethod string
	Scope               string
	ExpiresAt           time.Time
}

// MCPOAuthHandler implements OAuth 2.0 Discovery (RFC 9728 / RFC 8414),
// Dynamic Client Registration (RFC 7591), and Authorization Code + PKCE (S256)
// so ChatGPT Web, Claude Web, and other Remote MCP clients can authenticate
// users into their Rowe accounts securely.
type MCPOAuthHandler struct {
	store store.Store
	cfg   config.Config

	mu      sync.Mutex
	clients map[string]oauthClient
	codes   map[string]oauthAuthCode
}

func NewMCPOAuthHandler(st store.Store, cfg config.Config) *MCPOAuthHandler {
	return &MCPOAuthHandler{
		store:   st,
		cfg:     cfg,
		clients: make(map[string]oauthClient),
		codes:   make(map[string]oauthAuthCode),
	}
}

func requestOrigin(r *http.Request) string {
	scheme := "https"
	if proto := r.Header.Get("X-Forwarded-Proto"); proto != "" {
		scheme = strings.TrimSpace(strings.Split(proto, ",")[0])
	} else if r.TLS == nil && (strings.HasPrefix(r.Host, "localhost") || strings.HasPrefix(r.Host, "127.0.0.1")) {
		scheme = "http"
	}
	host := r.Host
	if fwdHost := r.Header.Get("X-Forwarded-Host"); fwdHost != "" {
		host = strings.TrimSpace(strings.Split(fwdHost, ",")[0])
	}
	return scheme + "://" + host
}

// ProtectedResourceMetadata serves RFC 9728 metadata at /.well-known/oauth-protected-resource/*.
func (h *MCPOAuthHandler) ProtectedResourceMetadata(w http.ResponseWriter, r *http.Request) {
	origin := requestOrigin(r)
	resourcePath := strings.TrimPrefix(r.URL.Path, "/.well-known/oauth-protected-resource")
	if resourcePath == "" || resourcePath == "/" {
		resourcePath = "/mcp"
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"resource":                 origin + resourcePath,
		"authorization_servers":    []string{origin},
		"bearer_methods_supported": []string{"header"},
		"scopes_supported":         []string{"rowe:read", "rowe:write"},
		"resource_name":            "Rowe Workspace MCP",
	})
}

// AuthorizationServerMetadata serves RFC 8414 metadata at /.well-known/oauth-authorization-server.
func (h *MCPOAuthHandler) AuthorizationServerMetadata(w http.ResponseWriter, r *http.Request) {
	origin := requestOrigin(r)
	writeJSON(w, http.StatusOK, map[string]any{
		"issuer":                                origin,
		"authorization_endpoint":                origin + "/oauth/authorize",
		"token_endpoint":                        origin + "/oauth/token",
		"registration_endpoint":                 origin + "/oauth/register",
		"response_types_supported":              []string{"code"},
		"grant_types_supported":                 []string{"authorization_code", "refresh_token", "client_credentials"},
		"code_challenge_methods_supported":      []string{"S256"},
		"token_endpoint_auth_methods_supported": []string{"none", "client_secret_post", "client_secret_basic"},
		"scopes_supported":                      []string{"rowe:read", "rowe:write"},
	})
}

type registerClientRequest struct {
	ClientName   string   `json:"client_name"`
	RedirectURIs []string `json:"redirect_uris"`
}

// RegisterClient implements RFC 7591 Dynamic Client Registration at POST /oauth/register.
func (h *MCPOAuthHandler) RegisterClient(w http.ResponseWriter, r *http.Request) {
	var req registerClientRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64*1024)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid client registration payload")
		return
	}
	if len(req.RedirectURIs) == 0 {
		writeError(w, http.StatusBadRequest, "redirect_uris is required")
		return
	}
	name := strings.TrimSpace(req.ClientName)
	if name == "" {
		name = "MCP Client"
	}
	clientID := "rowe_mcp_" + crypto.NewID()
	now := time.Now().UTC()
	h.mu.Lock()
	h.clients[clientID] = oauthClient{
		ClientID:     clientID,
		ClientName:   name,
		RedirectURIs: req.RedirectURIs,
		CreatedAt:    now,
	}
	h.mu.Unlock()

	writeJSON(w, http.StatusCreated, map[string]any{
		"client_id":                  clientID,
		"client_name":                name,
		"redirect_uris":              req.RedirectURIs,
		"grant_types":                []string{"authorization_code", "refresh_token"},
		"response_types":             []string{"code"},
		"token_endpoint_auth_method": "none",
		"client_id_issued_at":        now.Unix(),
	})
}

// AuthorizeGet renders the Rowe OAuth sign-in & consent page at GET /oauth/authorize.
func (h *MCPOAuthHandler) AuthorizeGet(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	clientID := q.Get("client_id")
	redirectURI := q.Get("redirect_uri")
	if redirectURI == "" {
		writeError(w, http.StatusBadRequest, "redirect_uri is required")
		return
	}
	h.renderAuthorizePage(w, authorizeFormParams{
		ClientID:            clientID,
		ClientName:          h.lookupClientName(r.Context(), clientID),
		RedirectURI:         redirectURI,
		State:               q.Get("state"),
		CodeChallenge:       q.Get("code_challenge"),
		CodeChallengeMethod: q.Get("code_challenge_method"),
		Scope:               q.Get("scope"),
	}, "")
}

// AuthorizePost verifies Rowe credentials and redirects back with an authorization code.
func (h *MCPOAuthHandler) AuthorizePost(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		writeError(w, http.StatusBadRequest, "invalid form submission")
		return
	}
	params := authorizeFormParams{
		ClientID:            r.FormValue("client_id"),
		ClientName:          h.lookupClientName(r.Context(), r.FormValue("client_id")),
		RedirectURI:         r.FormValue("redirect_uri"),
		State:               r.FormValue("state"),
		CodeChallenge:       r.FormValue("code_challenge"),
		CodeChallengeMethod: r.FormValue("code_challenge_method"),
		Scope:               r.FormValue("scope"),
		Email:               strings.TrimSpace(r.FormValue("email")),
	}
	if params.RedirectURI == "" {
		writeError(w, http.StatusBadRequest, "redirect_uri is required")
		return
	}

	email := strings.ToLower(params.Email)
	if !h.cfg.IsCloudEmailAllowed(email) {
		h.renderAuthorizePage(w, params, "Cloud storage is restricted to authorized Rowe accounts.")
		return
	}
	password := r.FormValue("password")
	user, err := h.store.GetUserByEmail(r.Context(), email)
	if err != nil || !crypto.VerifyPassword(password, user.PasswordHash) {
		h.renderAuthorizePage(w, params, "Invalid Rowe email or password.")
		return
	}

	code, err := crypto.NewOpaqueToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not generate authorization code")
		return
	}

	h.mu.Lock()
	h.pruneExpiredCodesLocked()
	h.codes[code] = oauthAuthCode{
		Code:                code,
		ClientID:            params.ClientID,
		UserID:              user.ID,
		Email:               user.Email,
		RedirectURI:         params.RedirectURI,
		CodeChallenge:       params.CodeChallenge,
		CodeChallengeMethod: params.CodeChallengeMethod,
		Scope:               params.Scope,
		ExpiresAt:           time.Now().UTC().Add(5 * time.Minute),
	}
	h.mu.Unlock()

	target, err := url.Parse(params.RedirectURI)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid redirect_uri")
		return
	}
	rq := target.Query()
	rq.Set("code", code)
	if params.State != "" {
		rq.Set("state", params.State)
	}
	target.RawQuery = rq.Encode()
	http.Redirect(w, r, target.String(), http.StatusFound)
}

// Token exchanges an authorization_code (with PKCE S256 or connection client_secret),
// client_credentials (connection client_id + client_secret), or refresh_token for Bearer JWT tokens.
func (h *MCPOAuthHandler) Token(w http.ResponseWriter, r *http.Request) {
	var grantType, code, redirectURI, codeVerifier, refreshToken, clientID, clientSecret, scope string
	ct := strings.ToLower(r.Header.Get("Content-Type"))
	if strings.Contains(ct, "application/json") {
		var body map[string]string
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64*1024)).Decode(&body); err != nil {
			writeOAuthError(w, http.StatusBadRequest, "invalid_request", "invalid JSON payload")
			return
		}
		grantType = body["grant_type"]
		code = body["code"]
		redirectURI = body["redirect_uri"]
		codeVerifier = body["code_verifier"]
		refreshToken = body["refresh_token"]
		clientID = body["client_id"]
		clientSecret = body["client_secret"]
		scope = body["scope"]
	} else {
		if err := r.ParseForm(); err != nil {
			writeOAuthError(w, http.StatusBadRequest, "invalid_request", "invalid form body")
			return
		}
		grantType = r.FormValue("grant_type")
		code = r.FormValue("code")
		redirectURI = r.FormValue("redirect_uri")
		codeVerifier = r.FormValue("code_verifier")
		refreshToken = r.FormValue("refresh_token")
		clientID = r.FormValue("client_id")
		clientSecret = r.FormValue("client_secret")
		scope = r.FormValue("scope")
	}

	if basicID, basicSecret, ok := extractBasicClientCredentials(r); ok {
		if clientID == "" {
			clientID = basicID
		}
		if clientSecret == "" {
			clientSecret = basicSecret
		}
	}

	switch grantType {
	case "authorization_code":
		if code == "" {
			writeOAuthError(w, http.StatusBadRequest, "invalid_request", "code is required")
			return
		}
		h.mu.Lock()
		rec, ok := h.codes[code]
		if ok {
			delete(h.codes, code)
		}
		h.mu.Unlock()
		if !ok || rec.ExpiresAt.Before(time.Now().UTC()) {
			writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "authorization code invalid or expired")
			return
		}
		if rec.RedirectURI != "" && redirectURI != "" && rec.RedirectURI != redirectURI {
			writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "redirect_uri mismatch")
			return
		}
		if rec.ClientID != "" && clientID != "" && rec.ClientID != clientID {
			writeOAuthError(w, http.StatusUnauthorized, "invalid_client", "client_id mismatch")
			return
		}
		effectiveClientID := rec.ClientID
		if effectiveClientID == "" {
			effectiveClientID = clientID
		}
		if conn := h.lookupConnectionClient(r.Context(), effectiveClientID); conn != nil {
			if conn.UserID != rec.UserID {
				writeOAuthError(w, http.StatusForbidden, "access_denied", "account does not match connection owner")
				return
			}
			if conn.SecretHash != "" {
				if clientSecret != "" {
					if !verifyConnectionClientSecret(conn, clientSecret) {
						writeOAuthError(w, http.StatusUnauthorized, "invalid_client", "invalid client_secret")
						return
					}
				} else if rec.CodeChallenge == "" {
					writeOAuthError(w, http.StatusUnauthorized, "invalid_client", "client_secret is required")
					return
				}
			}
		}
		if rec.CodeChallenge != "" {
			if codeVerifier == "" {
				writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "code_verifier is required")
				return
			}
			sum := sha256.Sum256([]byte(codeVerifier))
			computed := base64.RawURLEncoding.EncodeToString(sum[:])
			if computed != rec.CodeChallenge {
				writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "PKCE verification failed")
				return
			}
		}
		user, err := h.store.GetUserByID(r.Context(), rec.UserID)
		if err != nil || !h.cfg.IsCloudEmailAllowed(user.Email) {
			writeOAuthError(w, http.StatusForbidden, "access_denied", "cloud storage is restricted to authorized Rowe accounts")
			return
		}
		h.issueOAuthTokens(w, r, user, rec.Scope)

	case "client_credentials":
		if clientID == "" || clientSecret == "" {
			writeOAuthError(w, http.StatusUnauthorized, "invalid_client", "client_id and client_secret are required")
			return
		}
		conn := h.lookupConnectionClient(r.Context(), clientID)
		if conn == nil || !verifyConnectionClientSecret(conn, clientSecret) {
			writeOAuthError(w, http.StatusUnauthorized, "invalid_client", "invalid client_id or client_secret")
			return
		}
		user, err := h.store.GetUserByID(r.Context(), conn.UserID)
		if err != nil || !h.cfg.IsCloudEmailAllowed(user.Email) {
			writeOAuthError(w, http.StatusForbidden, "access_denied", "cloud storage is restricted to authorized Rowe accounts")
			return
		}
		h.issueOAuthTokens(w, r, user, scope)

	case "refresh_token":
		if refreshToken == "" {
			writeOAuthError(w, http.StatusBadRequest, "invalid_request", "refresh_token is required")
			return
		}
		if clientID != "" && clientSecret != "" {
			if conn := h.lookupConnectionClient(r.Context(), clientID); conn != nil && conn.SecretHash != "" {
				if !verifyConnectionClientSecret(conn, clientSecret) {
					writeOAuthError(w, http.StatusUnauthorized, "invalid_client", "invalid client_secret")
					return
				}
			}
		}
		hash := crypto.SHA256Hex(refreshToken)
		sess, err := h.store.GetRefreshSessionByHash(r.Context(), hash)
		if err != nil || sess.ExpiresAt.Before(time.Now().UTC()) {
			writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "refresh token invalid or expired")
			return
		}
		_ = h.store.DeleteRefreshSessionByHash(r.Context(), hash)
		user, err := h.store.GetUserByID(r.Context(), sess.UserID)
		if err != nil || !h.cfg.IsCloudEmailAllowed(user.Email) {
			writeOAuthError(w, http.StatusForbidden, "access_denied", "cloud storage is restricted to authorized Rowe accounts")
			return
		}
		h.issueOAuthTokens(w, r, user, "rowe:read rowe:write")

	default:
		writeOAuthError(w, http.StatusBadRequest, "unsupported_grant_type", "grant_type must be authorization_code, client_credentials, or refresh_token")
	}
}

func extractBasicClientCredentials(r *http.Request) (string, string, bool) {
	auth := r.Header.Get("Authorization")
	if !strings.HasPrefix(auth, "Basic ") {
		return "", "", false
	}
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(strings.TrimPrefix(auth, "Basic ")))
	if err != nil {
		return "", "", false
	}
	parts := strings.SplitN(string(raw), ":", 2)
	if len(parts) != 2 {
		return "", "", false
	}
	id, err1 := url.QueryUnescape(parts[0])
	if err1 != nil {
		id = parts[0]
	}
	secret, err2 := url.QueryUnescape(parts[1])
	if err2 != nil {
		secret = parts[1]
	}
	return id, secret, true
}

func (h *MCPOAuthHandler) lookupConnectionClient(ctx context.Context, clientID string) *model.Connection {
	clientID = strings.TrimSpace(clientID)
	if clientID == "" {
		return nil
	}
	conn, err := h.store.GetConnectionByID(ctx, clientID)
	if err != nil || conn == nil || conn.RevokedAt != nil {
		return nil
	}
	if normalizeAccessMode(conn.AccessMode) != accessOAuth {
		return nil
	}
	return conn
}

func verifyConnectionClientSecret(conn *model.Connection, clientSecret string) bool {
	if conn == nil || conn.SecretHash == "" || clientSecret == "" {
		return false
	}
	hashHex := crypto.SHA256Hex(clientSecret)
	return subtle.ConstantTimeCompare([]byte(hashHex), []byte(conn.SecretHash)) == 1
}

func (h *MCPOAuthHandler) issueOAuthTokens(w http.ResponseWriter, r *http.Request, user *model.User, scope string) {
	now := time.Now().UTC()
	mcpAccessTTL := 1 * time.Hour
	accessToken, err := crypto.SignJWT(h.cfg.JWTSecret, crypto.JWTClaims{
		Subject:   user.ID,
		Email:     user.Email,
		TokenType: "mcp_access",
		IssuedAt:  now.Unix(),
		ExpiresAt: now.Add(mcpAccessTTL).Unix(),
	})
	if err != nil {
		writeOAuthError(w, http.StatusInternalServerError, "server_error", "could not sign access token")
		return
	}
	rawRefresh, err := crypto.NewOpaqueToken()
	if err != nil {
		writeOAuthError(w, http.StatusInternalServerError, "server_error", "could not create refresh token")
		return
	}
	sess := &model.RefreshSession{
		ID:        crypto.NewID(),
		UserID:    user.ID,
		TokenHash: crypto.SHA256Hex(rawRefresh),
		Device:    "mcp-oauth",
		ExpiresAt: now.Add(h.cfg.RefreshTokenTTL),
		CreatedAt: now,
	}
	if err := h.store.CreateRefreshSession(r.Context(), sess); err != nil {
		writeOAuthError(w, http.StatusInternalServerError, "server_error", "could not store refresh session")
		return
	}
	if scope == "" {
		scope = "rowe:read rowe:write"
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token":  accessToken,
		"token_type":    "Bearer",
		"expires_in":    int64(mcpAccessTTL.Seconds()),
		"refresh_token": rawRefresh,
		"scope":         scope,
	})
}

func (h *MCPOAuthHandler) lookupClientName(ctx context.Context, clientID string) string {
	h.mu.Lock()
	if c, ok := h.clients[clientID]; ok && c.ClientName != "" {
		h.mu.Unlock()
		return c.ClientName
	}
	h.mu.Unlock()
	if conn := h.lookupConnectionClient(ctx, clientID); conn != nil && conn.Name != "" {
		return conn.Name
	}
	return "MCP Client"
}

func (h *MCPOAuthHandler) pruneExpiredCodesLocked() {
	now := time.Now().UTC()
	for k, v := range h.codes {
		if v.ExpiresAt.Before(now) {
			delete(h.codes, k)
		}
	}
}

func writeOAuthError(w http.ResponseWriter, status int, code, desc string) {
	writeJSON(w, status, map[string]string{
		"error":             code,
		"error_description": desc,
	})
}

type authorizeFormParams struct {
	ClientID            string
	ClientName          string
	RedirectURI         string
	State               string
	CodeChallenge       string
	CodeChallengeMethod string
	Scope               string
	Email               string
}

func (h *MCPOAuthHandler) renderAuthorizePage(w http.ResponseWriter, p authorizeFormParams, errMsg string) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	errBlock := ""
	if errMsg != "" {
		errBlock = fmt.Sprintf(`<div class="err">%s</div>`, html.EscapeString(errMsg))
	}
	page := fmt.Sprintf(`<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Connect %s to Rowe</title>
<style>
  body { margin:0; min-height:100vh; display:flex; align-items:center; justify-content:center;
         background:#0b0c0f; color:#f5f5f7; font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif; }
  .card { width:100%%; max-width:380px; padding:28px; border-radius:20px;
          background:rgba(28,30,36,0.92); border:1px solid rgba(255,255,255,0.10);
          box-shadow:0 24px 64px rgba(0,0,0,0.45); }
  h1 { margin:0 0 8px; font-size:20px; font-weight:650; }
  p { margin:0 0 20px; font-size:13.5px; color:#a1a6b3; line-height:1.45; }
  label { display:block; font-size:12.5px; font-weight:500; color:#c8cdd8; margin-bottom:6px; }
  input[type=email], input[type=password] {
    width:100%%; box-sizing:border-box; padding:11px 13px; margin-bottom:14px; border-radius:11px;
    border:1px solid rgba(255,255,255,0.14); background:rgba(255,255,255,0.06); color:#fff; font-size:14px;
  }
  button { width:100%%; padding:12px; border:none; border-radius:12px; background:#f5f5f7; color:#0b0c0f;
           font-size:14.5px; font-weight:600; cursor:pointer; }
  button:hover { opacity:0.92; }
  .err { margin-bottom:14px; padding:10px 12px; border-radius:10px; background:rgba(239,68,68,0.16);
         color:#fca5a5; font-size:13px; border:1px solid rgba(239,68,68,0.30); }
  .note { margin-top:14px; font-size:11.5px; color:#7d8392; text-align:center; }
</style>
</head>
<body>
  <div class="card">
    <h1>Connect %s to Rowe</h1>
    <p>Sign in with your Rowe account to let <strong>%s</strong> read and manage your unlocked notes and tasks. PIN-locked notes remain zero-knowledge encrypted and inaccessible.</p>
    %s
    <form method="POST" action="/oauth/authorize">
      <input type="hidden" name="client_id" value="%s" />
      <input type="hidden" name="redirect_uri" value="%s" />
      <input type="hidden" name="state" value="%s" />
      <input type="hidden" name="code_challenge" value="%s" />
      <input type="hidden" name="code_challenge_method" value="%s" />
      <input type="hidden" name="scope" value="%s" />
      <label for="email">Rowe Email</label>
      <input id="email" name="email" type="email" value="%s" required autocomplete="username" />
      <label for="password">Password</label>
      <input id="password" name="password" type="password" required autocomplete="current-password" />
      <button type="submit">Authorize Access</button>
    </form>
    <div class="note">Real-time synced via RoweServer · Revoke anytime</div>
  </div>
</body>
</html>`,
		html.EscapeString(p.ClientName),
		html.EscapeString(p.ClientName),
		html.EscapeString(p.ClientName),
		errBlock,
		html.EscapeString(p.ClientID),
		html.EscapeString(p.RedirectURI),
		html.EscapeString(p.State),
		html.EscapeString(p.CodeChallenge),
		html.EscapeString(p.CodeChallengeMethod),
		html.EscapeString(p.Scope),
		html.EscapeString(p.Email),
	)
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(page))
}
