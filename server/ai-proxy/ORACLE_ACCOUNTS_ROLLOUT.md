# Oracle Accounts production rollout

This runbook applies only to the dedicated Masari Oracle services. Do not
run its commands against EduBridge databases or unrelated containers.

## Environments

The dedicated PR #171 staging environment was retired on 2026-12-15.
There is no shared Masari staging service. Run integration and recovery
checks against disposable, isolated PostgreSQL instances with synthetic data
and a test key; never point the test suite at production.

## Container names

Production:
- `masari-ai-proxy`
- `masari-accounts-api`
- `masari-postgres`

## Read-only preflight

```bash
set -euo pipefail
cd ~/masari-ai-source/server/ai-proxy
git status --short
git rev-parse HEAD
docker ps --filter name=masari --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'
docker volume inspect ai-proxy_masari-ai-pgdata
docker compose -p ai-proxy -f compose.oracle.yaml \
  -f compose.oracle-postgres.yaml config --quiet
```

Stop if the production database volume is not the expected existing volume,
the working tree has unexplained changes, or a verified backup is unavailable.

## Production endpoints

- AI health: `https://ai.edubridge.win/health`
- Accounts health: `https://masari-accounts.edubridge.win/health`

A missing bearer must be rejected with HTTP 401 by
`/v1/assistant/ask` and `/v1/account/me`.

## Google OIDC and sessions

The Accounts API verifies Google OIDC ID tokens against the configured
Google Web Client ID and issues opaque Oracle bearer sessions. The AI proxy
validates those sessions against the same PostgreSQL database. Do not
enable account enrollment for untrusted or automated requests.

## Conversation encryption key gate

Before deploying an Accounts API image that includes persistent AI
conversations, follow the no-clobber key provisioning and recovery procedure
in the [Oracle deployment runbook](ORACLE_DEPLOYMENT.md#conversation-encryption-key).
The conversation-enabled production rollout and its recovery check were
reported complete in the [production handoff](../../docs/HANDOFF_UNIFIED_BACKUP_PRODUCTION.md).
The older refresh-session Compose file is a rollback reference, not the
active candidate. Verify the live Compose definition and mounts with the
operator's private runbook before applying any commands. Do not apply the
generic repository template to production as a substitute.

- Never rerun key generation when `private/conversation_encryption_key`
  already exists. A replacement key cannot decrypt existing conversation
  ciphertext.
- Verify the key is exactly 32 bytes and readable by the Accounts container
  user without printing its contents.
- Restore-test the independent protected recovery copy before deployment.
- Do not create a replacement key until all original-key and recovery-copy
  locations have been checked. If no original or recoverable copy exists,
  stop for an explicit key-loss decision before provisioning a new key.
- Do not deploy the conversation-enabled Accounts API until the key and its
  recovery copy are verified. A healthy `/health` response alone does not
  prove conversation encryption is configured correctly.

After the key gate, perform real-device acceptance with disposable accounts:
create and rename conversations; synchronize more than one page of summaries
and messages; take one device offline; delete a conversation on the other
device; reconnect and confirm the tombstone prevents stale resurrection;
switch accounts and verify isolation; then restore history on a second device.

## Unified backup and two-device verification

1. Take a custom-format PostgreSQL backup before server changes.
2. Verify SHA-256 and `pg_restore --list`.
3. Restore a copy into an isolated test database/container before testing
   application rollback or schema changes.
4. On device 1, explicitly sign in with disposable Google account A. Verify
   the first unified snapshot includes primary and additional Moodle feeds,
   feed labels, cached calendar/API/session events, manual tasks, plans and
   steps, group tasks, completed state, reminder preferences, theme/language,
   Moodle Web Services credentials and course/chapter/link metadata.
5. Confirm the first backup and every later restore work without a backup
   passphrase or a manual upload/restore action. On a clean device 2, sign in
   with the same Google account A and verify the supported data is restored.
6. Confirm local course files are not uploaded: device 2 shows an unavailable
   local-file marker while the original file remains available on device 1.
   Verify no local file path or file bytes appear in the request or database.
7. Make independent edits on both devices while one is offline. Test a
   revision race, HTTP 409 re-read/merge, deletion against a concurrent edit,
   repeated retries, app restarts and reconnection. Verify convergence and
   that deleted items do not reappear.
8. Sign out from A, sign in with disposable account B, and verify that A's
   calendars, credentials, tasks, reminders, course metadata and local paths
   are not visible or uploaded under B. Sign back in as A and verify its
   workspace is restored.
9. Verify AI conversations continue to use their separate encrypted store
   and are not duplicated inside the unified snapshot.
10. Restore a disposable database copy into a second isolated PostgreSQL
    instance using the exact protected recovery copy of the key for that
    dataset. Verify the unified snapshot round-trips, ciphertext is not
    plaintext, a wrong key fails, and another account cannot read it.

## Legacy backup compatibility

The old `personal` and `calendar` endpoints remain available for compatible
older clients. The legacy calendar archive is encrypted using the user's
passphrase; it is not automatically decrypted, imported, overwritten or
deleted by unified sync. Recover that archive only with a compatible legacy
build and its original passphrase. The new unified backup path uses the
server-managed encryption key and never asks the user for a backup password.

The unified sync uses the last acknowledged base snapshot and revision to
merge additions, edits and deletions. A device must retain its account-scoped
base to distinguish deletions from new additions. Do not clear or replace
that base as a troubleshooting shortcut.

## Rollback and data safety

Keep the prior application image tags and Compose files until the new
services pass health, authentication, backup, and AI checks. Rollback should
replace only the application container. Never delete or recreate the
PostgreSQL volume. Never run `docker compose down -v`, `docker volume rm`,
or `docker system prune` during deployment.

An older image does not know about newer tables. If an account is deleted
while it is active, encrypted unified backups, conversations and the privacy
acknowledgment remain until the current image runs again. It clears them at
startup and hourly. Before restoring an older database backup, read
[how devices recover](../../docs/UNIFIED_BACKUP.md#restoring-an-older-server-backup).

### Carry accounts over a restore

A backup does not know accounts created or deleted after it was taken. Without
this step, new users get a new account ID and an empty workspace, and deleted
accounts become active again. Do this only if the replaced database can still
be read.

1. Stop the Accounts API and the AI proxy so nothing changes during the export.
2. Connect to the **replaced** database with `psql` and export:

   ```sql
   \copy (SELECT account_id, created_at, disabled_at FROM ai_accounts) TO 'accounts.csv' CSV
   \copy (SELECT google_sub, account_id, created_at FROM ai_google_oidc_accounts) TO 'identities.csv' CSV
   ```

3. Connect to the **restored** database, before any service uses it, with
   `psql -v ON_ERROR_STOP=1` from the same directory:

   ```sql
   BEGIN;
   CREATE TEMP TABLE old_accounts (account_id uuid, created_at timestamptz, disabled_at timestamptz) ON COMMIT DROP;
   CREATE TEMP TABLE old_identities (google_sub text, account_id uuid, created_at timestamptz) ON COMMIT DROP;
   \copy old_accounts FROM 'accounts.csv' CSV
   \copy old_identities FROM 'identities.csv' CSV
   -- Accounts deleted after the backup stay deleted.
   UPDATE ai_accounts a SET disabled_at = o.disabled_at FROM old_accounts o
     WHERE a.account_id = o.account_id AND a.disabled_at IS NULL AND o.disabled_at IS NOT NULL;
   DELETE FROM masari_account_documents WHERE account_id IN (SELECT account_id FROM ai_accounts WHERE disabled_at IS NOT NULL);
   DELETE FROM masari_account_profiles WHERE account_id IN (SELECT account_id FROM ai_accounts WHERE disabled_at IS NOT NULL);
   DELETE FROM ai_sessions WHERE account_id IN (SELECT account_id FROM ai_accounts WHERE disabled_at IS NOT NULL);
   DELETE FROM masari_session_families WHERE account_id IN (SELECT account_id FROM ai_accounts WHERE disabled_at IS NOT NULL);
   DELETE FROM ai_pairing_codes WHERE account_id IN (SELECT account_id FROM ai_accounts WHERE disabled_at IS NOT NULL);
   DELETE FROM ai_google_oidc_accounts WHERE account_id IN (SELECT account_id FROM ai_accounts WHERE disabled_at IS NOT NULL);
   -- Accounts created after the backup keep their IDs.
   INSERT INTO ai_accounts (account_id, created_at, disabled_at)
     SELECT account_id, created_at, disabled_at FROM old_accounts ON CONFLICT (account_id) DO NOTHING;
   INSERT INTO ai_google_oidc_accounts (google_sub, account_id, created_at)
     SELECT google_sub, account_id, created_at FROM old_identities ON CONFLICT (google_sub) DO NOTHING;
   -- Must return no rows.
   SELECT o.account_id FROM old_identities o
     LEFT JOIN ai_google_oidc_accounts i USING (google_sub, account_id) WHERE i.google_sub IS NULL;
   ```

   Run `COMMIT;` only if the last query returned no rows. Otherwise run
   `ROLLBACK;` and investigate.

4. Start the current Accounts image. Its startup cleanup removes the remaining
   encrypted data of deleted accounts.
5. Delete both CSV files. They link Google identities to accounts.

Carried-over users sign in with Google again. Their devices then upload the
data they hold under the same account ID.

For refresh-token rollout, follow the encrypted backup, isolated restore and
compatibility checks in the [Oracle deployment runbook](ORACLE_DEPLOYMENT.md#session-rollout-and-backup-verification).

## Unified snapshot release gate

Use the isolated environment described above. Before any future
production rollout:

1. Re-verify that the original 32-byte conversation key exists and that its
   independent protected recovery copy can be restored. Do not generate or
   rotate a key as a shortcut.
2. Confirm the production reverse proxy accepts the 4 MiB HTTPS request
   envelope. Confirm the reviewed Accounts image contains the unified store
   and that startup applies the additive table schema.
3. Use synthetic data and a disposable encryption key in an isolated
   PostgreSQL instance to test schema creation, AES-256-GCM round-trip,
   wrong-key rejection, revision conflicts, account isolation and account
   deletion. Restore a separate database copy using the matching protected
   key for that dataset.
4. After the backend rollout has separate explicit authorization, install a
   pre-release APK on two physical Android devices and run the acceptance
   steps in [the unified backup guide](../../docs/UNIFIED_BACKUP.md). Do not
   publish the app until this acceptance is complete.

The application derives key version 1 with HKDF-SHA256, 32 zero salt bytes
and UTF-8 info `masari/unified-backup/v1`. Each write uses a fresh 12-byte
nonce, a 16-byte tag and JSON array AAD containing masari/unified, version 1,
the authenticated UUID and revision. Legacy builds cannot read unified
updates. Never infer production recoverability from a passing unit test.
