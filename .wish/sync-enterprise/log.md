# Wish Log: sync-enterprise

| # | Idea | Polish / Rethink | Before → After | Wire | Invariants | Equivalence | Kept |
|---|---|---|---|---|---|---|---|
| 0 | Baseline (unmodified `60d5f9d`) | baseline | 180ms (176–184ms) | 877 KB | 2/10 | PASS | baseline |
| 1 | Cache verified `userID` allowlist in `requireAuth` (avoid 200KB `avatar_base64` DB read/req) | rethink | 180ms → 157ms | 877 KB → 876 KB | 2/10 | PASS | kept |
