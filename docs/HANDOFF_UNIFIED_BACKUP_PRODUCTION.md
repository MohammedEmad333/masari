# Masari unified backup and production handoff

Updated 2026-12-24. [PR #234](https://github.com/MohammedEmad333/masari/pull/234)
is the draft for Android `2.4.5+30`. It combines the unified backup work from
PR #224 (closed as superseded) with current `main`, conversation recovery
and on-device dictation. It is not merged, tagged, published or
uploaded to Play. The latest published app remains
[v2.4.4](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.4).

Use this handoff to resume QA. It does not authorize a deploy, merge or
release. Exact server paths, recovery references, image details and backup
locators belong in the private operations record, not GitHub or chat. Ask the
operator to verify those references before any approved production work.

## Use the existing signed QA APK

- The [signed QA run](https://github.com/MohammedEmad333/masari/actions/runs/51462038322)
  passed for `2ba0265f846af637a9bbcc12b6f1b170f3714a9f`.
  Download `masari-oracle-accounts-ai-test-apk` (listed expiry:
  **2027-01-06 23:26 UTC**). It is for QA, not distribution.
- Do not use the earlier APK from PR #224. It predates the combined code.
- Before testing, compare the live PR head with the commit above. The APK
  stays valid if only documentation or `server/` changed. If the artifact is unavailable or
  other files changed, run the manual
  [Google Oracle test APK workflow](https://github.com/MohammedEmad333/masari/actions/workflows/google-oracle-test-apk.yml)
  on the reviewed branch and verify the new result.
- Install on clean or spare Android hardware. Do not overwrite an existing
  Play installation: Play's app-signing certificate may differ from the
  upload certificate used for the QA build.

## What the operator reported complete

- The December 17–18 rollout added the conversation and unified-backup
  schema and deployed the Accounts API with the master key mounted read-only.
  PostgreSQL and the AI proxy were not restarted. The dedicated staging setup
  was retired; there is no shared staging service.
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

## Still required before release

1. On two physical Android devices, test explicit Google sign-in, automatic
   initial backup, clean-install restore, account isolation, offline changes,
   concurrent edits, deletion tombstones, large snapshots and interruption
   recovery. Use approved disposable accounts and synthetic data. Include
   English/Arabic and reminders, legacy backup compatibility, and separate
   AI conversation history. Record results against the
   [v2.4.5 QA checklist](release-qa-v2.4.5.md).
2. With separate authorization, deploy the updated Accounts API before the app
   release. It adds deleted-account cleanup and
   [restore detection](UNIFIED_BACKUP.md#restoring-an-older-server-backup).
   The isolated [restore and rollback drill](release-qa-v2.4.5.md#local-restore-and-rollback-drill--2026-12-24)
   ran on 2026-12-24 with synthetic data. Confirm that the retained production
   rollback image matches the tested version. Do not restore over production,
   rerun the live migration or inspect real user content.
3. Keep ADR 0005 proposed and the PR in draft until acceptance is complete.
   Recheck CI on the final head and obtain explicit merge approval. A green
   merge to `main` can trigger automatic publication of a signed GitHub APK.
   Play AAB generation is separate, manual and does not upload automatically.
