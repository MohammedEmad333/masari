# Masari accounts on Oracle: Firebase-free architecture

## Current application architecture

Google OpenID Connect is used only to establish identity. The Oracle Accounts
API verifies the Google token and can issue a device-bound access and refresh session.
Account profiles, session hashes, unified encrypted account snapshots and AI
quota counters are stored in the Masari-owned PostgreSQL database. The
legacy personal task/plan and passphrase-encrypted calendar backup endpoints
remain available for compatible older clients.

The Android application has no Firebase Core, Firebase Authentication,
Firebase App Check or Cloud Firestore runtime dependency. The AI proxy accepts
Oracle sessions and PostgreSQL is its only quota backend.

## Data and migration safety

[Unified backup](UNIFIED_BACKUP.md) begins after Google sign-in. The Accounts
API encrypts study data, calendar URLs and optional Moodle Web Services
credentials before PostgreSQL persistence. University sessions and local
attachments stay on device. Legacy personal and calendar records remain
available through the original endpoints.

Existing Firestore documents are not deleted or migrated automatically. The
current application cannot access legacy Firestore backups. Users who need
them should export/restore with a compatible legacy build before moving to
the Firebase-free release, then verify the corresponding Oracle backup. No
cloud records are deleted by this source migration.

## Refresh session migration

Accounts startup runs `DEVICE_SESSION_MIGRATION` after the legacy session
schema. It adds `masari_session_families`, `masari_refresh_tokens`, and a nullable
`ai_sessions.family_id` with indexes and foreign keys. The PostgreSQL advisory
lock serializes application of the additive migration across Accounts starts.
Existing account, backup and legacy bearer rows are preserved.
Older apps continue exchanging OIDC for a one-hour bearer. Previously cached
legacy sessions continue to work for their original lifetime.

Roll back the Accounts API and AI proxy images while keeping these schema
additions in place. A previously issued access token remains usable until
its expiry. Refresh resumes after the compatible Accounts API returns.
Avoid dropping the schema or restoring a dump over production as part of an
application rollback. Follow the [Oracle deployment runbook](../server/ai-proxy/ORACLE_DEPLOYMENT.md)
for encrypted backup and isolated restore before production rollout.

## Production status and evidence

The repository's production operations record in
[`server/ai-proxy/ORACLE_DEPLOYMENT.md`](../server/ai-proxy/ORACLE_DEPLOYMENT.md)
describes a deployed Oracle/PostgreSQL topology and reports successful
Google sign-in, AI, backup/restore, two-device sync and isolated database
restore checks. Treat those as recorded deployment evidence, not a live
health check performed by reading this source file. Re-verify the actual host,
running image revisions, database volume and endpoints before any new rollout.

## Refresh-session rollout evidence (2026-12-07 UTC)

The operator reported that production Accounts API
`masari-accounts:refresh-cd3abe7238f9` started successfully and applied the
additive session migration. Account and backup row counts matched the
pre-deployment baseline. PostgreSQL and AI proxy containers were not
recreated. The encrypted backup and its independent copy were checked,
and the earlier pre-rollout archive was restored and migrated twice in
isolation. See the Oracle deployment runbook for rollback precautions.

The published Android build was still 2.4.3+28 at the time of deployment.
Older clients continue using the legacy one-hour bearer flow. The signed
2.4.4+29 candidate was subsequently tested on Android. On 2026-12-09 UTC,
operator-provided PostgreSQL output confirmed one refresh-token rotation
in an existing session family after its access token expired. A new valid
access token was issued and the owner reported that the AI request
succeeded. Revocation safety was also checked. See the
[2.4.4 QA record](release-qa-v2.4.4.md) for evidence and remaining limits.
Official publication requires separate approval.

## Required rollout and regression checks

1. Confirm the Accounts API and AI proxy use the same Masari PostgreSQL
   database, never an EduBridge database.
2. Confirm Google OIDC audience and signing identities match the official
   Android application.
3. Test session issuance, expiry, revocation, sign-out and account deletion.
4. Test unified backup authentication, account isolation, encrypted
   persistence, revision conflicts, account deletion and restore across
   devices without a backup passphrase.
5. Verify the legacy personal and passphrase-encrypted calendar endpoints
   remain compatible. Test legacy calendar restore only with a compatible
   legacy build and its original passphrase; do not migrate or overwrite the
   old encrypted calendar archive automatically.
6. Confirm PostgreSQL quota reservations persist and reject over-limit calls.
7. Test sign-in, sign-out, offline edits, conflict resolution, deletion
   propagation, account switching, reminder rebuilding, local-file exclusion,
   independent AI conversation sync and the assistant on physical Android
   devices.
8. Preserve the existing Android application ID, signing identity and local
   storage compatibility.

A source merge or green CI run does not deploy the Oracle VM, update Caddy,
provision PostgreSQL, change DNS or prove the live production revision.
