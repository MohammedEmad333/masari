# Masari unified backup and production handoff

Updated 2026-12-26. The unified backup work shipped in v2.4.5
([PR #234](https://github.com/MohammedEmad333/masari/pull/234)). The latest app
release is [v2.4.6](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.6),
which needs no server change. Neither was uploaded to Play. The servers were
updated on 2026-12-26. The two-device acceptance below is still open.

Use this handoff to finish the rollout. It does not authorize a deploy. Exact server paths, recovery references, image details and backup
locators belong in the private operations record, not GitHub or chat. Ask the
operator to verify those references before any approved production work.

## Use the published APK

- Test with the APK from the [v2.4.6 release](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.6). Earlier QA artifacts
  are outdated.
- Install on clean or spare Android hardware. Do not overwrite an existing
  Play installation: Play's app-signing certificate may differ from the
  upload certificate used for the GitHub APK.

## What the operator reported complete

- The December 17–18 rollout added the conversation and unified-backup
  schema and deployed the Accounts API with the master key mounted read-only.
  PostgreSQL and the AI proxy were not restarted. The dedicated staging setup
  was retired; there is no shared staging service.
- On December 26 the Accounts API and the AI proxy were updated to `bce184f`.
  See the [recorded result](release-qa-v2.4.5.md#server-update-2026-12-26).
- The previously expected key was not recovered, and the pre-rollout
  inspection did not find deployed conversation tables. The newly provisioned
  key's independent protected recovery copy passed a byte-for-byte check.
  Do not replace or rotate it. PostgreSQL dumps do not contain the key.
- The production PostgreSQL archive passed an integrity check. That is not
  evidence of a full isolated database restore or rollout rollback. The
  prior Compose definition and rollback image were retained. Do not assume
  the repository template or prior definition is active. Verify current
  state with the operator and preserve any local checkout changes.
- Local and public health returned HTTP 200; unauthenticated conversation
  and unified-backup endpoints returned HTTP 401. This is not signed-in
  acceptance. The reverse-proxy trust boundary and forwarded-header behavior
  were not verified; do not enable trusted-proxy mode based on these results.

Unified snapshots use server-side encryption at rest, not end-to-end
encryption. AI conversations use a separate encrypted store. See the
[unified-backup guide](UNIFIED_BACKUP.md) and
[Oracle rollout runbook](../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md).

## Still required

1. On two physical Android devices, test explicit Google sign-in, automatic
   initial backup, clean-install restore, account isolation, offline changes,
   concurrent edits, deletion tombstones, large snapshots and interruption
   recovery. Use approved disposable accounts and synthetic data. Include
   English/Arabic and reminders, legacy backup compatibility, and separate
   AI conversation history. Record results against the
   [acceptance list](release-qa-v2.4.5.md#physical-device-acceptance).
2. Before any later server deployment, get separate authorization and confirm
   that the retained rollback images match the versions they replace. The
   isolated [restore and rollback drill](release-qa-v2.4.5.md#local-restore-and-rollback-drill--2026-12-24)
   used synthetic data. Do not restore over production, rerun the live
   migration or inspect real user content.
3. Keep ADR 0005 proposed until acceptance is complete. Play AAB generation is
   separate, manual and does not upload automatically.
