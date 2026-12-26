# Masari documentation index

This directory contains current product/architecture guidance, operational
runbooks and historical QA records. Read the status note at the top of each
document before using it to make a release or production decision.

## Start here

| Document | Purpose | Status |
| --- | --- | --- |
| [Unified cloud backup and sync](UNIFIED_BACKUP.md) | API, migration, conflict handling and device validation | Proposed |
| [Project overview](../README.md) | Current capabilities, installation, development and release overview | Current |
| [Changelog](../CHANGELOG.md) | User-facing changes by release | Current |
| [Contributing](../CONTRIBUTING.md) | Development checks and PR expectations | Current |
| [Security policy](../SECURITY.md) | Vulnerability reporting and sensitive-data model | Current |

## Product and application behavior

| Document | Purpose |
| --- | --- |
| [AI assistant](AI_ASSISTANT_PILOT.md) | Assistant behavior, conversation persistence design, data boundaries and release status |
| [Google OIDC and Oracle accounts](GOOGLE_ACCOUNT_INTEGRATION.md) | Identity, access and refresh tokens, account data and local-first boundaries |
| [Glossary](GLOSSARY.md) | Shared Masari domain and architecture terminology |
| [Architecture decisions](adr/README.md) | Accepted architectural decisions and rationale |
| [University SSO compatibility](university-sso-compatibility.md) | What the browser sign-in helper does and what a real SSO integration requires |
| [Task plans](TASK_PLANS_IMPLEMENTATION.md) | Original task-plan implementation scope and verification notes |
| [Localization QA](LOCALIZATION_QA.md) | Manual Arabic/English and Android notification QA |
| [Visual identity](brand/MASARI_VISUAL_IDENTITY.md) | Brand, design tokens, navigation and accessibility guidance |

## Release and infrastructure

| Document | Purpose |
| --- | --- |
| [Google Play publishing](GOOGLE_PLAY_PUBLISHING.md) | Package identity, signing, Play workflow and upload checklist |
| [Oracle account migration](ORACLE_ACCOUNT_SYSTEM_MIGRATION.md) | Firebase-free architecture, session migration, database restore and rollback |
| [Oracle AI deployment](ORACLE_AI_PROXY_DEPLOYMENT.md) | Production discovery, deployment, verification and rollback runbook |
| [Oracle rollout](../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md) | Production rollout and unified backup release gates |
| [Oracle topology](../server/ai-proxy/ORACLE_DEPLOYMENT.md) | Recorded production topology, retired staging history and operational safety |
| [Production rollout handoff](HANDOFF_UNIFIED_BACKUP_PRODUCTION.md) | Verified PR, encryption-key recovery, PostgreSQL backup and next guarded production steps |
| [Oracle-only AI migration](../server/ai-proxy/ORACLE_ONLY_MIGRATION.md) | AI authentication and PostgreSQL quota request flow |
| [AI proxy README](../server/ai-proxy/README.md) | Server runtime, privacy and test instructions |

## Current release QA

- [v2.4.6 QA record](release-qa-v2.4.6.md): published build 31, CI evidence,
  owner-reported phone results and work open after release.

## Historical QA records

- [v2.4.5 QA record](release-qa-v2.4.5.md): published build 30, unified cloud
  backup/sync scope, server update and restore drill. Its two-device
  acceptance list is still the one to use.
- [v2.4.4 QA record](release-qa-v2.4.4.md): signed Android candidate,
  CI, owner-reported device checks and production session evidence.
  Retained for traceability; it is not evidence for v2.4.5.

These records describe specific older release candidates. They are retained
for traceability and are **not** current release gates:

- [v2.2.19 QA record](release-qa-v2.2.19.md)
- [v2.3.0 QA record](release-qa-v2.3.0.md)

Do not use an old release checklist as evidence that the current release was
tested. Create a new version-specific QA record for each future release.

## Documentation maintenance rules

- Keep version and user-visible feature claims aligned with `pubspec.yaml`,
  `CHANGELOG.md`, current source and release workflows.
- Distinguish source-code behavior, owner-reported device results, CI results
  and independently observed production state.
- Treat deployment paths, image tags, hostnames, container names and secret
  names as operationally sensitive facts that must be re-verified before use.
- Never include real tokens, credentials, personal data, private calendar
  URLs, private key material or backup contents.
- Update this index when adding, renaming or removing documentation.
- Historical QA and implementation records should be labeled historical,
  not silently rewritten to imply they describe the current release.
