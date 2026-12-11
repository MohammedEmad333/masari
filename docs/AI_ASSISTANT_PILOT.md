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
- The chat history shown in the screen is held in the current screen state;
  it is not read from Masari task or calendar storage.

## Conversation history (planned)

The planned service stores account-scoped titles and message bodies as
AES-256-GCM ciphertext in PostgreSQL. The 32-byte key is a server secret
outside the database. IDs and timestamps remain visible. This is encryption
at rest, not end-to-end encryption: the server can decrypt history to build
model context. Flutter will keep an encrypted local cache and queue offline
changes. Explicit deletion uses durable tombstones; there is no automatic
expiry.

The feature is not released until local persistence, multi-device restore,
offline reconciliation, rename/delete propagation and bounded model context
have been implemented and tested on real devices.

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
