# Masari Oracle AI proxy: safe deployment runbook

This runbook applies only to the dedicated Masari services in
`MohammedEmad333/masari`. Do not run its commands against EduBridge databases
or unrelated containers.

The repository records the production topology as:

- AI proxy: `masari-ai-proxy`, localhost port 8097, public endpoint
  `https://ai.edubridge.win`.
- Accounts API: `masari-accounts-api`, localhost port 8101, public endpoint
  `https://masari-accounts.edubridge.win`.
- PostgreSQL: `masari-postgres`, private Compose network only.
- AI and Accounts share the same Masari PostgreSQL database.
- The production Accounts Compose project is separate from the AI/PostgreSQL
  Compose project and joins the existing `ai-proxy_default` network.

The canonical source templates are
`compose.oracle.yaml`, `compose.oracle-postgres.yaml` and
`compose.oracle-accounts-production.yaml`. The production Accounts template
expects the existing `ai-proxy_default` network and protected secret files.
Treat image tags and paths as deployment-specific evidence, not values to
blindly copy into a new host.

## Read-only discovery

Run from any directory on the Oracle host:

```bash
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
docker inspect masari-ai-proxy \
  --format 'workdir={{index .Config.Labels "com.docker.compose.project.working_dir"}} config={{index .Config.Labels "com.docker.compose.project.config_files"}} service={{index .Config.Labels "com.docker.compose.service"}}'
docker inspect masari-accounts-api \
  --format 'workdir={{index .Config.Labels "com.docker.compose.project.working_dir"}} config={{index .Config.Labels "com.docker.compose.project.config_files"}} service={{index .Config.Labels "com.docker.compose.service"}}'
docker inspect masari-postgres \
  --format 'mounts={{json .Mounts}}'
```

If a container name or label differs, use the actual name reported by
`docker ps`. If Compose labels are absent, inspect the deployment manually.
Do not guess a directory or Compose file.

## Verify the source checkout before any pull

```bash
cd '/PATH/REPORTED/BY/COMPOSE/WORKDIR'
pwd
git remote -v
git status --short
git rev-parse --show-toplevel
git rev-parse --short HEAD
```

The source remote must be `MohammedEmad333/masari` or an explicitly
documented deployment mirror. If the Compose working directory is outside
the Git checkout, identify the source path from the Compose build context.
Stop if the path, remote, uncommitted changes or database volume are
unexpected.

## Pre-deployment safety

1. Confirm the intended commit and review its diff.
2. Confirm the AI and Accounts services use the same existing Masari
   PostgreSQL database.
3. Confirm protected TokenRouter, PostgreSQL and Google OAuth configuration
   files/variables exist without printing their contents.
4. Take a custom-format PostgreSQL backup, verify its SHA-256 and inspect it
   with `pg_restore --list`.
5. For schema-impacting changes, restore the backup into an isolated
   temporary PostgreSQL instance and validate it before production rollout.
6. Record the current image tags, Compose files, container names and volume.

## Deploy only the intended service

From the verified Masari source checkout:

```bash
git fetch origin main
git status --short
git pull --ff-only origin main
git rev-parse --short HEAD
```

From the verified Compose directory, use the exact discovered Compose paths.
Validate the configuration before applying it. Recreate only the service
whose source changed; do not rebuild unrelated services.

After deployment, inspect container status and sanitized logs. Verify the
running image/revision, not just the HTTP health endpoint. A successful
`/health` response proves process health only.

## Reverse-proxy rate-limit identity

The production Compose configuration sets `MASARI_TRUST_PROXY=true`.
This is safe only while the Accounts API and AI proxy remain bound to
localhost and public traffic reaches them through the trusted Caddy proxy.
Caddy must overwrite/append the `X-Forwarded-For` header; the Node services
use the rightmost valid address in that header. Do not publish the Node
container ports on a public interface, and do not enable proxy trust if a
client can bypass Caddy. If the topology changes, disable proxy trust until
the trusted proxy chain is re-reviewed.

Google OIDC sign-in now has a bounded per-client limit plus a separate
per-verified-Google-subject limit. Invalid bearer tokens cannot consume a
single shared global sign-in bucket and lock out all users.

## Functional checks

- Unauthenticated `/v1/assistant/ask` and account-protected endpoints reject
  requests with HTTP 401.
- Google OIDC sign-in issues an Oracle session.
- Session expiry, revocation and account deletion behave as expected.
- AI requests use the Oracle session and PostgreSQL quota backend.
- Account backup ownership, revision conflicts and restore behavior are
  verified with disposable accounts.
- Encrypted calendar backup round-trips across two test devices.
- Check service logs for errors without exposing credentials or user data.

## Rollback and data safety

Keep the prior application image tags and Compose files until the new services
pass health, authentication, backup and AI checks. Roll back application
containers without recreating the PostgreSQL volume.

**Never** run `docker compose down -v`, `docker volume rm`,
`docker volume prune` or `docker system prune` during routine deployment.
Do not delete or recreate the production PostgreSQL volume. Keep an
independently stored backup outside the VM.

## Secret handling

Never share bearer tokens, Google ID tokens, database passwords, calendar
URLs, provider keys or service-account material in chat, shell history,
screenshots, GitHub issues or logs.
