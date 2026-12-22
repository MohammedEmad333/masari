# Masari study assistant

The study assistant is an optional, text-only external AI feature. It is not a
local calendar agent and does not have access to Moodle calendars, local tasks,
study plans, notes, private links, tokens or backup contents.

## User-visible behavior

- The assistant sends a request only after the student explicitly taps Send.
- The client sends the submitted message and selected language to the configured
  HTTPS endpoint. It also sends a fixed `consent: true` request field after
  that explicit action; this is protocol metadata, not a separate checkbox.
- The client requires a valid Oracle-issued session and sends it as a bearer
  credential.
- The current client limits a message to 500 characters and screens obvious
  URLs and credential-like strings before sending.
- For a signed-in Oracle account, conversations are persisted in an encrypted
  local archive and queued changes synchronize when the account session and
  network are available. Sending a new AI request still requires an explicit
  Send action and network access.
- Conversation history is separate from Masari task and calendar storage.

## Conversation history (production API deployed; Android acceptance pending)

The implementation is merged into `main` at
`8668bae5064c77a5eedffc409a2951c30e1d5a3e`. It adds account-scoped
conversation APIs and an AES-256-GCM PostgreSQL store. The 32-byte server
key must be read from a protected host-only secret file; IDs and timestamps
remain visible. This is encryption at rest, not end-to-end encryption: the
Accounts API can decrypt history to build model context.

The [rollout handoff](HANDOFF_UNIFIED_BACKUP_PRODUCTION.md) records that the
conversation-enabled Accounts API was deployed on December 17–18, 2026.
The operator reported that protected key recovery passed, the key was mounted
read-only and unauthenticated conversation requests returned HTTP 401. These
checks do not prove signed-in history or cross-device recovery works. The
v2.4.5 Android candidate is still unpublished. For future deployments, keep
the [conversation-key gate](../server/ai-proxy/ORACLE_DEPLOYMENT.md#conversation-encryption-key).

Flutter stores an account-scoped encrypted local snapshot using a device-bound
key in Android Secure Storage. If an archive exists but its key is missing or
invalid, the archive is preserved under an unreadable recovery filename; it
is never silently overwritten with a new key. Android backup excludes the
archive because its key is deliberately device-bound. Oracle remains the
cross-device recovery source.

Synchronization uses durable pending operations, account checks, tombstones
before stale uploads, idempotent message IDs, verified create conflicts and
cursor pagination for conversation lists and long message histories. Explicit
deletion clears local message content and server ciphertext while retaining a
tombstone. There is no automatic expiry.

Automated Flutter, proxy and PostgreSQL checks passed for the recorded
candidate. Real-device sign-in, offline recovery, cross-device pagination and
synchronization, account switching and deletion checks are still required.
Record the results in the [v2.4.5 QA checklist](release-qa-v2.4.5.md).

## Server behavior

The AI proxy authenticates Oracle sessions against PostgreSQL, reserves
per-account durable quota in PostgreSQL, then forwards only the question and
language to TokenRouter. The server system instruction tells the model not to
claim access to user calendars/tasks or to claim it has changed or scheduled
anything.

The proxy does not log prompts, bearer tokens or provider response bodies. For multi-turn requests, the client sends only the most recent bounded messages from the active conversation; other conversations and Masari task/calendar data are excluded.
Provider-side spending limits and retention/privacy terms must be configured
and reviewed separately.

## Limits and safety

- The assistant cannot create, edit, complete or reschedule Masari tasks.
- It cannot inspect Moodle or personal backup data.
- Prompt screening is defense in depth, not a guarantee that every sensitive
  detail can be detected. Do not submit passwords, private links, tokens,
  personal identifiers or confidential information.
- CI tests and server health checks do not replace real-device verification
  of sign-in, session expiry, quota enforcement and the user-visible send flow.

Run Flutter tests and the Node/PostgreSQL CI suite before publishing changes.
