# ADR 0001: Local-first app and optional Oracle identity

- Date: 2026-12-06
- Status: Accepted

## Context

Masari provides local study tasks, study plans, course-library content, cached Moodle deadlines and Android reminders. Cloud account services provide optional identity, backups and assistant access. Requiring a cloud account or network connection for local workflows would couple core study functionality to external service availability.

## Decision

Keep local persistence and local study workflows independent of Google OIDC, Oracle Accounts API and network availability. Require Oracle sessions only for account-bound cloud operations.

## Alternatives considered

- Require Google sign-in before entering the application.
- Make Oracle availability a prerequisite for loading local study data.
- Keep local-first workflows and isolate cloud requirements to cloud features.

## Consequences, trade-offs, and risks

- Users can continue local study work while offline or while Oracle is unavailable.
- Cloud backup, account profile and online assistant features remain unavailable without a valid session and connectivity.
- Local data remains device-bound unless the user explicitly configures a cloud backup.
- Tests must verify that local app startup and edits do not depend on account APIs.

## References

- `lib/app_controller.dart`
- `lib/services/oracle_automatic_sync.dart`
- `docs/GOOGLE_ACCOUNT_INTEGRATION.md`
