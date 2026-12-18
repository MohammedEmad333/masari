# Masari Unified Backup & Production Rollout Handoff

- **Updated:** 2026-12-18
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
| Latest PR head | `e4bfaa6830503e7cb87bc0849300c561fbb7480d` |
| Latest application/code-bearing head | `c9317564b17d931945cec15c90e4d185fdfa2c2e` |
| Production image build source | `07655fed098cfb0ba5b17e9b7461472344367f74` |
| Handoff initial commit | `f5bfa424fed57063ba4865515aa3948983fdee26` |
| Latest CI verification commit | `e4bfaa6830503e7cb87bc0849300c561fbb7480d` |
| PR | [#224 — Unified Account Cloud Backup & Sync](https://github.com/MohammedEmad333/masari/pull/224) |
| PR status | Open, Draft, mergeable; not merged |
| PR base | `main` at `5419e6c83b7964755e650245b5fb8847b060a1fe` |
| PR changed files | 46 (after adding the handoff) |
| Latest published release | [v2.4.4](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.4) |

PR #196 remains open/draft. The last filename comparison found **zero overlapping changed paths** between PR #196 and PR #224. Do not merge PR #196 wholesale without separately reviewing the Moodle and `home_shell.dart` changes.

### CI on the exact PR head

The following workflows were verified successful on the latest PR head
`e4bfaa6830503e7cb87bc0849300c561fbb7480d`:

- [Flutter CI — run 50200072962](https://github.com/MohammedEmad333/masari/actions/runs/50200072962): formatting, analysis, Flutter tests, Android APK smoke build and temporary-key Google Play AAB smoke build.
- [Masari AI Proxy CI — run 50200072968](https://github.com/MohammedEmad333/masari/actions/runs/50200072968): JavaScript checks, PostgreSQL integration, Docker Compose validation and container image smoke build.

The current PR head includes documentation updates recording the completed production Accounts API deployment; the application code was already built from the verified PR source commit shown above.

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
- Original live Compose file retained unchanged: `/home/ubuntu/masari-accounts-production/compose.refresh-candidate.yaml`.
- Original Compose rollback copy: `/home/ubuntu/masari-accounts-production/compose.refresh-candidate.yaml.before-pr224-20261217` (operator verified byte-for-byte with `cmp`).
- Active candidate Compose file used for the updated Accounts container: `/home/ubuntu/masari-accounts-production/compose.pr224-07655fed.yaml`.
- Candidate Compose validation passed using the actual Google OAuth client ID copied transiently from the old container; no OAuth value was written to disk or chat.
- Container: `masari-accounts-api`.
- New image: `masari-accounts:pr224-07655fed`.
- New image ID: `sha256:428a5dd3d8286f211c9cc6e6b0826dc92d73bbc3317dddf263fffa1bceab861c`.
- New image was built from isolated Git worktree `/home/ubuntu/masari-pr224-build` at PR commit `07655fed098cfb0ba5b17e9b7461472344367f74`; source checkout local modifications were preserved.
- Old rollback image remains available: `masari-accounts:refresh-cd3abe7238f9`, image ID `sha256:790aa246dad8335adaffd579fbb56ffe3a0e3b81eb24491b9b44b6d644797cb6`.
- Mounts on new container: conversation key -> `/run/secrets/conversation_encryption_key`, read-only; PostgreSQL password -> `/run/secrets/postgres_client_password`, read-only.
- Environment includes `MASARI_CONVERSATION_ENCRYPTION_KEY_FILE=/run/secrets/conversation_encryption_key` and existing Google OAuth client ID.
- Latest operator verification: Accounts API running/healthy, image `pr224-07655fed`, restart count 0; logs show `Masari Oracle accounts listening on 0.0.0.0:8098`.
- PostgreSQL and AI Proxy remained running/healthy with restart count 0. Neither was restarted.
- Local HTTP smoke checks: `GET /health` -> 200; unauthenticated `GET /v1/backups/unified` -> 401; unauthenticated `GET /v1/assistant/conversations` -> 401.
- Public HTTPS smoke checks against `https://masari-accounts.edubridge.win`: `GET /health` -> 200; unauthenticated unified backup -> 401; unauthenticated conversation collection -> 401.
- A read-only search under `/etc/caddy` returned no routing configuration lines. Public HTTPS success proves the route works, but the exact Caddy config file and trusted-proxy forwarding policy have not yet been verified. `MASARI_TRUST_PROXY` was not added to the candidate Compose file; do not enable it until the actual reverse-proxy trust boundary and forwarded-header behavior are inspected.
- The temporary secret-readability test passed for both mounted secrets under UID 1001, with the key verified as exactly 32 bytes.

The active Compose file is now the PR #224 candidate file. Do not edit the old file or canonical template assuming they are active. Keep both rollback artifacts intact.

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

The key is now mounted into the updated Accounts container read-only at
`/run/secrets/conversation_encryption_key`, and the application reads it
through `MASARI_CONVERSATION_ENCRYPTION_KEY_FILE`. The container startup and
health checks passed. Do not regenerate, replace or rotate this key.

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

### Schema migration — completed

The three tables were added after the verified Restic backup:

- `masari_ai_conversations`
- `masari_ai_conversation_messages`
- `masari_account_unified_backups`

Both conversation ordering indexes were verified present:

- `masari_ai_conversations_order_idx`
- `masari_ai_conversation_messages_order_idx`

The Accounts API subsequently started successfully using these tables. Existing `ai_sessions.family_id` and `masari_account_documents.revision` columns were already present and were not altered.

Last observed row counts after the schema change:

| Table | Rows |
| --- | ---: |
| `ai_accounts` | 2 |
| `ai_sessions` | 1 |
| `masari_account_documents` | 2 |
| `masari_session_families` | 3 |

An earlier pre-migration observation showed zero `ai_sessions`; a later observation showed one. The additive DDL does not touch `ai_sessions`; do not infer that the migration created this session. Recheck only if the owner reports an unexpected session.

The initial long SQL command returned an error after its `COMMIT` because shell `echo` commands were accidentally included in the SQL heredoc. Follow-up read-only queries confirmed that all three tables and both indexes exist. Do not rerun the CREATE TABLE migration.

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

This is a PostgreSQL database backup, not a backup of the master key. The key recovery copy is held separately in Bitwarden. A later read-only `restic dump` of this exact snapshot piped to `pg_restore --file=/dev/null` passed archive-integrity validation. Do not run Restic `forget`, `prune`, or destructive restore commands.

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

1. Manually run [Google Oracle test APK](https://github.com/MohammedEmad333/masari/actions/workflows/google-oracle-test-apk.yml) on branch `feat/unified-account-cloud-sync`. Select **Run workflow**. This workflow signs with the configured upload certificate, verifies its fingerprint, and uploads artifact `masari-oracle-accounts-ai-test-apk` for 14 days. It is a test artifact, not a GitHub release or Play upload.
2. Install the test APK on a clean/spare Android device. Do not uninstall or overwrite an existing Play-installed app: the upload certificate may differ from the Play app-signing certificate. Use an already-enrolled Google account; do not share Google tokens or passwords.
3. Test explicit Google sign-in, initial automatic sync, account profile and conversation create/list/append/rename/delete using synthetic content. Verify the unified snapshot appears for that account without exposing plaintext or ciphertext in logs.
4. Use a second physical device with the same enrolled Google account to verify clean-install restore. Then test independent offline edits, reconnect/409 merge, deletion tombstones, account A/B isolation, reminders, Arabic/English preferences, Moodle credential restore with a test endpoint, and legacy backup compatibility.
5. Run database-side read-only checks for the test account's row counts and verify that conversation message ciphertext is not plaintext. Do not inspect or print real user content.
6. Complete an isolated PostgreSQL restore/rollback drill using synthetic data and a disposable test key. Never restore over production.
7. Update `docs/release-qa-v2.4.5.md` with the actual device and restore results. Keep ADR 0005 Proposed until physical-device and restore/rollback acceptance is complete.
8. Keep PR #224 open/draft until the owner explicitly approves merge. Automatic GitHub APK publishing is intentionally enabled and merging to `main` after green CI may publish the official signed APK. Verify the exact main commit, APK checksum and release page.
9. Dispatch the Google Play AAB workflow separately only after approval; it does not upload to Play Console automatically.

## 10. Important links

- [Repository](https://github.com/MohammedEmad333/masari)
- [Main branch](https://github.com/MohammedEmad333/masari/tree/main)
- [PR #224](https://github.com/MohammedEmad333/masari/pull/224)
- [PR #196](https://github.com/MohammedEmad333/masari/pull/196)
- [Flutter CI on PR head](https://github.com/MohammedEmad333/masari/actions/runs/49604792333)
- [AI Proxy CI on PR head](https://github.com/MohammedEmad333/masari/actions/runs/49604792243)
- [Latest published release v2.4.4](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.4)

## 11. Ready-to-use next-conversation prompt

Continue the Masari release/device acceptance from `docs/HANDOFF_UNIFIED_BACKUP_PRODUCTION.md` in `MohammedEmad333/masari`, using only GitHub account `MohammedEmad333`. PR #224 is Open/Draft and not merged; current head is `e4bfaa6830503e7cb87bc0849300c561fbb7480d`. Production Accounts API runs image `masari-accounts:pr224-07655fed`, healthy with zero restarts, and the new 32-byte master key is mounted read-only. PostgreSQL and AI Proxy remain healthy and were not restarted. The three conversation/unified tables and two indexes exist. The Restic PostgreSQL backup snapshot is `faf4c19f974c3c2ac40c47bb967ccb86e42401c467161a7b0cabba9d1e485b8a`; archive integrity passed. The key is in Bitwarden and passed byte-for-byte recovery; never request or expose it. Local and public API checks passed (health 200; unauthenticated unified and conversation endpoints 401). Next, manually run `Google Oracle test APK` workflow on branch `feat/unified-account-cloud-sync`, install its test APK on a clean/spare Android device and perform real Google sign-in and conversation/sync tests. Public endpoint works, but the actual Caddy config/trusted-proxy policy is not yet verified. Do not merge PR #224 or publish a release without separate explicit approval.
