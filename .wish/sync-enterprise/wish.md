# Wish: Enterprise-grade Rowe Sync Engine

- **Slug:** `sync-enterprise`
- **Branch:** `wish/sync-enterprise`
- **Lock commit SHA:** `fa8ebceb5cef07528de9bb4b39f6f4a8cf39824b`
- **Proof:** `bench/sync-enterprise/run.sh`
- **Baseline:** `metric=178ms` (run 1: `176ms`, run 2: `184ms`, IQR ~7.3%), `wire=877054B`, `invariants=2/10`, `equivalence=PASS`
- **Baseline Breakdown:** `full_pull=9ms`, `batch_push_30x5=62ms`, `delta_pull_100x=15ms`, `single_doc_100x=18ms`, `concurrent_6x25=31ms`
- **Targets:**
  - Speed: `2x → 89ms` (reachable), `10x → 17.8ms` (bounded by 380 loopback HTTP + SQLite fsync floor), `100x → 1.8ms` (unreachable on full HTTP cycle; reachable on push-ACK bytes & idle delta-pull DB cost)
  - Reliability: `2/10 → 10/10` server invariants + client CRDT/gzip/reconnect invariants, 100% stable over 20 repeats with `-race`
- **Budget:** 3 hours or 40 tries
