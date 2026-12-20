# Masari Oracle production deployment

Masari production uses one dedicated PostgreSQL 17 database for Oracle
accounts, opaque sessions, personal backups, encrypted calendar backups,
and AI quotas. The Android application and both server services use Google
OIDC plus short-lived Oracle bearer sessions. Firebase Authentication,
Firebase App Check, Firestore and Firebase Admin are not runtime dependencies.

## Live production topology

| Purpose | Container | Image | Host binding |
|---|---|---|---|
| AI proxy | `masari-ai-proxy` | `masari-ai-proxy:oracle-e5e57de` | `127.0.0.1:8097 -> 8096` |
| Accounts API | `masari-accounts-api` | `masari-accounts:refresh-cd3abe7238f9` | `127.0.0.1:8101 -> 8098` |
| PostgreSQL | `masari-postgres` | `postgres:17-alpine` | private Compose network only |

The production Compose project for AI and PostgreSQL is `ai-proxy`.
The Accounts API is maintained as a separate Compose project named
`masari-accounts-production`, attached to the external network
`ai-proxy_default`. Caddy routes
`ai.edubridge.win` to localhost port 8097 and
`masari-accounts.edubridge.win` to localhost port 8101.

The existing production PostgreSQL volume is
`ai-proxy_masari-ai-pgdata`. Do not rename, remove, recreate empty, or
prune this volume during application deployments. PostgreSQL's internal
service alias remains `masari-ai-postgres` for backwards-compatible DNS
resolution, even though its container name is `masari-postgres`.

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

On 2026-12-09 UTC, the operator reported successful synchronization of
the canonical `compose.yaml` with the running Accounts candidate. The
original Compose definition was retained separately. No containers were
recreated, and all three services were reported healthy. Before future
Compose operations, re-verify the canonical configuration, running image
and rollback artifacts. Keep the additive database schema.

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

Run the following **once**, from the server directory that contains the
`private/` directory. This creates a temporary file on the same filesystem
and uses an atomic hard link that refuses to replace an existing destination:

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
makes encrypted conversation titles and messages unreadable. Never store it
in PostgreSQL, Git, logs or database backups. Do not recreate or rotate it
when replacing the Accounts container.

Production deployment is blocked until the existing key is verified or
provisioned once, and its independent recovery copy has been restore-tested.

## Staging topology

Staging is isolated from production:

- Accounts: `masari-accounts-staging`
- PostgreSQL: `masari-postgres-staging`
- Compose project: `masari-accounts-pr171`
- PostgreSQL volume: `masari-accounts-pr171_stage_pgdata`
- Accounts host binding: `127.0.0.1:8099 -> 8098`

Never connect staging to the production volume or production credentials.

## Private runtime files

The server directory requires protected files:

- `private/tokenrouter_api_key`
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

Do not paste the OAuth value into logs or chat. The actual production
deployment may be managed from the existing
`~/masari-accounts-production/compose.yaml`; keep that file synchronized
with this canonical template.

## Optional Groq primary

Leave the override out of the active Compose config unless you intend to set
up and test Groq as primary. The default TokenRouter-only deployment needs no
Groq key. The notice-gated build adds one small Accounts table with the
acknowledged notice revision keyed by the existing account. Deploy the updated
Accounts service before the notice-aware app, and keep Groq disabled until all
rollout checks pass.

1. Start outside production with an isolated proxy and synthetic prompts. Use
   a dedicated [Groq project](https://console.groq.com/docs/projects) and key
   in a Groq organization on the **Free** plan. Verify the plan in Billing
   before use. Do not attach a payment method, upgrade, or reuse a paid
   organization's key. The proxy cannot determine a key's billing plan. A
   A Groq Free-plan rate limit (429) causes one TokenRouter attempt within the
   same deadline. An exhausted TokenRouter limit does not trigger another call.
   TokenRouter calls pin the exact [Free Self-hosted Inference model](https://www.tokenrouter.com/models/deepseek/deepseek-v4.1-flash-1214-free/),
   `deepseek/deepseek-v4.1-flash-1214-free`, for both fallback and
   TokenRouter-only traffic. Do not strip `-free` or substitute the priced
   `openai/gpt-oss-120b`. The free pool has limited availability. Before
   routing traffic, confirm the exact model is still listed at zero cost
   and the actual TokenRouter key/account cannot be billed or roll over
   to a paid route if free capacity is exhausted. A spending limit,
   promotional credits, or a past $0 usage record alone does not verify
   this. Do not use an unverified key for either path. Check the actual Groq
   project's requests and tokens per minute/day in the
   [Groq Limits page](https://console.groq.com/settings/limits). The
   [published defaults](https://console.groq.com/docs/rate-limits) can change.
   Include long chat histories in capacity checks; the token cap can be hit
   before the request cap. Do not enable with a paid or billable fallback.
2. Before sending real user text, enable [Zero Data Retention](https://console.groq.com/docs/your-data)
   for inference on the organization that owns the key and verify that it is
   on in Data Controls. Verify the approved separate privacy notice is
   reachable, and the app obtains acknowledgement of its current generic
   external-AI disclosure before sending. Do not enable the original ungated
   #226 image for production traffic. In the notice-gated build, only an
   eligible app request with a matching account acknowledgment can reach Groq.
   Withhold production enablement until these checks and the separate
   production approval are complete.
3. Provision `private/groq_api_key` through your approved secret workflow.
   Restrict it to the owner or service identity (for a same-UID bind mount,
   mode `0600`) and make sure the container UID can read it. Do not put the
   value in `.env`, shell history, chat, Git, or logs. The optional override
   mounts the file read-only and refuses to create a missing host file.
4. Keep the active project's name, base config, overlays and volume unchanged.
   Append `-f compose.oracle-groq.yaml` (adjust the path for the layout); the
   example below applies only to the canonical localhost deployment. In
   isolated QA use its own project, port, database, key and actual Compose
   files, never the production values. Validate with `config --quiet` first:

   ```bash
   MASARI_GROQ_PRIMARY_ENABLED=true docker compose -p ai-proxy \
     -f compose.oracle.yaml -f compose.oracle-postgres.yaml \
     -f compose.oracle-groq.yaml config --quiet
   ```

   `GROQ_MODEL` defaults to `openai/gpt-oss-120b` on Groq only;
   leave it at that for the first rollout. The adapter also accepts
   `openai/gpt-oss-20b`, but changing it should be tested separately. Keep the
   enable flag explicit and consistent in the server's deployment config.
5. Only after approval, use that verified Compose configuration to build and
   recreate **only** `masari-ai` (`up -d --no-deps --build masari-ai`). Check
   the startup event `ai_groq_primary_config` reports `enabled`; this only
   validates local config. `/health` only checks the process. Verify an
   approved synthetic authenticated question over the actual QA reverse proxy
   in English and Arabic and check the latency margin against the Android
   30-second timeout. Groq gets up to 8 seconds and TokenRouter up to 15, both
   bounded by the same 23-second budget that starts before validation and
   local quota work. Use the repository's mocked tests for forced primary
   failures and Groq 429; don't break or intentionally rate-limit either live
   provider to test fallback. Once the separate QA TokenRouter key is
   confirmed no-spend, test the exact free model directly by keeping Groq
   off in QA. Check the actual QA responses and zero usage cost before
   proceeding. On a real fallback, content-free `ai_provider_attempt`
   events show which provider succeeded.
6. To return to TokenRouter only, set `MASARI_GROQ_PRIMARY_ENABLED=false` and recreate
   only `masari-ai` with the same verified configs. Keep the verified
   free-only TokenRouter path; restoring an image that selects a priced
   model is not a no-spend rollback. If removing the key file,
   remove the optional override and recreate the proxy before deleting its
   key. Leave PostgreSQL, the Accounts API and their volumes intact.

If paid usage is approved later, configure and verify a
[Groq monthly spend limit](https://console.groq.com/docs/spend-limits) before
upgrading/routing traffic. This is an organization-wide cap on paid plans,
not an API-key cap. Keep Masari in a dedicated billing organization if an
independent monthly cap is needed. A timed-out Groq primary call can already
count against its limits. TokenRouter fallback consumes its own quota; confirm
TokenRouter's separate no-spend controls before enabling this mode.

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
- Verify personal backup ownership, revision conflicts, and account deletion.
- Verify encrypted Moodle calendar backup round-trip on two devices.
- Configure provider-side TokenRouter spending limits separately.
- Never expose prompts, bearer tokens, pairing codes, Moodle calendar URLs,
  or personal backup contents in logs.

## Migration status

The deployed production services use Oracle/PostgreSQL and have passed
real-device Google sign-in, two AI questions, personal backup upload/restore,
two-device automatic task/plan sync, and encrypted calendar-link restore.
Database backups have been restored successfully in an isolated test.

This document records the verified deployment state; it does not execute
commands or modify the live server.
