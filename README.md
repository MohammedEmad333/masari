<div align="center">

<img src="android/app/src/main/res/drawable-nodpi/masari_launcher.webp" alt="Masari application icon" width="180" />

# مساري | Masari

**Masari** is a privacy-conscious Flutter companion for Moodle deadlines, local study planning, course materials and reliable reminders.

[![Flutter CI](https://github.com/MohammedEmad333/masari/actions/workflows/flutter-ci.yml/badge.svg)](https://github.com/MohammedEmad333/masari/actions/workflows/flutter-ci.yml)
[![Release](https://github.com/MohammedEmad333/masari/actions/workflows/release.yml/badge.svg)](https://github.com/MohammedEmad333/masari/actions/workflows/release.yml)
[![Latest release](https://img.shields.io/github/v/release/MohammedEmad333/masari?display_name=tag)](https://github.com/MohammedEmad333/masari/releases/latest)
[![Platform](https://img.shields.io/badge/platform-Android-3DDC84)](https://github.com/MohammedEmad333/masari/releases/latest)
[![Flutter](https://img.shields.io/badge/Flutter-3.47.6-02569B?logo=flutter)](https://flutter.dev/)

[**Download latest official APK**](https://github.com/MohammedEmad333/masari/releases/latest) · [**Releases**](https://github.com/MohammedEmad333/masari/releases) · [**Changelog**](CHANGELOG.md)

</div>

---

## Project status

- Candidate source version: **2.4.5+30** in [PR #224](https://github.com/MohammedEmad333/masari/pull/224); it is not yet released. The latest published APK remains **v2.4.4** until an approved main-branch release.
- Official Android application ID: `com.mohammedemad333.masari`.
- The latest official APK is published through GitHub Releases. CI smoke artifacts are not distribution builds.
- The app is local-first. Moodle calendar data, manual tasks, study plans, course materials and reminders remain useful without an account or network connection, subject to the data already cached on the device.

## What Masari does

| Area | Capabilities |
| --- | --- |
| Moodle deadlines | Private iCalendar feed, deadline dashboard, calendar agenda and course grouping |
| Reminders | Local reminders with multiple offsets, stable event IDs and Android scheduling recovery |
| Study organization | Manual tasks, study plans, Pomodoro and local course library |
| Course materials | Chapters, files, links, ZIP import/export and course sharing |
| Offline use | Local task/course data and cached deadlines remain available offline |
| Languages | Arabic and English, including RTL layouts |
| Appearance | System, light and dark themes |
| Study assistant | Optional text-only external AI assistant, sent only after the student explicitly taps Send |

## Account and cloud architecture

Firebase Core, Firebase Authentication, Firebase App Check and Cloud Firestore are not runtime dependencies of the current application. Optional account features use Google OpenID Connect through the Masari Oracle Accounts API. Oracle issues device sessions. Account profiles, credential hashes, unified encrypted account snapshots and AI quotas use the Masari PostgreSQL database. Legacy personal and passphrase-encrypted calendar backup endpoints remain available for compatible older clients.

Google sign-in is explicit and optional: opening Masari and background synchronization never launch Google authentication. Cloud requests can renew the 15-minute access token without opening Google. The session can last up to 30 days without renewal and up to 90 days in total. Local features remain usable offline and after session expiry. The AI proxy accepts Oracle-issued bearer sessions and reserves durable quotas in PostgreSQL before calling an external model provider. The provider receives the submitted question, the response language and a bounded set of recent turns from the current chat for context. When Groq-only routing is enabled and the account has accepted the notice, only Groq receives that text. The assistant is unavailable without an eligible request or when Groq is unavailable. See the separate [Study Assistant Privacy Notice](docs/STUDY_ASSISTANT_PRIVACY.md) for provider routing and how the acknowledgment works. The assistant does not read Moodle calendars, local tasks, notes, tokens or backup contents, and it cannot edit Masari data.

**Legacy backup note:** existing Firestore records are not deleted or automatically migrated. The Firebase-free app cannot read them. If a legacy Firestore backup is still needed, export or restore it with a compatible legacy build before moving to the current app.

## Privacy and security

[Read the Study Assistant Privacy Notice in English or Arabic](docs/STUDY_ASSISTANT_PRIVACY.md).

- The private Moodle iCalendar URL is a secret: it is held in Android secure storage locally and encrypted by the Accounts API when included in a unified cloud snapshot.
- Masari does not ask for a Moodle password.
- [Unified sync](docs/UNIFIED_BACKUP.md) starts on sign-in. The server encrypts calendar links and Moodle API credentials before storage.
- Android Secure Storage holds the session credentials. PostgreSQL stores token hashes and the expiry and revocation state for each device.
- AI requests require an Oracle session. The proxy does not log prompts, bearer tokens or provider response bodies.
- The app screens obvious links and credential-like strings from AI prompts, but users should still avoid submitting personal or confidential information.
- Android backup rules exclude device-bound secure-storage preferences. A new device can restore supported data from a successful unified sync. Local attachments remain on the original device.

See [SECURITY.md](SECURITY.md) and the [documentation index](docs/README.md).

## Install

Download the latest official signed APK from [GitHub Releases](https://github.com/MohammedEmad333/masari/releases/latest). Verify its SHA-256 using the checksum file attached to that release.

**Important package migration:** older test builds used `com.example.moodle_reminder` and/or temporary debug signing. Those installations are separate from the official `com.mohammedemad333.masari` app and cannot be updated in place or transfer private app data automatically. Back up important local data before uninstalling an older installation. For Play-distributed upgrades, use Google Play Internal Testing because Play App Signing may use a different certificate from the upload key.

## Development

### Requirements

- Flutter **3.47.6** (the CI-pinned toolchain)
- Dart **3.10 or newer**
- Java 17 for Android builds
- Node.js 22+ for the AI proxy and Oracle server tests

### Flutter checks

```bash
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

The Flutter CI workflow also builds an Android APK smoke artifact and a temporary-key AAB smoke artifact. Neither CI artifact is an official distributable release.

### AI proxy checks

```bash
# From the repository root
cd server/ai-proxy
npm install --no-audit --no-fund --ignore-scripts --no-package-lock
npm test
```

The server does not track an npm lockfile, so use the same
install command as CI rather than `npm ci`. Without `MASARI_TEST_PG_URL`,
PostgreSQL integration tests are skipped. See the
[fresh-clone checklist](CONTRIBUTING.md#fresh-clone-smoke-checklist) for
local Android and isolated database checks.

## Release process

1. Update `version` in `pubspec.yaml`.
2. Add the corresponding release notes to `CHANGELOG.md`.
3. Review the release and signing configuration.
4. Merge the approved release change to `main`.
5. Verify the official signed GitHub Release APK and its SHA-256 checksum.

Google Play AAB generation is a separate manually dispatched workflow. It creates an artifact and does not automatically upload it to the Play Console. See [Google Play publishing](docs/GOOGLE_PLAY_PUBLISHING.md).

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request. Use the issue templates for public bugs and feature requests. Report security-sensitive findings privately as described in [SECURITY.md](SECURITY.md).

## Project documentation

Start at [docs/README.md](docs/README.md) for the current documentation map, architecture references, deployment runbooks and historical QA records.
