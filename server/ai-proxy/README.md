# Masari AI proxy: Oracle + PostgreSQL

The AI proxy accepts only short-lived Oracle-issued bearer sessions. It has no
Firebase Admin SDK, Firebase Authentication, Firebase App Check, or Firestore
runtime dependency.

See the [unified backup API](../../docs/UNIFIED_BACKUP.md) and [isolated restore and rollout checks](ORACLE_ACCOUNTS_ROLLOUT.md). Only the Accounts API handles snapshots.

## Runtime requirements

- Node.js 22+
- Masari PostgreSQL database, shared with the Oracle accounts API
- TokenRouter API key supplied through a protected server-side secret file
- Google OAuth Web client ID configured on the standalone Oracle accounts API
- HTTPS reverse proxy for public traffic

The Android application sends a user question only after an explicit send
action. The AI proxy verifies the opaque Oracle bearer against PostgreSQL,
reserves a per-account and global quota in PostgreSQL, then calls TokenRouter.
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
rate limit before expensive authentication/pairing work. The checked-in
Compose templates are not a record of the live proxy settings. The current
Accounts rollout handoff does not record verified trusted-proxy behavior;
leave trust disabled until the operator verifies the actual boundary and
headers. If trust is enabled, Caddy must overwrite/append `X-Forwarded-For`; the service uses the rightmost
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
The model receives only the text and language explicitly submitted by the
student. The app rejects obvious URLs and credential-bearing text before
sending; this is defence in depth, not a guarantee that every private detail
can be detected.

## Verify

From `server/ai-proxy`, install the test driver and run the Node tests:

```sh
npm install --no-audit --no-fund --ignore-scripts --no-package-lock
npm test
```

The PostgreSQL integration suite skips unless `MASARI_TEST_PG_URL` points to
an isolated, disposable test database. Follow the
[fresh-clone checklist](../../CONTRIBUTING.md#fresh-clone-smoke-checklist)
and validate the Oracle Compose configurations as described in CI. Never
run these integration tests against production.
