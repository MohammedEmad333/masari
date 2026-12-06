# Architecture Decision Records

This directory records significant, durable Masari architecture decisions.

| ADR | Decision | Status |
| --- | --- | --- |
| [0001 — Local-first app and optional Oracle identity](0001-local-first-and-optional-oracle-identity.md) | Local app capabilities remain independent of Google/Oracle account sign-in and network access. | Accepted |
| [0002 — Explicit-only Google authentication](0002-explicit-only-google-authentication.md) | Google authentication is interactive and may only start after an explicit user action. | Accepted |

| [0003 — Rotating Oracle refresh sessions](0003-rotating-oracle-refresh-sessions.md) | Device-scoped opaque access and refresh credentials with rotation, retry recovery and revocation. | Proposed |

New decisions should use the next sequential four-digit number. Do not rewrite accepted decisions; supersede them with a new ADR.
