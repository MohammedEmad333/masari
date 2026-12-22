# Masari glossary

Alphabetical definitions of domain and architecture terms used in the application.

- **Absolute session lifetime** — Maximum time from device session creation to required sign-in. Rotation cannot extend the 90-day limit.
- **Access token** — Opaque bearer credential for an Oracle cloud request, valid for up to 15 minutes in a refreshable session.
- **AI proxy** — Server-side endpoint that authenticates an Oracle session, enforces PostgreSQL quotas and forwards an explicitly submitted study-assistant question with its selected conversation context to the configured provider.
- **Conversation tombstone** — A durable deletion marker that synchronizes an explicit conversation deletion across devices and prevents stale offline copies from restoring it.
- **Encrypted conversation archive** — The account-scoped local snapshot of conversation metadata and messages, encrypted with AES-256-GCM and a device-bound key held in Android Secure Storage.
- **Conversation pagination** — Cursor-based retrieval of conversation summaries and message pages so a new device can restore long histories without truncation.
- **Offline conversation queue** — Locally persisted create, rename, message and delete operations that remain pending until the authenticated Oracle account can synchronize them.
- **Automatic sync** — Reconciliation of supported local data after explicit Google sign-in.
- **Base snapshot** — Last acknowledged account state used to distinguish edits from deletions.
- **Account workspace** — Local study data and file references for one Oracle UUID or the signed-out guest.
- **HKDF** — Key derivation function using SHA-256 and a separate purpose for unified backup encryption.
- **Optimistic concurrency** — PostgreSQL accepts a write only at the revision the device last read.
- **Three-way merge** — Reconciliation of the base, current device state and current remote state.
- **Unified backup** — One encrypted, revisioned snapshot per account, excluding chat and binary files.
- **Device key** — Random Android installation secret bound to a session family. Oracle stores its SHA-256 hash.
- **Google OIDC** — Google OpenID Connect identity proof used only when the user explicitly chooses to sign in.
- **ICS / iCalendar** — Calendar feed format used by Moodle to export deadlines and events.
- **Local-first** — Application behavior in which local tasks, plans, course-library content, cached calendars and reminders do not depend on account sign-in or network availability.
- **Moodle API** — Optional authenticated Moodle web-service integration used to retrieve course and assignment metadata.
- **Oracle account session** — Cloud credentials issued by the Masari Accounts API and held in Android Secure Storage. Existing one-hour bearers remain valid until their original expiry.
- **Oracle Accounts API** — Masari service that verifies Google OIDC identity, manages account sessions and exposes account/backup endpoints.
- **PostgreSQL** — Database used by the Oracle Accounts API and AI proxy for account mappings, session hashes, encrypted conversation records, backup revisions and AI quota records.
- **Server-side encryption at rest** — AES-256-GCM encryption of unified snapshots, conversation titles and message bodies before persistence. The key is held in a protected host secret; this is not end-to-end encryption.
- **Refresh token** — Device-bound Oracle credential for renewal. First use rotates it and extends the 30-day inactivity deadline up to day 90.
- **Retry proof** — Independent 256-bit credential for one refresh operation. Reusing the same proof after an uncertain response can recover the same successor.
- **Session family** — One device sign-in and its access tokens and refresh-token chain. Family revocation applies to that sign-in.
- **Silent authentication** — Provider-driven authentication renewal without a fresh user action. Masari deliberately does not invoke this during app startup or background synchronization.
- **Trusted reverse proxy** — The configured Caddy edge through which production traffic reaches localhost-bound Masari services. Forwarded client identity is trusted only in this topology.
