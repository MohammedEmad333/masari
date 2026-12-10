# ADR 0004 — Persistent encrypted AI conversations

- Date: 2026-12-10
- Status: Proposed

## Context and problem

The study assistant currently keeps its chat history only in the Flutter
screen's in-memory list. The AI proxy receives one message at a time and
forwards only that message to TokenRouter. Leaving the screen loses the
visible history and follow-up questions have no prior conversation context.
The owner requires conversations to persist, synchronize to other devices
after ordinary Masari Google sign-in, and never be deleted automatically.
The UI must expose a hamburger conversation list with resume, rename and
explicit delete actions.

The owner explicitly declined an additional password, QR approval or
old-device transfer step. Therefore a newly signed-in device must be able to
restore conversations using its ordinary account session.

## Decision (proposed)

- Scope every conversation to the authenticated Oracle account. Never accept
  an account ID from the request body.
- Cache conversations locally in an encrypted store so they remain readable
  offline. Queue local creates, messages, renames and deletions until the
  account is online.
- Synchronize after sign-in and on foreground/network recovery. A new device
  restores the account's conversations after normal Google sign-in.
- Encrypt conversation titles and message bodies with AES-256-GCM in the
  Accounts API before writing to PostgreSQL. Use a 32-byte random key mounted
  from a host-only secret file, never stored in the database or repository.
- This is server-side encryption at rest, not end-to-end encryption. The
  server can decrypt history to build model context. Account authentication
  and TLS protect access in transit; the database alone does not reveal
  message bodies.
- Keep conversation/message identifiers, timestamps, revisions and deletion
  markers as plaintext metadata for indexing and synchronization.
- Store messages as append-only records with client-generated UUIDs so
  retries are idempotent. Rename uses a timestamp/revision rule. Explicit
  deletion removes ciphertext and leaves a durable tombstone so stale offline
  devices cannot resurrect deleted content.
- Do not expire conversations automatically. Delete only on an explicit
  user action or account deletion.
- Send only the active conversation's bounded, ordered context to the model.
  Do not include other conversations, task/calendar data or unrelated
  account records. Preserve the explicit Send action and existing quota.
- Limit message size, history context and pagination. Reject invalid roles,
  IDs, timestamps, oversized bodies and cross-account access.

## Alternatives considered

1. End-to-end encryption with a password, recovery key or trusted-device
   transfer. Rejected for this release because the owner requires ordinary
   account sign-in alone to restore on a new device.
2. Plaintext PostgreSQL storage. Rejected because database backups would
   expose study conversations.
3. One encrypted JSON document per account. Rejected because it makes
   concurrent edits, append retries, pagination and deletion tombstones
   harder to handle safely.
4. Automatically delete old conversations. Rejected because the owner
   explicitly requires indefinite retention until manual deletion.

## Consequences, trade-offs and risks

- The server-held encryption key is a high-value secret. Back it up separately
  and restrict its file permissions. Key loss makes conversation ciphertext
  unrecoverable; key rotation needs a re-encryption migration.
- Server-side encryption does not prevent a compromised Accounts API or
  privileged server operator from accessing plaintext. Do not describe this
  feature as end-to-end encrypted.
- Conversation metadata remains visible to PostgreSQL administrators.
- A tombstone is retained indefinitely to prevent stale devices from
  restoring deleted content. A future tombstone compaction protocol must
  account for long-offline devices before it can be introduced.
- Concurrent append operations are idempotent by message ID. Rename conflicts
  use a deterministic update timestamp. Offline edits must remain queued until
  acknowledged by the server.
- AI context consumes provider tokens. Apply a bounded recent-message window
  and keep account quota enforcement in PostgreSQL.
- Existing task/plan and encrypted calendar backup formats remain unchanged.

## References

- [Masari study assistant](../AI_ASSISTANT_PILOT.md)
- [Oracle account integration](../GOOGLE_ACCOUNT_INTEGRATION.md)
- [Oracle deployment](../../server/ai-proxy/ORACLE_DEPLOYMENT.md)
- [RFC 5116 — Authenticated Encryption](https://www.rfc-editor.org/rfc/rfc5116.html)
