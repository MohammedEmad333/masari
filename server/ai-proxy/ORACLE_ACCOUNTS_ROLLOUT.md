# Oracle Accounts staging and production rollout

This runbook applies only to the dedicated Masari Oracle services. Do not
run its commands against EduBridge databases or unrelated containers.

## Container names

Production:
- `masari-ai-proxy`
- `masari-accounts-api`
- `masari-postgres`

Staging:
- `masari-accounts-staging`
- `masari-postgres-staging`

Production and staging use separate PostgreSQL volumes and credentials.
Never attach a staging service to the production database volume.

## Read-only preflight

```bash
set -euo pipefail
cd ~/masari-ai-source/server/ai-proxy
git status --short
git rev-parse HEAD
docker ps --filter name=masari --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'
docker volume inspect ai-proxy_masari-ai-pgdata
docker volume inspect masari-accounts-pr171_stage_pgdata
docker compose -p ai-proxy -f compose.oracle.yaml \
  -f compose.oracle-postgres.yaml config --quiet
```

Stop if the production database volume is not the expected existing volume,
the working tree has unexplained changes, or a verified backup is unavailable.

## Production endpoints

- AI health: `https://ai.edubridge.win/health`
- Accounts health: `https://masari-accounts.edubridge.win/health`
- AI proxy listens on localhost port 8097.
- Accounts API listens on localhost port 8101.
- PostgreSQL is private on `ai-proxy_default`.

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

- Never rerun key generation when `private/conversation_encryption_key`
  already exists. A replacement key cannot decrypt existing conversation
  ciphertext.
- Verify the key is exactly 32 bytes and readable by the Accounts container
  user without printing its contents.
- Restore-test the independent protected recovery copy before deployment.
- Keep staging and production encryption keys separate. Never mount the
  production key into staging.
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
10. Restore a staging database copy into a second isolated PostgreSQL instance
    using the same staging key. Verify the unified snapshot round-trips,
    ciphertext is not plaintext, a wrong key fails, and another account
    cannot read it.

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

For refresh-token rollout, follow the encrypted backup, isolated restore and
compatibility checks in the [Oracle deployment runbook](ORACLE_DEPLOYMENT.md#session-rollout-and-backup-verification).

## Unified snapshot staging gate

Build the reviewed Dockerfile and run the Accounts entry point in isolated
staging first. Check the proxy allows the 4 MiB request envelope over TLS.
Verify that MASARI_CONVERSATION_ENCRYPTION_KEY_FILE already points to a
readable random 32-byte binary secret (existing host path
`private/conversation_encryption_key`). Do not print, replace, rotate or
regenerate it. Stop if missing. Keep an independently protected key recovery
copy separate from the database. The application derives key version 1 with
HKDF-SHA256, 32 zero salt bytes and UTF-8 info `masari/unified-backup/v1`.
Each write uses a fresh 12-byte nonce, a 16-byte tag and JSON array AAD
containing masari/unified, version 1, authenticated UUID and revision.

Use only synthetic data and a separate staging key for testing. Start
accounts_index.mjs to initialize the additive table. Check old document
counts and chat reads before and after. Write a synthetic snapshot, dump
the isolated database, restore into a second isolated database and mount
the same staging key. Verify authenticated GET matches, wrong-key GET fails,
other accounts cannot read it and account deletion erases it. Verify
[Android acceptance](../../docs/UNIFIED_BACKUP.md) before approval.
For rollback revert the staging API and app together, retaining both
schemas and the original key. Legacy builds cannot read unified updates.
Never infer production recoverability from a passing unit test.
