# Masari AI proxy: Oracle + PostgreSQL

The AI proxy accepts only short-lived Oracle-issued bearer sessions. It has no
Firebase Admin SDK, Firebase Authentication, Firebase App Check, or Firestore
runtime dependency.

## Runtime requirements

- Node.js 22+
- Masari PostgreSQL database, shared with the Oracle accounts API
- TokenRouter API key supplied through a protected server-side secret file
- Google OAuth Web client ID configured on the standalone Oracle accounts API
- HTTPS reverse proxy for public traffic

The Android application sends a user question only after an explicit send
action. The AI proxy verifies the opaque Oracle bearer against PostgreSQL,
reserves a per-account and global quota in PostgreSQL, then calls the configured model provider.
It never reads Moodle links, calendar data or local task records.

## Oracle deployment

The PostgreSQL Compose overlay adds the Masari-only database and account API.
It must be combined with the AI proxy Compose file. The account API and AI
proxy share the same private PostgreSQL volume and credentials. No Firebase
project, Admin SDK JSON or Firestore database is required.

Keep database and provider credentials in protected files under the server's
private directory. Never commit them, include them in the APK, or paste them
into logs.

## Reverse-proxy client identity

The Oracle Accounts API and AI pairing endpoint use a per-client PostgreSQL
rate limit before expensive authentication/pairing work. In the production
Compose files, `MASARI_TRUST_PROXY=true` is enabled because both services are
bound to localhost and reached through the trusted Caddy reverse proxy.
Caddy must overwrite/append `X-Forwarded-For`; the service uses the rightmost
valid address observed by Caddy. Never expose the Node ports directly or set
`MASARI_TRUST_PROXY=true` when untrusted clients can reach the service
without passing through that proxy. When proxy trust is disabled, the service
uses the TCP peer address and ignores forwarded headers.

## Device session API

`POST /v1/auth/google-oidc` accepts explicit enrollment with a random device
key to issue an access/refresh pair. Clients that omit the device key retain
the legacy one-hour response.

`POST /v1/auth/refresh` accepts the refresh token as a bearer and a JSON body
with `deviceKey` and `retryKey`, each 64 lowercase hex characters with 256 bits
of entropy. An exact retry obtains the same current successor and does not
extend inactivity. The response returns `token`, `expiresAt`, `refreshToken`,
`refreshExpiresAt`, `absoluteExpiresAt` and `accountId`. A rejected, revoked
or expired session returns the same HTTP 401 error. The endpoint shares a
30-attempt per 60-second PostgreSQL window per trusted client address with
refresh-token logout. A denial results in HTTP 429. Temporary failures use
HTTP 503 and leave the client retryable.

`POST /v1/auth/logout` accepts the legacy access bearer, or the device refresh
bearer with a `deviceKey` body. A known revoked or unknown well-formed
refresh bearer receives the same logout response. Credential values and
request bodies must be excluded from reverse-proxy and service logs.
See [ADR 0003](../../docs/adr/0003-rotating-oracle-refresh-sessions.md).

## Quotas and privacy

The PostgreSQL quota engine atomically enforces per-minute, per-day and global
request caps across proxy instances. These are request limits, not provider
billing limits. Configure TokenRouter spending controls separately.

The server does not log prompts, bearer tokens or upstream response bodies.
The provider receives the submitted question, language-specific system
instructions, and up to 12 recent turns (12,000 history characters total) from
that chat. Oracle sessions and account identifiers are never forwarded. The
app rejects obvious URLs and credential-bearing text before sending; this
is defence in depth, not a guarantee that every private detail can be detected.

The default is TokenRouter only. When explicitly enabled, Groq receives an
admitted request first only if it carries the current app notice revision and
the authenticated account has a saved acknowledgment of that same revision.
Legacy, missing, unknown and unacknowledged revisions go to TokenRouter only.
On a network error, timeout, Groq HTTP 408, 429 or 5xx, or an unusable success
response, TokenRouter can receive the same data in one fallback attempt. The
proxy never tries both providers for local auth, validation, quota or capacity
rejections, explicit provider refusals, or other provider 4xx responses. A
TokenRouter 429 is terminal and remains an upstream failure in the app, not
a Masari account-quota error. The Free-plan cap can increase how often
TokenRouter is called; the proxy does not retry Groq or wait for a rate reset.

With Groq enabled, the provider budget is 23 seconds from the start of request
admission, with up to 8 seconds for Groq and 15 for TokenRouter, each bounded
by the remaining time. The chain uses the original request's quota reservation
and returns the same response shape. Each provider's usage is independent;
a timed-out request can still count. Logs contain provider name, outcome,
HTTP status if available and latency, never request or response content. An additive Accounts migration stores only the accepted notice revision for
each authenticated account. The rollout requires an approved notice-aware app
build and reachable, separate privacy information. See [Groq primary rollout](ORACLE_DEPLOYMENT.md#optional-groq-primary)
before turning it on.

## Verify

Run Node syntax checks and tests from the server directory, then validate
both Oracle Compose files. CI also runs PostgreSQL integration tests for
account isolation, revision conflicts, session revocation and account deletion.
