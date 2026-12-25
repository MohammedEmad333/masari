# Release QA: Masari v2.4.5 (build 30)

> Status: release candidate only. Not approved for production and not
> published. This record covers the unified account backup/sync candidate
> prepared in PR #234. Physical-device acceptance remains outstanding.

## Candidate

- Candidate version: `2.4.5+30`.
- Android application ID: `com.mohammedemad333.masari`.
- Source branch: `rc/masari-2.4.5-combined`.
- Pull request: [PR #234](https://github.com/MohammedEmad333/masari/pull/234). It supersedes PR #224
  (`feat/unified-account-cloud-sync`), which was closed without merging.
- Previous published release: [v2.4.4](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.4).
- The Flutter Gradle configuration reads `versionCode` and `versionName`
  from the Flutter project version; no separate Android version constant is
  maintained.

## Candidate scope

- Add one revisioned encrypted account snapshot for supported calendars,
  tasks, plans, group tasks, reminder settings, preferences, Moodle API
  credentials and course metadata after explicit Google sign-in.
- Keep account workspaces isolated, preserve the acknowledged base snapshot
  for offline three-way merge, and condition writes on the last server
  revision.
- Keep binary course files, local file paths, university browser sessions and
  AI conversation archives outside the unified snapshot.
- Preserve the legacy personal and passphrase-encrypted calendar backup
  endpoints for compatible clients.
- Trigger foreground automatic sync from calendar and study-data changes.
- Show Study Assistant history as it loads, protect the current chat on
  account switch and recover queued conversation changes.
- Add on-device dictation to the assistant composer on supported devices.
- Server-side encryption at rest is not end-to-end encryption; the Accounts
  service can decrypt snapshots.

## Automated verification

The combined candidate source is
`2ba0265f846af637a9bbcc12b6f1b170f3714a9f`, which includes `main` through PR #233
(`flutter_local_notifications` 23.2.0). On that commit:

- The [signed QA run](https://github.com/MohammedEmad333/masari/actions/runs/51462038322)
  passed formatting, analysis, Flutter tests and the signed APK build.
- [Flutter CI](https://github.com/MohammedEmad333/masari/actions/runs/51462018092)
  passed, including APK and temporary-key AAB smoke builds.
- [Masari AI Proxy CI](https://github.com/MohammedEmad333/masari/actions/runs/51462018204)
  passed, including PostgreSQL integration.

Use the latest checks displayed on [PR #234](https://github.com/MohammedEmad333/masari/pull/234)
for the current head. This QA record is not a release sign-off: the final PR
head must pass Flutter CI and AI Proxy CI before the candidate can advance.

## Physical-device acceptance — pending

Use two physical Android devices and disposable Google accounts with
synthetic Moodle data. Record actual results; do not mark these items passed
from source inspection alone.

1. Sign in explicitly on device 1; verify initial unified sync without a
   backup-passphrase prompt.
2. Sign in to the same account on a clean device 2; verify calendars, study
   records, preferences, credentials and course metadata restore.
3. Verify course file bytes and paths remain local; a device without the
   original file shows an unavailable-file state.
4. Edit independent records offline on both devices, then reconnect. Verify
   revision conflicts re-read and merge, concurrent edits converge, and
   deleted records do not reappear.
5. Switch between disposable accounts A and B; verify workspace, calendar
   secrets, Moodle API credentials, tasks, reminders and course metadata do
   not cross account boundaries.
6. Verify restored reminders, Arabic/English preferences, background retry,
   expired-session behavior and local-first use after sign-out.
7. Verify AI conversation history remains in its separate encrypted store.
8. Confirm compatible older clients can still use the legacy backup
   endpoints and that the protected legacy calendar archive is not modified
   by unified sync.
9. Use a large supported synthetic snapshot to record upload/restore time
   and responsiveness. Interrupt an in-flight sync and restart the app;
   confirm retry works and the two devices converge after concurrent edits.
10. Test dictation in Arabic and English on a supported device: words appear
    after the current draft, Send stays disabled while listening, and Cancel
    keeps the draft unchanged. Also deny the microphone permission and try an
    unsupported device if one is available.
11. Confirm scheduled reminders fire on time, including after a reboot, with
    `flutter_local_notifications` 23.2.0.

## Server recovery and rollout gates

The December 17–18 operator record says the conversation and unified-backup
schema and Accounts API rollout are complete. The protected master-key
recovery copy passed a byte-for-byte check before rollout, and the production
PostgreSQL archive passed integrity validation. Archive validation is not an
isolated restore or rollback drill. Health returned HTTP 200 and unauthenticated
conversation and unified-backup requests returned HTTP 401. Those checks do
not establish signed-in or cross-device behavior. Keep the exact host paths,
secret-manager references, image identifiers and archive locators in the
private operations record. See the [handoff](HANDOFF_UNIFIED_BACKUP_PRODUCTION.md).

The dedicated staging environment was retired. Use synthetic data and a
separate disposable PostgreSQL instance with a test key for any further
drill. Never restore over production.

### Local restore and rollback drill — 2026-12-24

Run on a developer machine with container images built from this branch and
from `cd3abe7` (the rollback reference in the repository template),
PostgreSQL 17, synthetic data and a disposable key, on a network without
internet access.

- **Restore passed.** A custom-format dump restored into a second instance
  with all 13 tables identical. Unified snapshots and conversations decrypted
  with a copy of the key. A wrong key and another account's ciphertext were
  rejected.
- **Large snapshot passed on the server.** A 3.97 MiB snapshot was saved and
  restored, and an oversized one was rejected. Phone performance is untested.
- **Rollback and roll-forward passed.** The older server ran on the newer
  schema. Sessions, legacy backups and unified ciphertext were preserved, and
  unified writes resumed after rolling forward.
- **Found and fixed:** deleting an account while the older server was active
  left its encrypted unified backup behind. Commit `5eab875` clears data left
  for deleted accounts at startup and hourly. The rows remain until the newer
  server runs again.
- **Found and fixed:** after an older backup was restored, a device could
  treat missing items as deletions. A test reproduced the loss without the
  fix. Commit `d37b2b0` adds
  [restore detection](UNIFIED_BACKUP.md#restoring-an-older-server-backup).
  The repeated drill upgraded a server with existing unified backups and
  detected a lost write after the server had passed its revision.
- **Found and fixed afterwards:** when merging with a restored copy, settings
  at their default, cleared fields and a disconnected Moodle account went back
  to the older server values. The device now wins. Tests cover the merge and
  the sync.
- **Known limit:** accounts created after the backup need the
  [carry-over step](../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md#carry-accounts-over-a-restore).

Not covered: the production host, key, backup archive, active Compose
definition or retained rollback image.

## Signed Android QA APK — available as of 2026-12-24

The [signed QA run](https://github.com/MohammedEmad333/masari/actions/runs/51462038322)
passed at `2ba0265f846af637a9bbcc12b6f1b170f3714a9f`. The artifact is
`masari-oracle-accounts-ai-test-apk`, listed to expire at **2027-01-06 23:26 UTC**.
It is outdated: the app's restore merge changed after that commit. Build a new
QA APK before device acceptance. The earlier PR #224 APK does not contain the combined code. This APK
is only for QA; it is not a published GitHub release or Play upload.

## Distribution gates — pending

- Deploy the deleted-account cleanup and write IDs to the production Accounts
  API with separate authorization, before the app is released.
- Keep PR #234 open as a draft until the release gates are satisfied and the
  owner explicitly approves the final PR state.
- Verify formatting, analysis, tests, APK/AAB smoke builds and AI Proxy
  PostgreSQL CI on the final candidate source commit.
- The official GitHub APK publisher runs only after successful Flutter CI on
  `main`; merging this version to `main` can therefore trigger automatic
  signed APK publication. Do not merge or publish as part of preparation.
- Google Play AAB generation is a separate manually dispatched workflow and
  does not upload to Play Console. Use Internal Testing first after approval.
- Do not claim a public v2.4.5 release until the exact main commit, official
  signing certificate, APK, checksum and release page have been verified.
