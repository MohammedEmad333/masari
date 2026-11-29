# Historical QA record: Masari v2.2.19

> **Historical only.** This document is retained for traceability of the
> v2.2.19 release candidate. It is not the QA status or release gate for
> current Masari versions. The current repository version is tracked in
> `pubspec.yaml` and `CHANGELOG.md`.

## Original candidate baseline

- Base main commit: `2dd1300e03fbe9212fc6bf3c6dc43382dbc752fc`
- Candidate version: `2.2.19+23`
- Android application ID: `com.mohammedemad333.masari`
- Kotlin: `2.4.21`; Android Gradle Plugin: `9.1.1`; Gradle: `9.3.1`
- Android compile SDK: `37`; target SDK: `36`
- Firebase Core `^5.1.0`; Firebase Auth `^7.0.1`; App Check `^0.5.1`; Firestore `^7.1.0`
- Flutter local notifications `^23.0.0`
- Previous published version at that time: `v2.2.18`

## Original CI and device test plan

The checklist below is preserved as the historical test plan. Its pending
items were not automatically converted into evidence by later releases.

- [ ] Flutter formatting, analysis and unit/widget tests pass on the candidate commit.
- [ ] Temporary-key APK and Play AAB smoke builds pass; neither is distributable.
- [ ] Release-signing workflow guard verifies the application ID and upload certificate.
- [ ] Record physical-device model, Android version, package version and install source.
- [ ] Verify clean install and compatible signed update.
- [ ] Verify Oracle sign-in/session behavior applicable to that candidate.
- [ ] Verify AI request and access-denial behavior applicable to that candidate.
- [ ] Verify notification language, exact-alarm fallback, reboot and offline data.
- [ ] Verify ZIP import safety and Google Play Internal Testing where applicable.
- [ ] Attach sanitized evidence without user data or secrets.

## Historical release decision

This candidate record was not itself authorization to publish. Do not use its
old Firebase/App Check cases as current test instructions: the current
application architecture is Firebase-free. For current release work, create
a new version-specific QA record and verify current source, workflows,
signing and physical-device behavior.
