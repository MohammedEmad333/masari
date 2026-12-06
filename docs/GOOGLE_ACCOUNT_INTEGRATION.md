# Google OIDC and Oracle account integration

Google is the identity provider, not the account database. The Android app
uses `google_sign_in` to obtain a Google OIDC ID token and exchanges it
directly with the Masari Oracle Accounts API. Firebase Authentication and
Firestore are not used by the current application.

## Authentication and storage

The Accounts API verifies the Google token's signature, issuer, audience,
expiry and subject. Oracle owns Masari account IDs and issues revocable,
short-lived opaque sessions. PostgreSQL stores account mappings and session
token hashes. The Android app stores the session securely.

The AI proxy validates the same Oracle sessions against the shared Masari
PostgreSQL database. AI request quotas are durable PostgreSQL records.

Google authentication is explicit and user-initiated only. App startup and
background synchronization read only an unexpired Oracle session from secure
storage. They never initialize Google Sign-In, launch its native account
sheet, or exchange a Google token. When the Oracle session expires, cloud
features wait for the user to choose **Continue with Google** from the account
screen; local tasks, plans, library content, cached calendars and reminders
remain available without signing in or connecting to the network.

## User data boundaries

- Moodle passwords, browser sessions and private ICS URLs remain on-device.
- Moodle calendar URLs are encrypted on the device before optional Oracle
  calendar backup.
- Personal task and study-plan backups are stored on Oracle after explicit
  user action or enabled opt-in sync.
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
