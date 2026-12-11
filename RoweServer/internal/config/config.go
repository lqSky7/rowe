package config

import (
	"crypto/rand"
	"encoding/hex"
	"log"
	"os"
	"strconv"
	"strings"
	"time"
)

// Hardcoded allowlist of authorized Rowe cloud storage accounts.
// Only these accounts are permitted to register, sign in, sync, or use cloud storage.
var allowedCloudEmails = map[string]struct{}{
	"cafkeemail@gmail.com":  {},
	"achubadyal4@gmail.com": {},
}

// Config holds all runtime configuration loaded from environment variables.
type Config struct {
	Addr                          string
	DBPath                        string
	JWTSecret                     []byte
	AccessTokenTTL                time.Duration
	RefreshTokenTTL               time.Duration
	CORSAllowedOrigins            string
	RateLimitPerMin               int
	AuthRatePerMin                int
	DisableCloudAllowlistForTests bool
}

// IsCloudEmailAllowed returns true strictly for the hardcoded authorized Rowe cloud users.
func (c Config) IsCloudEmailAllowed(email string) bool {
	if c.DisableCloudAllowlistForTests {
		return true
	}
	_, ok := allowedCloudEmails[strings.ToLower(strings.TrimSpace(email))]
	return ok
}

func Load() Config {
	addr := envOr("ROWE_ADDR", ":8080")
	dbPath := envOr("ROWE_DB_PATH", "./data/rowe.db")
	cors := envOr("ROWE_CORS_ORIGINS", "*")
	ratePerMin := envIntOr("ROWE_RATE_LIMIT_PER_MIN", 600)
	authRatePerMin := envIntOr("ROWE_AUTH_RATE_PER_MIN", 20)

	secret := os.Getenv("ROWE_JWT_SECRET")
	if len(secret) < 32 {
		if secret != "" {
			log.Println("WARN: ROWE_JWT_SECRET is shorter than 32 bytes; please set a strong random secret in production.")
		} else {
			// Dev fallback: generate ephemeral secret so the server starts cleanly locally.
			buf := make([]byte, 32)
			_, _ = rand.Read(buf)
			secret = hex.EncodeToString(buf)
			log.Println("WARN: ROWE_JWT_SECRET not set; using ephemeral secret (tokens reset on restart). Set ROWE_JWT_SECRET in production.")
		}
	}

	accessTTLHours := envIntOr("ROWE_ACCESS_TOKEN_TTL_HOURS", 30*24)   // 30 days by default
	refreshTTLDays := envIntOr("ROWE_REFRESH_TOKEN_TTL_DAYS", 3650)    // ~10 years (until explicit sign-out)

	return Config{
		Addr:               addr,
		DBPath:             dbPath,
		JWTSecret:          []byte(secret),
		AccessTokenTTL:     time.Duration(accessTTLHours) * time.Hour,
		RefreshTokenTTL:    time.Duration(refreshTTLDays) * 24 * time.Hour,
		CORSAllowedOrigins: cors,
		RateLimitPerMin:    ratePerMin,
		AuthRatePerMin:     authRatePerMin,
	}
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func envIntOr(key string, fallback int) int {
	if v := os.Getenv(key); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n > 0 {
			return n
		}
	}
	return fallback
}
