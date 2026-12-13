# Wish Log: sync-enterprise

| # | Idea | Polish / Rethink | Before → After | Wire | Invariants | Equivalence | Kept |
|---|---|---|---|---|---|---|---|
| 0 | Baseline (unmodified `60d5f9d`) | baseline | 180ms (176–184ms) | 877 KB | 2/10 | PASS | baseline |
| 1 | Cache verified `userID` allowlist in `requireAuth` (avoid 200KB `avatar_base64` DB read/req) | rethink | 180ms → 157ms | 877 KB → 876 KB | 2/10 | PASS | kept |
| 2 | Add opt-in `compactAck: true` on `POST /api/v1/sync/push` to omit payload echo | rethink | 157ms → 130ms | 876 KB → 611 KB | 2/10 | PASS | kept |
| 3 | SQLite WAL concurrent read pool (4 readers), per-conn prepared stmt cache, zero-copy string bind, mmap/cache PRAGMAs | rethink | 130ms → 124ms | 611 KB → 603 KB | 2/10 | PASS | kept |
| 4 | Enterprise reliability core: OCC `baseVersion`/`fastPush`, single-RTT `remoteUpdates` + `watermarkSafe`, strictly monotonic snapshots, O(1) RAM watermark + `ETag`/`304`, pooled/safe gzip middleware, 65s HTTP timeouts | rethink | 124ms → 122ms | 603 KB → 616 KB | 2/10 → 10/10 | PASS | kept |
| 5 | Bounded 64 MiB write-through doc cache in `SQLiteStore` + 60s JWT verify cache + pooled `decodeJSON` buffer | rethink | 122ms → 103ms | 616 KB → 621 KB | 10/10 | PASS | kept |
| 6 | Metadata-only SQLite UPDATE + cached tx stmts + pooled `gzipResponseWriter` + fast-path access logging | polish | 103ms → 112ms | 621 KB → 617 KB | 10/10 | PASS | reverted |
| 7 | Structural split: separate `document_payloads` table from hot `documents` metadata + `wal_autocheckpoint=8000` | rethink | 103ms → 96ms | 621 KB → 601 KB | 10/10 | PASS | kept |
| 8 | Typed JSON response structs + cached TX statements + pooled `gzipResponseWriter` + fast-path error/slow logging | rethink | 96ms → 89ms (2.02x rung!) | 601 KB → 618 KB | 10/10 | PASS | kept |
| 9 | Full client-side enterprise sync (`RoweCore` + `RoweIOS`): OCC `baseVersion`, `compactAck`, `ETag`/`304`, single-doc `watermarkSafe`, off-main envelope decode, incremental search indexing, SSE reconnect catch-up, fixed zlib gzip (`Z_BEST_SPEED` + `Z_STREAM_END`), Habit/Pinboard CRDT re-dirtying, `deviceId` on deletes, iOS background flush & fast-push + Go/Swift unit tests | rethink | 89ms → 95ms (within 5.6% IQR; server unchanged) | 618 KB → 612 KB | 10/10 | PASS | kept |
