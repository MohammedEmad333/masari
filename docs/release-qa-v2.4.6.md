# Release QA: Masari v2.4.6 (build 31)

> Status: published on GitHub as [v2.4.6](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.6) on 2026-12-26. Not uploaded
> to Google Play. The owner checked the main changes on one phone. The
> two-device acceptance is still open. See
> [Open after release](#open-after-release).

## Release

- Version: `2.4.6+31`. Android application ID: `com.mohammedemad333.masari`.
- Merged pull request: [PR #238](https://github.com/MohammedEmad333/masari/pull/238).
- Release commit: `d2e18be97853f57280f890e18fd5248fdb993d2f`.
- Previous published release: [v2.4.5](https://github.com/MohammedEmad333/masari/releases/tag/v2.4.5).
- Scope: app pages, task details, assistant display, reminders, Pomodoro and
  the launcher icon. The full list is in the [changelog](../CHANGELOG.md).
- The server code is unchanged since `bce184f`, so this release needs no
  server deployment.

## Automated verification

On the final PR head, `e3e208b814c5f1489cb6f8b1fe0a1873ceb2ec3a`:

- The [signed QA run](https://github.com/MohammedEmad333/masari/actions/runs/51892335491) passed.
- [Flutter CI](https://github.com/MohammedEmad333/masari/actions/runs/51892341792) passed.

On the release commit in `main`, [Flutter CI](https://github.com/MohammedEmad333/masari/actions/runs/51896366762)
and the [signed APK publisher](https://github.com/MohammedEmad333/masari/actions/runs/51897546900) passed.

Changed pages were also rendered with sample data in English, Arabic and dark
mode, and most of them at 1.6x text on a small screen.

## Owner-reported device results: 2026-12-26

One Android phone. The owner reported that these worked:

- The launcher icon no longer shows a white line.
- **Open in Moodle** in task details.
- The Pomodoro alert with the screen off.

Account sync and the assistant were reported working on v2.4.5 earlier the
same day, after the server update. They were not separately reported on
v2.4.6.

## Published APK

- `masari-v2.4.6.apk`, SHA-256
  `58182a73c413823afc0a5365a607dfe3bcdb730fd4274964ffee5f8869fe121b`. A download
  from the release page matched its checksum file.

## Open after release

- Complete the [two-device acceptance](release-qa-v2.4.5.md#physical-device-acceptance)
  with this release and record the results here.
- Google Play AAB generation is a separate manual workflow. Use Internal
  Testing first.
