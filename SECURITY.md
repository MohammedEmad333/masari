# Masari Security Policy

## Supported versions

Security fixes are targeted at the latest published Masari release and the current `main` branch. Older releases may not receive fixes.

| Version | Support |
| --- | --- |
| Latest published release | Security fixes targeted |
| Current `main` | Security fixes targeted |
| Older releases | No guaranteed fixes |

## Reporting a vulnerability

Please do **not** publish sensitive vulnerability details, private Moodle calendar URLs, tokens, credentials, account data, database backups or signing material in a public issue.

Use GitHub's private vulnerability reporting feature for this repository when available. If private reporting is unavailable, contact the repository owner privately and provide only the minimum information needed to reproduce the issue.

A useful report includes:

- affected release, commit or server component;
- affected Android version/device or server runtime when relevant;
- concise reproduction steps using synthetic data;
- expected and actual behavior;
- security impact and realistic attack prerequisites;
- whether any secret or personal data may have been exposed.

## Sensitive data model

- The private Moodle iCalendar export URL contains a token that can read the exported calendar. It is stored using Android secure storage.
- Optional Oracle account sessions are short-lived bearer credentials. The app stores them securely; the server stores token hashes.
- PostgreSQL contains account mappings, session records, user-owned backup data and durable AI quota records.
- Moodle calendar URLs are encrypted on-device before optional Oracle backup.
- The AI proxy forwards only the explicitly submitted question and language. It must not log prompts, bearer tokens or provider response bodies.
- Provider API keys and PostgreSQL passwords are server-side secrets and must never be committed, bundled in the APK or pasted into logs.

## Scope examples

Report privately:

- exposure of a private Moodle calendar URL, Oracle bearer session or provider/database secret;
- insecure storage, transmission or logging of credentials;
- cross-account access to tasks, plans, backups or quota records;
- authentication, authorization or session-revocation bypasses;
- backup/restore flaws that expose or overwrite another user's data;
- release or update artifacts that could enable tampering;
- unintended disclosure of private data through notifications or diagnostics.

General UI bugs, feature requests and non-sensitive parser issues can use the public issue templates.

## Safe testing

Use disposable accounts, synthetic calendar feeds and isolated databases. Do not test destructive operations against production data without an approved maintenance and recovery plan. Never run cleanup commands that remove persistent production database volumes as part of routine diagnosis.
