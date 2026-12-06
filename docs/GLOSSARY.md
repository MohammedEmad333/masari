# Masari glossary

Alphabetical definitions of domain and architecture terms used in the application.

- **AI proxy** — Server-side endpoint that authenticates an Oracle session, enforces PostgreSQL quotas and forwards an explicitly submitted study-assistant question to the configured provider.
- **Automatic sync** — Opt-in synchronization of personal tasks and study plans between a device and the user's Oracle account. It is separate from local persistence.
- **Google OIDC** — Google OpenID Connect identity proof used only when the user explicitly chooses to sign in.
- **ICS / iCalendar** — Calendar feed format used by Moodle to export deadlines and events.
- **Local-first** — Application behavior in which local tasks, plans, course-library content, cached calendars and reminders do not depend on account sign-in or network availability.
- **Moodle API** — Optional authenticated Moodle web-service integration used to retrieve course and assignment metadata.
- **Oracle account session** — Short-lived opaque bearer credential issued by the Masari Accounts API and stored in Android secure storage.
- **Oracle Accounts API** — Masari service that verifies Google OIDC identity, manages account sessions and exposes account/backup endpoints.
- **PostgreSQL** — Database used by the Oracle Accounts API and AI proxy for account mappings, session hashes, backup revisions and AI quota records.
- **Silent authentication** — Provider-driven authentication renewal without a fresh user action. Masari deliberately does not invoke this during app startup or background synchronization.
- **Trusted reverse proxy** — The configured Caddy edge through which production traffic reaches localhost-bound Masari services. Forwarded client identity is trusted only in this topology.
