# ADR 0005 — Unified account backup and automatic sync

- Date: 2026-12-14
- Status: Proposed

## Context

Personal documents omit private feeds and cannot represent deletions across
devices. The separate calendar archive requires a passphrase that a new
Google sign-in cannot supply. Local use must survive outages and expiry.

## Decision

Use the authenticated Oracle UUID to own one encrypted schema 1 snapshot.
Derive an independent AES-256-GCM key from the existing raw conversation
master with HKDF-SHA256 and a dedicated purpose. Preserve chat key bytes,
tables, APIs and local archive. The Accounts API sees plaintext in memory.
Only the service with the master can restore a database copy.

Pin each exchange to a cached session. Reconcile local edits against the
last acknowledged snapshot and the latest server revision, then conditionally
write. Archive active device data by owner in secure storage before switching.
Import previously unbound data once. Keep a separate signed-out workspace.
The [protocol](../UNIFIED_BACKUP.md) defines tie breaking and migration.

## Alternatives

- Password-based client encryption requires another secret for recovery.
- Whole-document last writer wins loses offline updates and deletions.
- A per-entity change log would reduce transfers but requires retention,
  compaction and compatibility rules. Revisit if snapshot size becomes limiting.
- An independent host key improves compromise isolation but introduces a
  second provisioning and recovery procedure.

## Consequences and risks

This is server-side encryption at rest. It provides no end-to-end secrecy
from the server. Losing the master jeopardizes both datasets. A compromised
master exposes both. Large snapshots increase memory, transfer and secure
storage costs. Keep this decision Proposed until physical Android acceptance,
isolated PostgreSQL restore/rollback and concurrency tests pass.

## References

- [Decisions 0001–0004](README.md)
- [Accounts deployment and recovery](../../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md)
- [Google identity and Oracle sessions](../GOOGLE_ACCOUNT_INTEGRATION.md)
