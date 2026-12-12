# ADR 0004 — Persistent encrypted AI conversations

- Date: 2026-12-10
- Status: Proposed

## Context

The assistant currently keeps history only in screen memory and sends one
message per model request. The owner requires durable conversations,
multi-turn context, account synchronization after ordinary Google sign-in,
offline access, a hamburger conversation list, rename and explicit delete.
No additional password, QR approval or old-device transfer is wanted.

## Decision

- Scope every conversation to the authenticated Oracle account.
- Cache history locally in encrypted storage and queue offline changes.
- Restore and synchronize after ordinary account sign-in on any device.
- Encrypt titles and message bodies with AES-256-GCM in the Accounts API
  before PostgreSQL persistence. Use a 32-byte random key from a host-only
  secret file, never stored in PostgreSQL or Git.
- This is encryption at rest, not end-to-end encryption. The server can
  decrypt messages to assemble bounded model context. IDs and timestamps
  remain visible for indexing and synchronization.
- Use append-only messages with client-generated UUIDs for idempotent retries.
  Rename uses deterministic timestamps. Explicit deletion removes ciphertext
  and retains a tombstone to prevent stale offline resurrection.
- Never expire conversations automatically. Delete only on explicit user
  action or account deletion.
- Send only the active conversation's bounded ordered context to the model.
  Preserve explicit Send and existing quotas. Do not attach tasks, calendars
  or other conversations.

## Alternatives

- End-to-end encryption with password, recovery key or trusted-device transfer:
  rejected because the owner requires sign-in alone to restore on a new device.
- Plaintext PostgreSQL: rejected because backups would expose chat content.
- One encrypted JSON document: rejected due to concurrent writes, pagination
  and tombstone complexity.
- Automatic retention expiry: rejected by owner requirement.

## Consequences and risks

- The local archive key is device-bound and stored separately from the archive.
  Losing it makes that device cache unreadable; Oracle remains the cross-device
  recovery source. An unreadable archive is preserved for recovery.
- Android Backup excludes the encrypted archive because the key is not portable.
- The server key is high-value. Back it up separately and restrict permissions.
  Key loss makes ciphertext unrecoverable; rotation needs re-encryption.
- Server-side encryption does not protect against a compromised Accounts API
  or privileged host operator. Do not call this end-to-end encryption.
- Metadata remains visible to PostgreSQL administrators.
- Tombstones remain until a safe compaction protocol accounts for long-offline
  devices.
- Apply a bounded recent-message window to control model token usage.
- Existing task/plan and encrypted calendar backup formats remain unchanged.

## References

- [Study assistant](../AI_ASSISTANT_PILOT.md)
- [Oracle integration](../GOOGLE_ACCOUNT_INTEGRATION.md)
- [Oracle deployment](../../server/ai-proxy/ORACLE_DEPLOYMENT.md)
- [RFC 5116](https://www.rfc-editor.org/rfc/rfc5116.html)
