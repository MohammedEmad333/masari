# Release QA: Masari v2.4.5 (build 30)

> Status: release candidate only. Not approved for production and not
> published. This record covers the unified account backup/sync candidate
> prepared in PR #224. Physical-device acceptance remains outstanding.

## Candidate

- Candidate version: `2.4.5+30`.
- Android application ID: `com.mohammedemad333.masari`.
- Source branch: `feat/unified-account-cloud-sync`.
- Pull request: [PR #224](https://github.com/MohammedEmad333/masari/pull/224).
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
- Server-side encryption at rest is not end-to-end encryption; the Accounts
  service can decrypt snapshots.

## Automated verification

The implementation head before the version-only release-preparation commit
was `b6ba023f226d9a07e168916a7ca8168a51b86ab0`. Its exact-commit workflows
passed:

- [Flutter CI](https://github.com/MohammedEmad333/masari/actions/runs/49599792595):
  formatting, analysis, Flutter tests, Android APK smoke build and temporary
  key Google Play AAB smoke build all passed.
- [Masari AI Proxy CI](https://github.com/MohammedEmad333/masari/actions/runs/49599792604):
  verification and PostgreSQL integration passed.

The version-preparation commit changed Flutter version metadata and
release documentation. Its first CI run exposed a stale assertion in
`test/release_signing_config_test.dart` that still expected 2.4.4. The
assertion was updated to require version 2.4.5 and build number 30.

On candidate source commit
`3550ee03ed456d768eb42da5df94135f4bee0124`, formatting, analysis and the
Flutter test suite passed. Its Android APK smoke-build step was cancelled
after a later documentation-only push superseded that PR head; this was a
workflow cancellation, not a reported build failure. The temporary-key AAB
smoke step did not run. AI Proxy verification, PostgreSQL integration,
Compose validation and container smoke build passed on that source commit.

The QA-documentation follow-up then triggered another PR-head workflow.
Use the latest checks displayed on [PR #224](https://github.com/MohammedEmad333/masari/pull/224)
for the current candidate. This QA record is not a release sign-off: the
final PR head must pass Flutter CI, including APK and temporary-key AAB smoke
builds, and AI Proxy CI before the candidate can advance.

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

## Server recovery and rollout gates — pending

- Verify the original 32-byte conversation encryption key and restore-test
  its independent protected recovery copy. Do not generate, replace or rotate
  the key as a shortcut.
- Complete an isolated PostgreSQL backup/restore and rollback drill using
  synthetic data and the matching protected test key. Verify encrypted
  round-trip, wrong-key rejection, account isolation, revision conflicts and
  account deletion.
- The former dedicated PR #171 staging containers and volume were retired.
  Use disposable isolated PostgreSQL instances for restore drills; do not
  attach them to production.
- Inspect the actual production Accounts Compose file and mounts before any
  deployment. Production service changes require separate explicit
  authorization.

## Distribution gates — pending

- Keep PR #224 open as a draft until the release gates are satisfied and the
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
