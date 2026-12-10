# Release QA: Masari v2.4.4 (build 29)

> Status: release candidate QA recorded; official publication pending owner
> approval and successful release-commit CI. This record covers the signed
> Android candidate tested on 2026-12-09 UTC, not later application builds.

## Candidate and automated evidence

- Candidate: `2.4.4+29`, application ID `com.mohammedemad333.masari`.
- Tested source commit: `3a1b516095266413d642435a9a2c27b0e86da32e`.
- Release preparation: [PR #220](https://github.com/MohammedEmad333/masari/pull/220).
- Session changes: [PR #218](https://github.com/MohammedEmad333/masari/pull/218)
  and [PR #219](https://github.com/MohammedEmad333/masari/pull/219).
- [Flutter CI](https://github.com/MohammedEmad333/masari/actions/runs/48406044394):
  passed formatting, analysis, Flutter tests and APK/AAB smoke builds.
- [Masari AI proxy CI](https://github.com/MohammedEmad333/masari/actions/runs/48406044170):
  passed JavaScript checks, isolated tests, PostgreSQL integration,
  Compose validation and container smoke build.
- [Signed Android QA build](https://github.com/MohammedEmad333/masari/actions/runs/48409992014):
  passed certificate validation, formatting, analysis, tests, production
  endpoint build and APK signature verification. The temporary Actions
  artifact is not the public release.

The above GitHub run results were checked against the tested commit.
The documentation follow-up does not change application or server code;
verify CI on the final PR head and the eventual main commit separately.

## Owner-reported Android checks

The owner reported PASS for all 18 checklist items. No independent device
logs were attached. The initially reported refresh check was not accepted
as proof until the follow-up database verification below.

| Group | Reported checks | Result |
| --- | --- | --- |
| Upgrade and local data | Version 2.4.4; previous tasks/plans; library, calendar and settings retained | 3/3 PASS |
| Sign-in | No automatic Google sheet at startup; explicit Google sign-in; reopen without sign-in prompt | 3/3 PASS |
| Session renewal | Elapsed-time check; successful cloud/AI request; no Google authentication sheet | 3/3 PASS, rotation corroborated below |
| Offline use | Reopen offline; local tasks/library/navigation; reconnect successfully | 3/3 PASS |
| Cloud features | Personal backup; automatic sync as applicable; AI request | 3/3 PASS |
| Logout | Sign out; local data retained; sign in again | 3/3 PASS |

## Operator-provided production evidence

The Accounts API rollout on 2026-12-07 UTC installed the refresh-capable
image from merged source commit
`cd3abe7238f95267099b113e5565d3c142deb00f`. Additive migration succeeded.
Account and backup row counts matched the pre-deployment baseline.
The PostgreSQL and AI proxy containers were not recreated.

On 2026-12-09 UTC, canonical production Compose synchronization succeeded
without recreating containers. All three services were reported healthy.
Original image and Compose rollback artifacts were retained. The encrypted
backup was verified outside the VM; the earlier pre-rollout backup was
restored and migrated twice in isolation.

### Refresh and revocation verification

Read-only SQL output was supplied by the operator. The initial check
showed three session families (two active, one revoked) and no token
rotations. There were no unrevoked, unexpired access tokens belonging
to revoked families.

A follow-up check confirmed that the existing active families' access
tokens had expired, with an initial lifetime of exactly 15 minutes.
There were no active legacy or device access tokens at that point.

The owner then sent an AI request without signing out or initiating
Google sign-in. A subsequent database query showed the same selected
family now had one spent refresh token and one valid new access token.
The other existing family remained at zero rotations. The owner confirmed
that the assistant returned an answer.

| Selected session family | Before request | After request |
| --- | ---: | ---: |
| Recorded token rotations | 0 | 1 |
| Valid access tokens | 0 | 1 |
| Initial access-token lifetime | 15 minutes | New access token issued |
| New session family required | No | No |

This corroborates real-device renewal after expiry and AI interoperability
with the deployed proxy. No raw credentials, account identifiers, token
hashes or personal backup contents are recorded here.

## Scope and remaining limitations

- Recovery from a lost refresh response, suspicious reuse, cross-device
  isolation and account deletion are covered by automated implementation
  tests; they were not separately forced against production by this QA.
- The checklist does not independently establish a full 30-day or 90-day
  real-time endurance test, a new two-device encrypted-calendar restore,
  reminder delivery after reboot or Google Play Internal Testing.
- Do not delete real accounts or change production clocks to simulate
  expiry. Use disposable fixtures and isolated environments for destructive
  or accelerated checks.
- No new architecture decision or glossary term is introduced by this
  evidence. ADR 0003 describes the accepted session design.

## Publication gate

The reported Android checklist and the production rotation check passed.
Before merge, obtain explicit owner approval and verify the final PR head
CI results. Main Flutter CI triggers automatic signed APK publication for
the new version. After merge, verify the exact main commit, signing
certificate, package/version, public release APK and SHA-256 asset.
Google Play publication remains separate.
