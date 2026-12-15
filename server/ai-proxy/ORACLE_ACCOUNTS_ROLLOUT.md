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

## PR #224 isolated staging deployment

The dedicated PR #224 staging definition is
`compose.oracle-accounts-staging.yaml`. It creates a separate PostgreSQL
container, private Compose network, database volume
`masari-accounts-pr224-stage-pgdata`, Accounts container and staging-only
encryption key mount. The Accounts API is bound to host loopback port 8102.
It does not join the production network or mount production secrets.

### Read-only host preflight

Before provisioning anything, inspect whether an older PR #171 staging
environment, the selected port, Caddy and the staging DNS name already exist:

```bash
set -euo pipefail

echo "===== EXISTING MASARI CONTAINERS ====="
docker ps -a --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' |
  grep -E 'masari|NAMES' || true

echo "===== EXISTING MASARI VOLUMES ====="
docker volume ls --format '{{.Name}}' | grep -E 'masari|NAMES' || true

echo "===== COMPOSE PROJECTS ====="
docker compose ls

echo "===== STAGING PORT ====="
if sudo ss -ltnp | grep -E '127\.0\.0\.1:8102|0\.0\.0\.0:8102|\[::\]:8102'; then
  echo "PORT 8102 IS IN USE - STOP"
else
  echo "PORT 8102 IS FREE"
fi

echo "===== CADDY RUNTIME ====="
if systemctl is-active --quiet caddy; then
  echo "CADDY RUNS AS A HOST SERVICE"
  sudo grep -nE 'masari-accounts|reverse_proxy|import ' /etc/caddy/Caddyfile 2>/dev/null || true
else
  docker ps --format '{{.Names}} {{.Ports}}' | grep -i caddy || true
fi

echo "===== STAGING DNS ====="
getent ahostsv4 masari-staging-accounts.edubridge.win || true

echo "===== EXISTING STAGING SECRET METADATA ====="
for F in \
  /home/ubuntu/masari-pr224-staging/server/ai-proxy/private/staging/postgres_password \
  /home/ubuntu/masari-pr224-staging/server/ai-proxy/private/staging/conversation_encryption_key; do
  if sudo test -f "$F"; then
    sudo stat -c 'owner=%u:%g mode=%a bytes=%s path=%n' "$F"
  else
    echo "NOT PRESENT: $F"
  fi
done

echo "===== PREFLIGHT COMPLETE ====="
```

Do not remove, rename or reuse the PR #171 staging containers or volumes.
If port 8102 is occupied, stop and choose another verified free loopback port
before changing the Compose override. Do not attach this staging stack to
`ai-proxy_default` or any production network.

### Provision the isolated staging secrets

After reviewing the preflight, clone the exact PR branch into a new directory.
This leaves the existing production source checkout and its local changes
untouched:

```bash
set -euo pipefail
STAGE=/home/ubuntu/masari-pr224-staging

if sudo test -e "$STAGE"; then
  echo "Staging checkout already exists; inspect it before proceeding."
  exit 1
fi

git clone --single-branch --branch feat/unified-account-cloud-sync \
  https://github.com/MohammedEmad333/masari.git "$STAGE"

cd "$STAGE/server/ai-proxy"
sudo install -d -o ubuntu -g ubuntu -m 0700 private/staging

DB_PASSWORD=private/staging/postgres_password
MASTER_KEY=private/staging/conversation_encryption_key

if sudo test -e "$DB_PASSWORD" || sudo test -e "$MASTER_KEY"; then
  echo "A staging secret already exists; refusing to replace it."
  exit 1
fi

umask 077
openssl rand -hex 32 > "$DB_PASSWORD"
openssl rand -out "$MASTER_KEY" 32
sudo chown root:root "$DB_PASSWORD"
sudo chmod 0444 "$DB_PASSWORD"
sudo chown 1001:1001 "$MASTER_KEY"
sudo chmod 0400 "$MASTER_KEY"

test "$(sudo stat -c '%s' "$MASTER_KEY")" = "32"
sudo stat -c 'owner=%u:%g mode=%a bytes=%s path=%n' "$DB_PASSWORD" "$MASTER_KEY"
```

The staging master key is disposable and independent of the production
conversation key. Never copy the production key or production database
password into staging. Do not print either secret. Staging data must be
synthetic and disposable.

Reuse only the existing Google Web Client ID, not a production database
credential. Obtain its value from the currently running Accounts container
without displaying it:

```bash
GOOGLE_CLIENT_ID="$(docker inspect masari-accounts-api \
  --format '{{range .Config.Env}}{{println .}}{{end}}' \
  | sed -n 's/^MASARI_GOOGLE_OAUTH_CLIENT_ID=//p' | head -n 1)"
test -n "$GOOGLE_CLIENT_ID"
export MASARI_GOOGLE_OAUTH_CLIENT_ID="$GOOGLE_CLIENT_ID"
unset GOOGLE_CLIENT_ID
```

If this returns empty, stop and resolve the staging OAuth configuration
without pasting credentials into chat or GitHub.

### Build and start staging Accounts API

```bash
set -euo pipefail
cd /home/ubuntu/masari-pr224-staging/server/ai-proxy

docker compose -p masari-accounts-pr224-staging \
  -f compose.oracle-accounts-staging.yaml config --quiet

docker compose -p masari-accounts-pr224-staging \
  -f compose.oracle-accounts-staging.yaml build accounts

docker compose -p masari-accounts-pr224-staging \
  -f compose.oracle-accounts-staging.yaml up -d

docker ps --filter name=masari-accounts-pr224-staging \
  --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'

curl --fail --silent --show-error http://127.0.0.1:8102/health
```

Verify the staging container mounts only the two staging secrets and connects
only to its own PostgreSQL container. Confirm the unified table exists in the
staging database. Never run `down -v`, delete the staging volume or point
the staging API at production PostgreSQL.

### HTTPS route for physical devices

The Android app requires HTTPS. Do not expose port 8102 publicly.

- If Caddy runs on the host, add a reviewed site block to the existing
  Caddyfile for `masari-staging-accounts.edubridge.win` with
  `reverse_proxy 127.0.0.1:8102`, validate the full Caddyfile, then reload.
- If Caddy runs in Docker, inspect its actual network and use
  `compose.oracle-accounts-staging-caddy-network.yaml` with the verified
  `CADDY_NETWORK`. Route to `masari-accounts-pr224-staging:8098`.
- Create a DNS-only CNAME for `masari-staging-accounts.edubridge.win`
  pointing to the existing Masari Accounts hostname, or an A record to the
  verified server IP. Do not guess the server IP or overwrite an existing
  DNS record. Confirm DNS and the TLS certificate before building the APK.

Do not change the production Caddy site, production DNS record, port 8101,
production Compose project or production database.

### Build the physical-device staging APK

Pushing changes to `feat/unified-account-cloud-sync` automatically
triggers **Unified backup staging APK (manual)** and uploads a 14-day artifact
configured for `https://masari-staging-accounts.edubridge.win`. The workflow
also supports manual dispatch with an alternate HTTPS staging URL once the
workflow is available on the repository's default branch. Leave the AI proxy
input blank unless a separately isolated staging AI proxy has been deployed.
This deliberately prevents a staging Oracle bearer from being sent to the
production AI endpoint. Do not install or use the APK until the staging HTTPS
endpoint has passed its health check.

The workflow runs formatting, analysis and Flutter tests, builds an APK
signed with the existing upload certificate, verifies its package and
signature, and uploads a 14-day Actions artifact. It does not create a GitHub
Release, publish to Google Play, change the app version or deploy anything.

Because the staging APK retains the official application ID and signing
certificate, it can update a GitHub-release installation while preserving
local app data. If the device was installed from Google Play, Play App Signing
may use a different certificate; use a GitHub-release installation or a
separate test device. Reinstall the official APK after testing to point the
device back to production.

### Rollback

Stop only the PR #224 staging project with `docker compose stop`. Keep its
volume and staging key until test evidence is recorded. Never stop or recreate
the production Accounts API or PostgreSQL containers as part of staging
rollback.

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
