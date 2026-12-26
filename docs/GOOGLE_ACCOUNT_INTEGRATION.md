# Google OIDC and Oracle account integration

Google is the identity provider, not the account database. The Android app
uses `google_sign_in` to obtain a Google OIDC ID token and exchanges it
directly with the Masari Oracle Accounts API. Firebase Authentication and
Firestore are not used by the current application.

## Authentication and storage

The Accounts API verifies the Google token's signature, issuer, audience,
expiry and subject. Google authentication runs only from **Continue with
Google** on the account screen. `currentSession()` reads secure storage
locally. Home startup, app resume and background sync never launch Google.

| Credential or deadline | Policy |
| --- | --- |
| Access token | Opaque Oracle bearer, up to 15 minutes |
| Refresh token | Rotated on first successful renewal, expires after 30 days of inactivity |
| Absolute deadline | 90 days from device sign-in |
| Legacy bearer | Original one-hour validity, followed by one explicit sign-in |

Account, backup and assistant requests can obtain a fresh access token.
Automatic sync retries while the app is foregrounded and pins each sync to the
configured Oracle account and bearer. PostgreSQL still checks the expected
backup revision to prevent overwriting a newer device snapshot. During an
outage, local tasks, plans, library content, calendars and reminders remain
available.

Android Secure Storage holds the session as one encrypted record. A lost
response retries the same refresh operation. An unexpected reuse revokes the
affected device family. Online logout revokes that family. Offline logout
clears local authentication immediately and retries server revocation when
the app is foregrounded with connectivity. Deleting an account invalidates
every family belonging to it.

The account page shows the name, email and photo address read from the Google
ID token at sign-in. They are kept in that same device record, are not synced,
stored by the Accounts API or used for authentication, and are removed on
sign-out or account deletion. Opening the page loads the photo from Google.

The AI proxy validates the same opaque access tokens through PostgreSQL. AI
request quotas remain durable PostgreSQL records. See
[ADR 0003](adr/0003-rotating-oracle-refresh-sessions.md).

## User data boundaries

[Unified backup](UNIFIED_BACKUP.md) begins after Google sign-in. The Accounts
API encrypts study data, calendar URLs and optional Moodle Web Services
credentials before PostgreSQL persistence. University sessions and local
attachments stay on device. Legacy personal and calendar records remain
available through the original endpoints.

- The app's core local tasks, Moodle calendars, course library, offline use
  and notifications remain available without signing in.
- Existing legacy Firestore documents are not automatically imported,
  deleted or migrated. The Firebase-free application cannot access them.

## Operational references

See [Oracle account migration](ORACLE_ACCOUNT_SYSTEM_MIGRATION.md) for
migration safety and [Oracle rollout](../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md)
for staging/production checks. The production topology and reported
verification are recorded separately in
[Oracle deployment](../server/ai-proxy/ORACLE_DEPLOYMENT.md).
