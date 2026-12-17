# Masari Unified Backup & Production Rollout Handoff

- **Updated:** 2026-12-17
- **Purpose:** Resume PR #224 review, production Accounts API rollout, encryption-key recovery, and Masari 2.4.5 release preparation without repeating completed work.
- **Repository:** [MohammedEmad333/masari](https://github.com/MohammedEmad333/masari)
- **GitHub account:** `MohammedEmad333`

> This handoff records verified GitHub state, operator-reported server output, and the exact next steps. It is not authorization to merge, publish, or perform additional production changes beyond the approvals listed below. Never add secret values, Base64 key material, credentials, or private calendar URLs to this file.

## 1. GitHub repository state

| Item | Last verified value |
| --- | --- |
| Default branch | `main` |
| `main` commit | `5419e6c83b7964755e650245b5fb8847b060a1fe` |
| `main` protection | Enabled |
| Feature branch | `feat/unified-account-cloud-sync` |
| Latest branch head before this documentation refresh | `f5bfa424fed57063ba4865515aa3948983fdee26` |
| Latest code-bearing/tested head | `c9317564b17d931945cec15c90e4d185fdfa2c2e` |
| Handoff file initial commit | `f5bfa424fed57063ba4865515aa3948983fdee26` |
| PR | [#224 — Unified Account Cloud Backup & Sync](https://github.com/MohammedEmad333/masari/pull/224) |
| PR status | Open, Draft, mergeable; not merged |
| PR base | `main` at `5419e6c83b7964755e650245b5fb8847b060a1fe` |
| PR changed files | 46 (after adding the handoff) |
| Latest published release | [v2.4.4](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.4) |

PR #196 remains open/draft. The last filename comparison found **zero overlapping changed paths** between PR #196 and PR #224. Do not merge PR #196 wholesale without separately reviewing the Moodle and `home_shell.dart` changes.

### CI on the exact PR head

The following workflows were verified successful on `c9317564b17d931945cec15c90e4d185fdfa2c2e`:

- [Flutter CI — run 49604792333](https://github.com/MohammedEmad333/masari/actions/runs/49604792333): formatting, analysis, 239 Flutter tests, Android APK smoke build, and temporary-key Google Play AAB smoke build.
- [Masari AI Proxy CI — run 49604792243](https://github.com/MohammedEmad333/masari/actions/runs/49604792243): JavaScript checks, PostgreSQL integration, Docker Compose validation and container image smoke build.

These are CI smoke builds, not downloadable production-signed release artifacts and not physical-device acceptance.

## 2. Release candidate

The feature branch contains:

- `pubspec.yaml`: `2.4.5+30`
- `CHANGELOG.md`: v2.4.5 candidate notes
- `docs/release-qa-v2.4.5.md`: candidate QA record
- Updated README and Google Play publishing guidance.

The release candidate is not merged, tagged, published, or uploaded to Google Play. The latest published version remains v2.4.4.

The owner explicitly chose to **keep automatic GitHub APK publishing enabled**. The existing publisher may run after a successful Flutter CI on `main`; merging the candidate can therefore trigger APK publication. Google Play AAB generation is a separate manual workflow and does not upload to Play Console by itself.

The owner approved version preparation and automatic APK publishing behavior, but **has not yet explicitly authorized merging PR #224**. Do not merge or create the v2.4.5 release until the remaining gates and a separate merge approval are satisfied.

## 3. Feature scope already implemented in PR #224

The PR implements a unified, account-owned encrypted snapshot at `/v1/backups/unified`:

- Authenticated GET, PUT and DELETE using the signed-in Oracle account.
- Revision-checked writes and conflict responses.
- AES-256-GCM encryption at rest, with an HKDF-SHA256 purpose-derived key for unified snapshots.
- Encrypted-null deletion marker (tombstone) with a monotonically increasing revision.
- Account-scoped local workspaces, a retained base snapshot, offline three-way merge and account-switch isolation.
- Supported calendars, study tasks/plans, group tasks, reminders, preferences, Moodle Web Services credentials and course metadata.
- Binary course files, local file paths, university browser sessions and AI conversation archives remain outside the unified snapshot.
- Legacy personal and passphrase-encrypted calendar endpoints remain for compatible older clients.
- AI conversations use a separate encrypted store, sharing the 32-byte master key but not the unified snapshot format.

This is **server-side encryption at rest**, not end-to-end encryption: the Accounts API can decrypt snapshots in memory.

A foreground change-notification gap was fixed for calendar, study, reminder and preference mutations. The exact PR head CI above passed after that fix.

## 4. Production server — last operator-reported state

Server: `yalla-server`.

### Running services

The operator's latest cleanup verification reported:

| Container | Status |
| --- | --- |
| `masari-accounts-api` | Up, healthy |
| `masari-postgres` | Up, healthy |
| `masari-ai-proxy` | Up, healthy |
| `masari-refresh-restore-check` | Up |

The old staging containers `masari-accounts-staging` and `masari-postgres-staging`, plus volume `masari-accounts-pr171_stage_pgdata`, were removed. The cleanup command verified production container identities/states and `masari-refresh-restore-check` were unchanged. No replacement Masari staging environment is maintained.

### Actual Accounts production Compose and image

- Compose project: `masari-accounts-production`
- Actual Compose file: `/home/ubuntu/masari-accounts-production/compose.refresh-candidate.yaml`
- Compose file metadata last inspected: owner `1001:1001`, mode `600`
- Container: `masari-accounts-api`
- Image: `masari-accounts:refresh-cd3abe7238f9`
- Image creation time: `2026-12-06T22:24:44Z`
- Existing mount: `/home/ubuntu/masari-ai-source/server/ai-proxy/private/postgres_client_password` -> `/run/secrets/postgres_client_password`, read-only.
- Existing environment: `MASARI_POSTGRES_PASSWORD_FILE`.
- The running container did **not** have the conversation-key mount or `MASARI_CONVERSATION_ENCRYPTION_KEY_FILE`.

Do not assume the canonical Compose template in GitHub is the live file. Inspect and preserve the actual `compose.refresh-candidate.yaml` before editing it.

### Source checkout caution

The last detailed inspection of `/home/ubuntu/masari-ai-source/server/ai-proxy` (reported earlier in this rollout) found local changes to `Dockerfile`, `compose.oracle-postgres.yaml`, and `compose.oracle.yaml`, plus untracked `Dockerfile.before-permission-fix`. It was on local `main`, behind `origin/main` by 7 commits at that inspection. The local Dockerfile had a permission fix (`chmod -R a+rX /app`).

**This is a historical observation, not a fresh status check.** Re-run `git status --short --branch`, `git rev-parse HEAD`, and inspect diffs before any pull, checkout, reset or build. Preserve those local changes; never discard them to make the checkout match GitHub.

## 5. Encryption master key — verified recovery

The old/original key was not found at the previously inspected source or production paths. Restic filename searches for `conversation_encryption_key`, alternate conversation-key names, `masari-ai-source`, `masari-accounts-production`, and `private` returned no matches. The Masari Restic backup script backs up a PostgreSQL dump only, not the application private directory.

Before the new key was generated, a read-only database inspection found no conversation tables. Therefore there was no evidence of deployed conversation records encrypted with the missing old key.

A new production master key was generated on the server:

- Host path: `/home/ubuntu/masari-ai-source/server/ai-proxy/private/conversation_encryption_key`
- Size: 32 bytes
- Owner/mode: `1001:1001`, `0400`
- SHA-256 fingerprint: `a42ab0b61a4c61ea306c9a5646263ea688e97da482ce9b1359a39cde16561073`
- Recovery copy: Bitwarden Secure Note named `Masari Production Encryption Key`.
- Recovery verification: **PASS**. The operator pasted the Base64 value from Bitwarden into a hidden prompt on the server; the recovered 32-byte file matched the original byte-for-byte and produced the same SHA-256 fingerprint.

The Base64 value and actual key bytes are deliberately not recorded here. Never ask the user to paste them into chat, GitHub, shell history, or logs.

The key has **not** been mounted into the Accounts container, and the container has not been restarted or recreated since key creation. The latest handoff/QA documentation commits do not change application code; the most recent code-bearing and CI-tested head remains `c9317564b17d931945cec15c90e4d185fdfa2c2e`. Do not regenerate, replace or rotate this key. The intended container path and environment variable are:

- Read-only mount target: `/run/secrets/conversation_encryption_key`
- Environment: `MASARI_CONVERSATION_ENCRYPTION_KEY_FILE=/run/secrets/conversation_encryption_key`

## 6. Production PostgreSQL schema inspection

A read-only inspection was performed using `docker exec -i masari-postgres psql`.

### Tables already present

- `ai_accounts`
- `ai_google_oidc_accounts`
- `ai_pairing_codes`
- `ai_pairing_rate_limits`
- `ai_sessions`
- `masari_account_documents`
- `masari_account_profiles`
- `masari_refresh_tokens`
- `masari_session_families`

The following columns were confirmed present:

- `ai_sessions.family_id uuid`
- `masari_account_documents.revision bigint`

### Exactly three required tables were missing

- `masari_ai_conversations`
- `masari_ai_conversation_messages`
- `masari_account_unified_backups`

The reviewed PR source defines the conversation tables and their ordering indexes in `CONVERSATION_SCHEMA`, and the unified snapshot table in `UNIFIED_SCHEMA`.

The owner explicitly authorized adding these missing tables and their required indexes **after taking and verifying a fresh PostgreSQL backup**. No schema changes have been executed yet.

The Accounts API startup (`accounts_index.mjs`) applies the schema constants for sessions, device sessions, pairing, Google OIDC, rate limits, account data, conversations and unified backups. Before deploying, inspect the exact DDL and confirm it will only add the approved missing tables/indexes; the existing `family_id` and `revision` columns are already present. Avoid unrelated migrations or destructive operations.

## 7. Fresh production backup — completed and verified

After the schema-change authorization, the operator ran `masari-postgres-r2-backup.service`.

Reported result:

- Service result: `success`
- Exit status: `0`
- Restic snapshot: `faf4c19f974c3c2ac40c47bb967ccb86e42401c467161a7b0cabba9d1e485b8a`
- Snapshot time: `2026-12-17T16:27:48.891693756Z`
- Tags: `masari-production-postgres`, `masari-20261217T162748Z-1693716`
- Snapshot path: `/masari_ai-20261217T162748Z-1693716.dump`
- Backup script completed its archive validation with `pg_restore --file=/dev/null`.
- Final output: `PASS: Backup snapshot verified`.

This is a PostgreSQL database backup, not a backup of the master key. The key recovery copy is held separately in Bitwarden. Do not run Restic `forget`, `prune`, or destructive restore commands.

## 8. Explicit approvals and boundaries

The owner has explicitly approved:

1. Preparing release candidate `2.4.5+30`.
2. Keeping automatic GitHub APK publishing enabled after a successful main-branch CI.
3. Creating a new 32-byte production master key and storing/testing its recovery copy in Bitwarden.
4. Updating the production Accounts API, mounting that key read-only, and recreating the Accounts container as part of the rollout.
5. Adding the three missing PostgreSQL tables and their required indexes, after a verified backup.

The following have **not** been authorized or completed:

- Merging PR #224.
- Publishing or uploading the AAB to Google Play.
- Changing application version beyond `2.4.5+30`.
- Deleting existing production data, changing account records, rotating the master key, or modifying unrelated schemas.
- Restarting PostgreSQL or AI Proxy.
- Running destructive Restic operations.
- Recreating a dedicated staging server.

Keep PR #224 as Draft until the outstanding release and operational gates are satisfied and merge approval is explicitly confirmed.

## 9. Exact next steps

1. Re-verify the active production Compose file, container image, mounts, source checkout Git status and current PostgreSQL health. Preserve the source checkout's historical local modifications.
2. Reconfirm the latest verified Restic snapshot exists and its dump remains listable. Do not restore over production.
3. Review the exact DDL from PR #224 (`CONVERSATION_SCHEMA` and `UNIFIED_SCHEMA`) and prepare a minimal, additive SQL migration for only the three missing tables and required indexes. Apply only after verifying the backup and checking that no concurrent schema change has occurred.
4. Verify the three tables and indexes exist, and confirm all existing account/session/document row counts and key table definitions remain unchanged.
5. Build a uniquely tagged Accounts image from the exact PR #224 head `c9317564b17d931945cec15c90e4d185fdfa2c2e` (or a newer verified PR head if it changes). Do not build from an unverified/stale local checkout.
6. Prepare a minimal diff to the actual production Compose file: change the Accounts image to the new commit-specific image, add `MASARI_CONVERSATION_ENCRYPTION_KEY_FILE`, and mount the existing 32-byte key read-only at `/run/secrets/conversation_encryption_key`. Preserve the existing PostgreSQL password mount, host port, network, resource limits, health check and all unrelated settings.
7. Validate the fully rendered Compose configuration and inspect the new image contents before recreating **only** `masari-accounts-api`. Keep the previous image tag and original Compose file available for rollback.
8. After explicit rollout confirmation, recreate only the Accounts API. Do not restart PostgreSQL or AI Proxy. Verify health, mounts, logs (without secrets), schema and endpoint behavior.
9. Run synthetic account tests for Google sign-in, conversation create/append/rename/delete, unified backup GET/PUT/DELETE, revision conflicts, account isolation, offline retry and tombstone behavior. Do not use real private Moodle URLs or expose credentials in logs.
10. Complete physical two-device Android acceptance. Verify restore after sign-in, offline merge, account switch, deletion propagation, reminders, legacy backup compatibility and independent AI conversation history.
11. Update `docs/release-qa-v2.4.5.md` with actual production/key recovery and test evidence. Keep ADR 0005 Proposed until physical-device and restore/rollback acceptance is complete.
12. Only after the owner explicitly approves merge, merge PR #224. Automatic GitHub APK publication is intentionally enabled. Verify the exact main commit, published APK, checksum and release page. Dispatch the Google Play AAB workflow separately only after approval; it does not upload to Play Console automatically.

## 10. Important links

- [Repository](https://github.com/MohammedEmad333/masari)
- [Main branch](https://github.com/MohammedEmad333/masari/tree/main)
- [PR #224](https://github.com/MohammedEmad333/masari/pull/224)
- [PR #196](https://github.com/MohammedEmad333/masari/pull/196)
- [Flutter CI on PR head](https://github.com/MohammedEmad333/masari/actions/runs/49604792333)
- [AI Proxy CI on PR head](https://github.com/MohammedEmad333/masari/actions/runs/49604792243)
- [Latest published release v2.4.4](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.4)

## 11. Ready-to-use next-conversation prompt

Continue the Masari production rollout from `docs/HANDOFF_UNIFIED_BACKUP_PRODUCTION.md` in the `MohammedEmad333/masari` repository. Use only the connected GitHub account `MohammedEmad333`. PR #224 is still open/draft and not merged. The owner authorized the three missing PostgreSQL tables/indexes after a verified backup, and authorized the Accounts API update with the new read-only-mounted key. The 2026-12-17 Restic PostgreSQL backup snapshot is `faf4c19f974c3c2ac40c47bb967ccb86e42401c467161a7b0cabba9d1e485b8a`. The new 32-byte key exists at the source private path, is stored in Bitwarden and passed a byte-for-byte recovery test; never request or expose its value. Start by re-verifying the live Compose file and source checkout status, then review the minimal additive DDL and proceed one guarded step at a time. Do not merge PR #224 or publish a release without separate explicit approval.
