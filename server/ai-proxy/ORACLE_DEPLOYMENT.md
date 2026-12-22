# Masari Oracle production deployment

Masari production uses one dedicated PostgreSQL 17 database for Oracle
accounts, opaque sessions, legacy personal backups, legacy passphrase-encrypted
calendar backups, unified encrypted account snapshots and AI quotas. The Android application and both server services use Google
OIDC plus short-lived Oracle bearer sessions. Firebase Authentication,
Firebase App Check, Firestore and Firebase Admin are not runtime dependencies.

## Production topology

The AI proxy and Accounts API are separate application services behind HTTPS.
They share Masari's dedicated PostgreSQL service, which is not publicly
exposed. The Accounts service is managed separately from the AI proxy and
PostgreSQL.

See the [production handoff](../../docs/HANDOFF_UNIFIED_BACKUP_PRODUCTION.md)
for the latest reported rollout state. Verify the current Compose project,
active definition, image, reverse-proxy routing and database volume against
the operator's private inventory before making any changes. Do not rename,
remove, recreate or prune the existing PostgreSQL volume during an
application deployment.

## Refresh-session rollout record (2026-12-07 UTC)

The operator reported successful deployment of Accounts API image
`masari-accounts:refresh-cd3abe7238f9`, built from merged commit
`cd3abe7238f95267099b113e5565d3c142deb00f`, using
`compose.refresh-candidate.yaml` in the existing production project.

- The pre-rollout encrypted database backup was restored in an isolated
  PostgreSQL instance. Core data fingerprints matched and the additive
  migration succeeded twice. A newer pre-deployment encrypted backup
  passed checksum and archive-list checks; its copy outside the VM
  matched the server checksum.
- Accounts API started healthy with zero reported restarts. Local and public
  health checks returned HTTP 200. Unauthenticated account access returned
  HTTP 401 and GET refresh returned HTTP 405.
- The session-family and refresh-token tables and nullable family column
  exist. Account, Google identity, personal backup and calendar backup row
  counts matched before and after deployment.
- PostgreSQL and AI proxy container identities were unchanged; both remained
  healthy.
- The rollback image `masari-accounts:rollback-oracle-e5e57de` and the
  original Compose definition were retained.

The operator later verified the refresh-session Compose configuration. The
candidate described in the [production handoff](../../docs/HANDOFF_UNIFIED_BACKUP_PRODUCTION.md)
has since superseded it; treat the refresh-session record as historical, not
as a current deployment target. Never assume the canonical repository
configuration is active. Keep the additive database schema intact.

The operator subsequently reported successful real-device Google sign-in,
offline use, AI access and logout on the signed 2.4.4+29 candidate.
Read-only PostgreSQL output corroborated session issuance, expiry,
refresh-token rotation and revocation safety. See the
[2.4.4 QA record](../../docs/release-qa-v2.4.4.md) for the evidence,
limitations and release scope. These are operator-reported host and device
results, not a live inspection performed by reading this repository.

## Conversation encryption key

The Accounts API requires exactly 32 random bytes at
`/run/secrets/conversation_encryption_key`, sourced from the host-only file
`private/conversation_encryption_key`.

Run the following **once only after the original-key recovery check is
complete**, from the server directory that contains the `private/` directory.
Before generating anything, search all known host paths and Restic/off-host
recovery snapshots for the original key. A PostgreSQL dump does not contain
the key and cannot reconstruct it. If any plausible key or backup is found,
restore-test that exact copy instead. If the original key and every recovery
copy are confirmed unavailable, stop and obtain an explicit owner decision
about permanent loss of existing encrypted conversations before generating
a replacement. This creates a temporary file on the same filesystem and
uses an atomic hard link that refuses to replace an existing destination:

```bash
set -euo pipefail
umask 077
test -d private
key_file=private/conversation_encryption_key

if sudo test -e "$key_file" || sudo test -L "$key_file"; then
  echo "Conversation key already exists; refusing to replace it."
  exit 1
fi

tmp_file="$(sudo mktemp private/.conversation_encryption_key.XXXXXX)"
cleanup() { sudo rm -f "$tmp_file"; }
trap cleanup EXIT

sudo openssl rand -out "$tmp_file" 32
sudo chown 1001:1001 "$tmp_file"
sudo chmod 0400 "$tmp_file"

# ln is atomic and fails if the destination already exists.
sudo ln "$tmp_file" "$key_file"
sudo rm "$tmp_file"
trap - EXIT

test "$(sudo stat -c '%s' "$key_file")" = "32"
sudo stat -c '%U:%G %a %n' "$key_file"
```

If the destination already exists, stop. Do not rerun key generation, truncate
the file, or replace it to resolve a permissions or startup error. Verify its
size and ownership without printing its contents, then use the protected
secrets-recovery process if the original key must be restored.

Back up the exact key bytes separately in the approved encrypted
secrets-recovery store. Restore-test that recovery copy in a separate protected
location and compare the two files without displaying either file's contents.
Keep the recovery copy outside this VM and restrict access. Losing the key
makes encrypted conversation titles/messages and unified account snapshots
unreadable. Never store it in PostgreSQL, Git, logs or database backups. Do
not recreate or rotate it when replacing the Accounts container.

Production deployment is blocked until the existing key is verified or
provisioned once, and its independent recovery copy has been restore-tested.

## Unified backup and legacy calendar compatibility

The unified endpoint `/v1/backups/unified` uses the existing 32-byte
`private/conversation_encryption_key` as the encryption master. It does not
introduce a second production secret file. The Accounts API derives a
purpose-separated AES-256-GCM key with HKDF-SHA256, a 32-byte zero salt and
the UTF-8 info string `masari/unified-backup/v1`. Conversation encryption
continues to use the original key bytes; never rotate or replace that key
when enabling unified backups.

New unified snapshots are encrypted by the Accounts API before PostgreSQL
persistence. The user signs in with Google and is not asked for a separate
backup passphrase. The server can decrypt the snapshot after authenticating
the Oracle account; this is encryption at rest, not end-to-end encryption.
The snapshot includes supported calendar, study, reminder, Moodle API and
course metadata. Binary course files and local paths are excluded.

The legacy `personal` endpoint and passphrase-encrypted `calendar` endpoint
remain for older compatible clients. A legacy calendar archive is not the
same format as the unified snapshot. Unified sync must not attempt to decrypt,
import, overwrite or delete that archive. Restoring it still requires its
original user-supplied passphrase and a compatible legacy build. The first
unified sync can import supported legacy personal tasks/plans and current
local calendar feeds; it does not migrate the old encrypted calendar blob.

The historical two-device encrypted calendar restore recorded above refers
to the legacy passphrase-based archive only. It is not acceptance evidence
for the new unified endpoint. Complete the unified pre-release checks in
[the Accounts rollout guide](ORACLE_ACCOUNTS_ROLLOUT.md) before authorizing
a production rollout.

## Retired staging environment

The separate PR #171 staging environment was retired on 2026-12-15. The
operator verified that its stopped Accounts/PostgreSQL containers and
`masari-accounts-pr171_stage_pgdata` volume were removed, while the production
containers and `masari-refresh-restore-check` retained their original
identities and states. No dedicated Masari staging Compose stack or DNS
record is maintained for PR #224. Do not expect or recreate the old staging
containers or volume. Use disposable isolated PostgreSQL instances and
synthetic data for database restore drills; do not connect them to production.

## Private runtime files

The server directory requires protected files:

- `private/postgres_client_password`
- `private/postgres_server_password`

The production Accounts API reads the same PostgreSQL client password file
as the AI proxy. Google OAuth Web Client ID is supplied as
`MASARI_GOOGLE_OAUTH_CLIENT_ID`. Do not commit secret files or expose
their contents in logs, chat, screenshots, or GitHub.

## Compose configuration

From `~/masari-ai-source/server/ai-proxy`, validate the AI and database
configuration:

```bash
export MASARI_UID="$(id -u)"
export MASARI_GID="$(id -g)"
docker compose -p ai-proxy -f compose.oracle.yaml \
  -f compose.oracle-postgres.yaml config --quiet
```

Validate production Accounts separately:

```bash
export MASARI_GOOGLE_OAUTH_CLIENT_ID="<configured Google Web Client ID>"
docker compose -p masari-accounts-production \
  --project-directory "$PWD" \
  -f compose.oracle-accounts-production.yaml config --quiet
```

Do not paste the OAuth value into logs or chat. The command above checks the
repository template, not the active deployment. Obtain the current live
Compose definition from the operator's private inventory and verify the
image and mounts before any approved deployment. Do not run `up`, `restart`
or recreate containers without separate explicit production authorization.

## Groq-only rollout

This AI proxy starts with Groq off and needs no TokenRouter key. Do not carry
forward the old TokenRouter bind mount or environment values. Without an
enabled, valid Groq config, the assistant returns unavailable. Other Masari
features do not depend on AI. The Groq key may stay in its private file while
the stopped feature is not using it.

1. Verify the exact [Groq project](https://console.groq.com/docs/projects)
   is in a dedicated organization on the [Free plan](https://console.groq.com/settings/billing/plans)
   without paid billing. Verify inference [Zero Data Retention](https://console.groq.com/docs/your-data)
   in the organization that owns the key. The proxy cannot validate the
   provider account's billing or retention settings. Check the [project limits](https://console.groq.com/settings/limits);
   long history can exhaust the token quota even if requests are below the cap.
2. The approved notice-aware app and known Accounts API must already support
   the current saved acknowledgment. No new Accounts or PostgreSQL migration
   is needed for this proxy-only change. Do not enable for legacy builds or for
   missing, stale or unverified acceptance. No such request can reach Groq.
3. Mount `private/groq_api_key` read-only with mode `0600` and service owner.
   Keep the key out of Git, build contexts, logs, chat, and `.env`. Verify the
   active Compose project, working directory, overlays and volume. Back up
   PostgreSQL under the existing procedure and validate the exact Compose
   configuration with `config --quiet`; never print effective secret values.
   Do not recreate Accounts, Caddy, or PostgreSQL for this proxy change.
4. Use the reviewed Caddy/localhost layout and `compose.oracle-groq.yaml`.
   Keep `MASARI_GROQ_PRIMARY_ENABLED=false` until separate activation approval.
   `GROQ_MODEL` defaults to `openai/gpt-oss-120b`; the adapter accepts only
   that model and `openai/gpt-oss-20b`. A local startup event or `/health`
   result is not proof of provider access.
5. Verify the layout with isolated synthetic signed-in requests and bounded
   history. Only Groq may receive an eligible request. Verify unacknowledged
   or legacy requests make no provider attempt. Use offline mocks for Groq
   429, timeout and other outages, never force a live rate limit. The proxy
   uses the existing 23-second admission budget and caps the Groq attempt
   at 8 seconds. Stop if a gate fails; there is no fallback or paid retry.
6. For a no-spend rollback, set `MASARI_GROQ_PRIMARY_ENABLED=false` and
   recreate only `masari-ai` on the reviewed Groq-only image. Do not restore
   a serving image that can route to TokenRouter. Do not remove the Groq key
   file until its mount is removed; leave all database volumes unchanged.

## Backup and deployment safety

Before changing the PostgreSQL container, take a custom-format dump and
verify it with `sha256sum` and `pg_restore --list`. For a stronger restore
test, restore into an isolated temporary PostgreSQL container and compare
the required schema and row counts.

Never run `docker compose down -v`, `docker volume rm`, or
`docker system prune` as part of a Masari deployment. Application image
updates must not recreate the PostgreSQL volume. Keep an independently
stored backup outside this VM for disaster recovery.

## Session rollout and backup verification

1. Discover the active Compose projects, config files, working directories,
   Git revisions, PostgreSQL identity and named volume from the authorized
   host. Validate Compose with `config --quiet` and keep the original images.
2. Follow the host-approved encrypted backup procedure for the dedicated
   Masari database. Use a PostgreSQL custom-format dump, verify the encrypted
   artifact SHA-256, and check the decrypted stream with `pg_restore --list`
   in a restricted environment. Keep private backup files outside the
   repository and the production volume.
3. Restore into a new database in an isolated PostgreSQL instance. Compare
   account, personal backup and encrypted-calendar backup counts and verify
   representative disposable-account fixtures. Test the session migration
   twice and confirm the legacy application still authenticates.
4. After explicit production approval, deploy the backwards-compatible
   Accounts API first. Its startup applies the additive migration. Test
   original and new Android clients, a lost refresh response, device logout,
   cross-device isolation and account deletion using disposable test accounts.
5. Release the Flutter app only after production validation and separate
   publication approval. Keep Caddy, DNS and the PostgreSQL volume intact.
6. If rollback is necessary, restore the prior application images and Compose
   definitions. Keep the additive session schema and all existing backup data.
   Refresh temporarily pauses if the older Accounts API is active.

## Health and functional verification

- GET `/health` confirms process health only.
- Verify unauthenticated account and AI requests return HTTP 401.
- Verify Google OIDC sign-in and Oracle session persistence on a real device.
- Verify the AI proxy accepts the same Oracle bearer session.
- Verify PostgreSQL quota reservations persist across restarts.
- Verify unified backup authentication, account isolation, revision conflicts,
  encrypted persistence, restore and account deletion.
- Verify two-device unified restore and automatic sync without a backup
  passphrase, including offline merge, deletion propagation and account switch.
- Test legacy passphrase-encrypted calendar backup round-trip only with a
  compatible legacy build and the original passphrase.
- Verify the dedicated Groq Free plan, inference Zero Data Retention and no fallback.
- Never expose prompts, bearer tokens, pairing codes, Moodle calendar URLs,
  or personal backup contents in logs.

## Migration status

The deployed production services use Oracle/PostgreSQL and have passed
real-device Google sign-in, two AI questions, legacy personal backup
upload/restore, two-device task/plan sync, and encrypted calendar-link restore.
The recorded calendar-link restore was the legacy passphrase-based format;
it does not validate the new unified backup endpoint. Database backups have
been restored successfully in an isolated test.

Unified backup remains a separate rollout gate: verify the original
master-key recovery copy, complete an isolated PostgreSQL restore/rollback
drill, and complete physical two-device Android acceptance with a pre-release
APK after a separately authorized backend rollout. No dedicated staging
service is maintained. This document records the verified historical
deployment state; it does not execute commands or modify the live server.
