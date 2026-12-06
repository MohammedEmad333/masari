# ADR 0002: Explicit-only Google authentication

- Date: 2026-12-06
- Status: Accepted

## Context

The previous Oracle account client attempted lightweight Google authentication from `currentSession()` after a cached Oracle session expired. Automatic sync calls this method during app startup and app resume. On Android, the provider may present a native Google sign-in sheet, temporarily blocking interaction with the already rendered local application.

## Decision

Make `currentSession()` a local secure-storage lookup only. It returns an unexpired cached Oracle session or null; it must not initialize Google Sign-In, display provider UI or perform network requests. Google OIDC initialization and interactive authentication are invoked only by the explicit account-screen sign-in action. Background sync skips cloud work when no valid cached session exists.

## Alternatives considered

- Keep lightweight Google authentication during startup/background sync.
- Retry Google authentication silently and suppress provider UI where possible.
- Require an explicit user action for all new Google authentication and keep cached-session reads local.

## Consequences, trade-offs, and risks

- Expired sessions no longer trigger a blocking provider sheet during startup or resume.
- Cloud sync waits until the user explicitly signs in again after session expiry.
- Local tasks, plans, library, cached calendar data and reminders remain usable without sign-in or internet.
- Account and cloud backup screens must clearly report when a fresh sign-in is needed.
- Regression tests must prevent Google Sign-In calls from entering the startup/session lookup path.
- Existing signed-in users may need one interactive sign-in after upgrading if their previous Oracle session has expired.

## References

- `lib/services/oracle_account_client.dart`
- `lib/services/oracle_automatic_sync.dart`
- `lib/screens/oracle_account_screen.dart`
- `test/release_signing_config_test.dart`
