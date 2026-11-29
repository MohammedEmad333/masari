# Contributing to Masari

Thanks for helping improve Masari.

## Before you start

- Search existing issues and pull requests before opening a duplicate.
- Keep changes focused and reviewable.
- Never commit private Moodle calendar URLs, tokens, credentials, signing keys, provider API keys or generated secrets.
- For security-sensitive reports, follow [SECURITY.md](SECURITY.md) instead of opening a public issue.
- Read the [documentation index](docs/README.md) before changing architecture, deployment or release documentation.

## Development setup

The CI-pinned toolchain is Flutter 3.47.6 with Java 17. Use Dart 3.10 or newer.

```bash
flutter pub get
flutter run
```

For the AI proxy, use Node.js 22 or newer:

```bash
cd server/ai-proxy
npm test
```

## Required Flutter checks

Before opening a pull request, run:

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

GitHub Actions repeats these checks and builds non-distributable Android smoke artifacts for application/dependency changes. Do not publish or distribute a CI smoke APK/AAB.

## Pull requests

A good pull request should:

- explain the problem and the chosen solution;
- include tests for parser, state, storage, authentication or scheduling behavior when practical;
- avoid unrelated refactors;
- update documentation when behavior or operational procedures change;
- update `CHANGELOG.md` when the change belongs in user-facing release notes;
- preserve Arabic/English behavior and RTL layout where applicable;
- state which checks were run and distinguish automated checks from physical-device verification.

## Sensitive data and persistence

Do not use real Moodle URLs, user tokens, account data or production backups in tests, screenshots or fixtures. Use synthetic fixtures. Changes to secure storage, local persistence, Oracle sessions, backups or account deletion require explicit migration and rollback analysis.

## Calendar and notification changes

Changes to iCalendar parsing, timezone handling, background synchronization or notification scheduling can affect reminder correctness. Add regression tests for relevant edge cases and describe any Android-version/OEM limitations.

## AI assistant changes

The assistant is text-only and sends a request only after an explicit user action. Keep the Oracle session requirement, prompt screening and PostgreSQL quota enforcement. Do not give the model access to local tasks, Moodle credentials, calendar links or backup contents.

## Commit style

Prefer concise conventional-style subjects, for example:

- `feat: add deadline filter`
- `fix: handle folded ICS property`
- `docs: clarify Oracle backup behavior`
- `test: cover date-only event`
- `ci: update Flutter workflow`

## Release changes

The release workflow reads the version from `pubspec.yaml` and the matching section from `CHANGELOG.md`. Update both together. Official GitHub releases use the established signing configuration; never add signing material to the repository.
