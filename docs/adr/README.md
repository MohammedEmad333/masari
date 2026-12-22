# Architecture Decision Records

This directory records significant, durable Masari architecture decisions.

| ADR | Decision | Status |
| --- | --- | --- |
| [0001 — Local-first app and optional Oracle identity](0001-local-first-and-optional-oracle-identity.md) | Local app capabilities remain independent of Google/Oracle account sign-in and network access. | Accepted |
| [0002 — Explicit-only Google authentication](0002-explicit-only-google-authentication.md) | Google authentication is interactive and may only start after an explicit user action. | Accepted |
| [0003 — Rotating Oracle refresh sessions](0003-rotating-oracle-refresh-sessions.md) | Device-scoped opaque access and refresh credentials with rotation, retry recovery and revocation. | Accepted |
| [0004 — Persistent encrypted AI conversations](0004-persistent-encrypted-ai-conversations.md) | Account-scoped conversation history, encrypted at rest, locally cached and synchronized across signed-in devices. | Proposed |
| [0005 — Unified account backup and automatic sync](0005-unified-account-backup-and-sync.md) | Encrypted account snapshots, device workspaces and three-way merge. | Proposed |

New decisions should use the next sequential four-digit number. Do not rewrite accepted decisions; supersede them with a new ADR.
