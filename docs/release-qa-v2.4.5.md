# Release QA: Masari v2.4.5 (build 30)

> Status: published on GitHub as [v2.4.5](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.5) on 2026-12-25. Not uploaded
> to Google Play by this release. Superseded by [v2.4.6](release-qa-v2.4.6.md).
> The servers were updated on 2026-12-26. The two-device acceptance is open. See
> [Open after release](#open-after-release).

## Candidate

- Candidate version: `2.4.5+30`.
- Android application ID: `com.mohammedemad333.masari`.
- Source branch: `rc/masari-2.4.5-combined`.
- Merged pull request: [PR #234](https://github.com/MohammedEmad333/masari/pull/234). It supersedes PR #224
  (`feat/unified-account-cloud-sync`), which was closed without merging.
- Release commit: `118856e1500b64711d17154c1c841892c932c41b`.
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

The final PR head was `3b5a4c75714e78ea69f550ef1a6e98599669a2fa`, which includes
`main` through PR #235. On that commit:

- The [signed QA run](https://github.com/MohammedEmad333/masari/actions/runs/51825853280)
  passed formatting, analysis, Flutter tests and the signed APK build.
- [Flutter CI](https://github.com/MohammedEmad333/masari/actions/runs/51825862553)
  passed, including APK and temporary-key AAB smoke builds.
- [Masari AI Proxy CI](https://github.com/MohammedEmad333/masari/actions/runs/51825862726)
  passed, including PostgreSQL integration.

On the release commit in `main`, [Flutter CI](https://github.com/MohammedEmad333/masari/actions/runs/51851014936),
[AI Proxy CI](https://github.com/MohammedEmad333/masari/actions/runs/51851014933) and the
[signed APK publisher](https://github.com/MohammedEmad333/masari/actions/runs/51851906690) passed.

## Server update: 2026-12-26

The owner deployed the Accounts API and the AI proxy from `bce184f`, the
commit in `main` after PR #237. From the output the owner shared:

- Both containers reported healthy.
- The `write_ids` column needed for full restore detection exists.
- Public health returned HTTP 200 for both. An unauthenticated unified-backup
  request returned HTTP 401.
- The AI proxy reported Groq as enabled.

The owner then reported that account sync and the assistant worked in v2.4.5
on one phone. The backup and rollback-image steps were reported done, but
their output was not reviewed.

## Physical-device acceptance

Status: open. Only sync and an assistant question on one phone were reported.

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

## Published APK

- [Release v2.4.5](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.5), published 2026-12-25 21:46 UTC from the release
  commit above.
- `masari-v2.4.5.apk`, SHA-256
  `c962cdf034fb1561a841cce123f0fd49d7e73d373cb035260f4a515a57ff1230`. A download
  from the release page matched its checksum file.
- The publisher checked the official signing certificate before building.

Use the [v2.4.6 APK](release-qa-v2.4.6.md#published-apk) for further testing.

## Open after release

- Done on 2026-12-26: the [server update](#server-update-2026-12-26).
- Complete the physical-device acceptance above with the latest release and
  record the results in [its QA record](release-qa-v2.4.6.md). Fixes need a new version, because the publisher does not replace a release.
- Google Play AAB generation is a separate manually dispatched workflow and
  does not upload to Play Console. Use Internal Testing first.
