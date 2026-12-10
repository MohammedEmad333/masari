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

The planned conversation service stores account-scoped titles and message bodies
as AES-256-GCM ciphertext in PostgreSQL. The encryption key is a 32-byte
server secret outside the database. Metadata such as account/conversation IDs,
message IDs and timestamps remains visible to the server. This is encryption
at rest, not end-to-end encryption: the server can decrypt content to build
model context. The Flutter client is planned to keep an encrypted local cache,
queue offline changes and synchronize after account sign-in. Explicit deletes
use durable tombstones; conversations have no automatic retention expiry.

The feature is not released until local persistence, multi-device restore,
offline reconciliation, rename/delete propagation and model-context limits
have been implemented and tested on real devices.

## Server behavior

The AI proxy authenticates Oracle sessions against PostgreSQL, reserves
per-account durable quota in PostgreSQL, then forwards only the question and
language to TokenRouter. The server system instruction tells the model not to
claim access to user calendars/tasks or to claim it has changed or scheduled
anything.

The proxy does not log prompts, bearer tokens or provider response bodies.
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
