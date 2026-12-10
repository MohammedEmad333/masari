# ADR 0003 — Rotating Oracle refresh sessions

- Date 2026-12-06
- Status Accepted
- Accepted: 2026-12-07 (production Accounts API rollout approved and completed; Android release validation was pending at acceptance).

## Context

Google OIDC establishes identity when the user presses **Continue with Google** in the account screen. ADR 0002 removed provider authentication from startup and background work. A legacy Oracle bearer expires after one hour, which interrupts opt-in cloud sync even when the user is still using the same device. A refresh may commit in PostgreSQL after the client loses its HTTP response. Treating the next request as theft without checking its proof would sign out a healthy device.

## Decision and rationale

The Accounts API issues an opaque access token for up to 15 minutes and an opaque refresh token with 30 days of sliding inactivity and a 90-day absolute lifetime. A successful first use of a refresh token moves the inactivity deadline to the earlier of 30 days from that use and the absolute deadline. Read-only local session lookup and interactive Google sign-in remain as described in ADR 0002. Only cloud operations request renewal.

Keep the bearer in the existing `ai_sessions` table and verifier so the deployed AI proxy and old Android clients can interoperate. Extend that table with a nullable family reference. A new family binds the Oracle account to the hash of a random installation secret and has one current refresh token. PostgreSQL holds SHA-256 hashes of credentials and retry proofs. An account lock followed by a family row lock orders refresh, sign-in, revocation and account deletion.

The client writes an independently random retry proof before sending a refresh. The server derives the successor using HMAC-SHA-256 with the presented refresh token, the installation secret, the retry proof and a fixed versioned context. An exact retry recovers the same successor while it is current. It can receive a fresh access token without extending the family deadline. An exact retry for a superseded successor returns an authentication failure without revoking the family. Presenting a spent token with a different proof revokes that family and its access tokens. A current token presented with an incorrect device key cannot rotate.

Flutter stores the installation secret, token pair, expiries, retry proof and pending revocations in one encrypted Android Secure Storage entry. Android confirms disk persistence off the UI thread before a refresh can mutate server state. A shared single-flight operation coordinates app clients. If the app signs out while a refresh is underway, it discards the late response. A durable logout request may use a spent token with its device key to revoke the family once connectivity returns.

## Alternatives considered

- Persist an encrypted copy of the successor on the server for retries. This would introduce a server decryption key and recoverable refresh credentials in database backups.
- Allow any retry of a spent token during a grace period. This would let possession of the old bearer bypass reuse detection during that period.
- Introduce self-contained access JWTs. The existing AI proxy already validates opaque database-backed credentials and the database gives immediate account and family revocation.
- Use a hardware-backed public-key proof for every request. This is a possible follow-up. The first release uses a random installation secret protected by Android Secure Storage.

## Consequences, trade-offs, and risks

- A captured complete refresh request contains authority to retry it. Protect all three values in TLS, device storage and infrastructure logging. A device key is an installation secret and does not attest hardware identity.
- A lost or corrupted secure-storage record can require manual sign-in. The refresh family can remain active after offline sign-out until the device reconnects or the family expires.
- A locked or unavailable database pauses cloud work. Local tasks, plans, course library and cached calendars remain usable.
- The server must be deployed before distributing the new application. Legacy one-hour bearers age out naturally. A destructive schema rollback would invalidate new sessions, so rollback keeps the additive schema in place.
- A new record can be issued for an existing account on the same device. Issuing it revokes only that device's previous family. Account deletion retains its existing product semantics, including deletion of that account's backups.

## References

- [ADR 0002 — Explicit-only Google authentication](0002-explicit-only-google-authentication.md)
- [Oracle account integration](../GOOGLE_ACCOUNT_INTEGRATION.md)
- [Oracle rollout runbook](../../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md)
- [RFC 9700, Refresh Token Protection](https://www.rfc-editor.org/rfc/rfc9700.html#section-4.14)
- [PostgreSQL row locking](https://www.postgresql.org/docs/17/explicit-locking.html)
- [Android write persistence](https://developer.android.com/reference/android/content/SharedPreferences.Editor#apply())
