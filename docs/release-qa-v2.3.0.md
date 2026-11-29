# Historical QA record: Masari 2.3 UI redesign

> **Historical only.** This record describes the v2.3 UI redesign release
> candidate and the owner-reported device checks recorded on 2026-11-19.
> It is not a QA gate for the current 2.4.x application.

## Recorded status at the time

Device QA was reported as passed by the project owner on 2026-11-19.
No separate device logs or sanitized screenshots were attached to this
record, so these results remain owner-reported rather than independently
evidenced here. The original candidate CI and publication checks were
tracked separately.

## Scope and traceability

The redesign was split into isolated changes:

| PR | Behavior |
| --- | --- |
| [#182](https://github.com/MohammedEmad333/masari/pull/182) | Brand tokens, Material 3 light/dark and RTL-friendly components |
| [#183](https://github.com/MohammedEmad333/masari/pull/183) | Five bottom tabs and Calendar/Week segmented switch |
| [#184](https://github.com/MohammedEmad333/masari/pull/184) | Dashboard insight counts and offline/error banners |
| [#185](https://github.com/MohammedEmad333/masari/pull/185) | Tasks search, course filtering and completed items |
| [#186](https://github.com/MohammedEmad333/masari/pull/186) | Chronological agenda and Today navigation |
| [#189](https://github.com/MohammedEmad333/masari/pull/189) | Read-only local library search and hierarchy |
| [#190](https://github.com/MohammedEmad333/masari/pull/190) | File/link tiles and chapter counts |
| [#191](https://github.com/MohammedEmad333/masari/pull/191) | More quick actions |
| [#192](https://github.com/MohammedEmad333/masari/pull/192) | Assistant privacy notice |
| [#194](https://github.com/MohammedEmad333/masari/pull/194) | Explicit Ask AI send action and bilingual disclosure |

## Original device evidence classification

The original record reported PASS for first start, upgrade, RTL, dark mode,
navigation, tasks, calendar, offline use, library, sync, backups, assistant,
notifications and reboot. Those outcomes were owner-reported; the record
did not include independent device logs or screenshots. Google Play Internal
Testing remained separately pending in the original record.

## Current-use warning

The old record's references to Firebase configuration, App Check and the
v2.2.19 baseline describe the architecture at that time. They must not be
copied into current release instructions. The current Firebase-free
architecture and version are documented in the project README, changelog
and Oracle account documents.

Create a new version-specific QA record for future releases. Distinguish CI
results, owner-reported device tests and independently observed production
state.
