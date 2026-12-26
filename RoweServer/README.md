# RoweServer

Clean, modular, zero-dependency Go backend for **Rowe** (Auth, Delta Sync, and Zero-Knowledge PIN-Locked Notes).

## Self-hosting

Rowe works offline. New accounts on Rowe’s hosted server get a 10 MB cloud trial.
Accounts created there before the rollout keep their existing allowance.
For ongoing sync, run your own server and point all your devices at the same URL.

1. On a Linux host with Docker Compose, clone this repository and enter `RoweServer`.
2. Copy `.env.example` to `.env`. Replace the placeholder `ROWE_JWT_SECRET` with
   the output of `openssl rand -hex 32`. Keep this file private and back up the
   secret alongside your database. Set `ROWE_ALLOWED_EMAILS` to your email address
   or a comma-separated list of people you trust. Register these accounts before
   exposing the server publicly. An empty list disables new private registrations.
   Leave `ROWE_HOSTED_TRIAL=0` for unlimited private accounts.
3. Run `docker compose up -d --build`. If your host has no `172.17.0.1` bridge,
   remove that port mapping and keep `127.0.0.1:8090:8080`. Data lives in the
   `rowe_data` volume. Back it up before upgrades.
4. Proxy your HTTPS domain to `127.0.0.1:8090`. Allow 10 MiB request bodies and
   streaming responses for sync events. Check that `https://your-domain/healthz`
   returns service `rowe-server` and status `ok`.
5. In onboarding, About or Storage, choose **Use your own server** and enter
   the HTTPS base address without `/api/v1`. Register on your server, then sign
   in there on your other devices. Only use a deployment you trust. Signing in
   syncs local files to that server. Accounts and passwords are separate, and
   content available only on the previous server must be downloaded first.

### Optional trial policy

Set `ROWE_HOSTED_TRIAL=1` and recreate the container to open registration to everyone, ignore the private email list and assign **10,000,000 bytes**
to each new registration. Switching this flag never changes existing accounts.
The limit counts synced document text, identifiers, inline attachments and encrypted
payloads, including trash, plus active folders, connection names and folder lists,
focus state and avatars. It does not meter local files or server bookkeeping.
Permanently deleting cloud documents frees space. Over-limit sync batches return
HTTP 507 without committing any document in the batch.

## Architecture
- **Language**: Go (stdlib HTTP router, PBKDF2-HMAC-SHA256 password hashing, HS256 JWTs, rotating refresh tokens)
- **Database**: SQLite in WAL mode via `internal/store.Store` interface (swap to PostgreSQL later by implementing `Store`)
- **Zero-Knowledge Locked Notes**:
  - Client generates a random 256-bit **Note Vault Key (NVK)** and wraps it locally using a **PBKDF2-HMAC-SHA256** (210,000 iterations) key derived from the user's 4- or 6-digit PIN + random salt.
  - Server stores only the encrypted `vault_keys` envelope (`PUT /api/v1/vault`) and opaque AES-256-GCM `encrypted_payload` ciphertext for locked documents (plaintext `payload_json` is stripped at the store layer).
  - Any of the user's signed-in devices fetches the wrapped vault envelope + encrypted notes and unlocks them locally with the same PIN.

## Endpoints
- `GET /healthz`
- `POST /api/v1/auth/register` — create account
- `POST /api/v1/auth/login` — sign in (returns access JWT, rotating refresh token, user, and vault envelope)
- `POST /api/v1/auth/refresh` — rotate refresh token
- `POST /api/v1/auth/logout` — revoke refresh token
- `GET /api/v1/auth/me` — current user & vault envelope
- `GET /api/v1/vault` / `PUT /api/v1/vault` — fetch or update PIN-wrapped vault key envelope
- `GET /api/v1/sync/pull?since=<unix_ms>` — delta pull
- `POST /api/v1/sync/push` — batch upsert documents
- `GET /api/v1/documents/{id}` / `DELETE /api/v1/documents/{id}`

## Run Locally
```bash
export ROWE_ALLOWED_EMAILS="owner@example.com"
export ROWE_JWT_SECRET="$(openssl rand -hex 32)"
go run ./cmd/server
```

## Run Tests
```bash
go test -v ./...
```

### Private achievements

The iOS and macOS clients track 1/5/15/30 milestones for writing, completed tasks,
pins, habit check-ins, and classes. Stable badge IDs and dated evidence support
offline progress, earned dates, and wearing one earned badge at a time. Existing
workspace snapshots upgrade locally; locked documents, trash and preference
records do not seed achievements. Deleting an earned item's source doesn't revoke it.

Authenticated `GET /api/v1/achievements` returns **only the caller’s** journal.
`PUT` merges the caller's journal atomically; it is not replacement. Its version-1
shape is `{"evidence":{"notes":{"<64 lowercase hex digest>":1700000000000}},"wear":{"badgeId":"notes.1","changedAt":1700000000001}}`.
Send the full bounded evidence with a wear choice; use a null badge ID to take it
off. Omit wear when not known. The bearer token determines the account; no user
ID or content belongs in the payload. Writes are limited to 64 KiB; each allowed
metric keeps its first 50 IDs by (time, ID), retaining the earliest observation
of duplicate IDs. Retrying or reconnecting cannot double-count work. Changes
emit a private `achievements.updated` sync signal. This is private, client-observed
progress, **not** trusted data for a public score, leaderboard, or authorization.

### Opt-in active-day leaderboard

Membership is private by default and scoped to an authenticated account on this server.
This is separate from the private achievement journal. One active day is awarded when
the server accepts at least one changed document in a sync push after joining, using
the server's UTC date. Pulls, conflicts, and identical pushes do not count. Counts
measure synced edits, not time spent, genuine effort, or cheat-proof achievement.

- GET /api/v1/leaderboard?period=week&offset=0: authenticated. Nonmembers receive
  joined=false and no rows. Participants receive public alias, rank, activeDays,
  and isMe, plus wornBadgeId only when separately shared; me and meOffset locate the caller even on a different page.
  Weeks start Monday. Bounds are UTC dates, start inclusive and end exclusive.
  Page size is 25. Scores tie at the same competition rank; ties display by alias.
  Pagination is live: refresh after another member edits, joins, renames or leaves.
- PUT /api/v1/leaderboard/membership: JSON {"alias":"MossFox","consent":true}.
  Creates membership (or changes the caller's public alias). Aliases are unique
  ignoring ASCII case and 3–24 characters; letters/digits may surround internal
  hyphens or underscores. No display name, email, score, timestamp or profile accepted.
- PUT /api/v1/leaderboard/badge-sharing: JSON {"share":true} or {"share":false}.
  Separate consent, off by default. Participants may expose their single currently
  worn, earned badge. The server derives its catalog ID from the saved selection;
  no public history, individual evidence/timestamps, or client-supplied badge ID.
  Turning this off removes the projection; leaving removes the opt-in entirely.
- DELETE /api/v1/leaderboard/membership: idempotently removes this membership and
  all its scoring days in a single transaction. Rejoining starts with zero.

No leaderboard route returns document IDs/content, stable account identifiers,
activity dates, profile avatars, badge ledgers, or workspace metadata. Responses
are private/no-store. No leaderboard events are broadcast to private sync streams.

### Making a document offline-only

Once the native client has safely written and verified its device-only encrypted copy, it calls
`DELETE /api/v1/documents/{id}/offline` using the owning account's access token.
The server atomically removes the active document title, folder, workspace, flags, inline data and
split payload (including embedded media), leaving only an account-scoped ID, version and
timestamp. A successful retry returns the original receipt: `id`, `userId`, `offlinePurged: true`,
`version` and `serverTime` (Unix milliseconds). Only sync APIs expose the redacted deletion
marker. Old clients cannot write that ID again. A disconnected device or a previously exported
file/backup may still have earlier content; the receipt is not a physical erasure guarantee.
An older server without this endpoint must leave the operation pending: ordinary DELETE is **not**
equivalent. Never send the offline payload or PIN to this endpoint.
