# Google Play publishing checklist

## Android identity and version

- Every current build variant uses the permanent application ID
  `com.mohammedemad333.masari`. The Kotlin namespace
  `com.example.moodle_reminder` identifies native classes, not the app ID.
- Older builds installed as `com.example.moodle_reminder` are a separate
  app. They cannot be upgraded in place to Masari or transfer their private
  app data automatically. Back up local data before removing an old install.
- Existing `moodlereminder://course` sharing links and method channels stay
  compatible.
- `pubspec.yaml` is the source of the release version. Gradle reads
  `flutter.versionName` and `flutter.versionCode`. The v2.4.5 candidate is
  `2.4.5+30` (Android build 30); increment the build number for each Play
  upload. This candidate has not been published or uploaded to Play.

This project has a separate manually triggered workflow at **Actions → Google Play AAB**. It never uploads to the Play Store automatically.

## Blockers to finish before the first Play upload

1. Confirm the Play Console app uses the permanent ID `com.mohammedemad333.masari`. Do not change the registered ID after the first upload.
2. The developer has created a Google Play Console app. Before upload, finish **Play App Signing** enrollment in that app.
3. Generate and retain a private **upload keystore** in a secure backup; never commit the keystore or its passwords. Add GitHub Actions secrets:
   - `PLAY_UPLOAD_KEYSTORE_BASE64` — base64-encoded full `.jks` bytes, without line breaks.
   - `PLAY_STORE_PASSWORD` — upload keystore password.
   - `PLAY_KEY_ALIAS` — upload key alias.
   - `PLAY_KEY_PASSWORD` — key password.
4. After final approval and physical-device acceptance, dispatch **Actions → Google Play AAB** from `main`. Download the signed `masari-play-aab` artifact (AAB and SHA-256, retained for 14 days). It is not uploaded automatically. The official GitHub APK and the Play AAB use the configured upload key, but Play may sign its distributed APKs with a different certificate. Use Play Internal Testing for in-place upgrades of Play installations.
5. Upload AAB to **Internal testing** first; test fresh install, Moodle connection, push/local reminders, background sync, widgets, ZIP imports/exports, course QR links, RTL, notifications and Android 16 behavior.
6. Prepare a publicly accessible privacy-policy URL, content rating, target audience, Data safety disclosure, app access instructions if necessary, ads declaration, screenshots, store icon (512 × 512), feature graphic (1024 × 500), title and descriptions. Verify every disclosure against the final implementation. Do not publish an unverified privacy claim.
7. Review the **SCHEDULE_EXACT_ALARM** permission with Play Console and confirm the app's exact-reminder behavior; avoid restricted `USE_EXACT_ALARM` unless eligibility is established.
8. Check Play Console account-specific testing and production access requirements. Verify the final AAB ID, version code, target SDK (36) and upload certificate before submitting.

## Local upload-key generation (keep private)

```sh
keytool -genkeypair -v -keystore upload-keystore.jks -keyalg RSA -keysize 4096 -validity 10000 -alias upload
base64 -w 0 upload-keystore.jks
```

Place only the base64 result in GitHub Actions **Secrets and variables → Actions** and securely store the original file and passwords. Do not send the key or passwords in a chat.

## Publishing metadata draft (review before submission)

**English short description:** Track Moodle deadlines, get reminders, and organize courses offline.

**Arabic short description:** تابع مواعيد مودل وواجباتك ونظّم مساقاتك مع تذكيرات ذكية.

Masari is an independent companion for Moodle's private calendar feed. It does not claim affiliation with or endorsement by the Moodle project or any university.

## Android backup and device transfer

The default `flutter_secure_storage` store holds private Moodle iCalendar URLs
and API tokens encrypted with a device-bound Android KeyStore key. Restoring
those encrypted values without the original device key can make the app fail to
decrypt them. The Android backup policies at
`android/app/src/main/res/xml/backup_rules.xml` (Android 11 and older) and
`data_extraction_rules.xml` (Android 12+) **exclude only the
FlutterSecureStorage preferences** from cloud backup and device-to-device
transfer, preserving eligibility of other app data for backup. Users must
re-enter their private Moodle links and optional API token after moving to
a new device.

Before any public release, verify fresh install, restored install, and
device-to-device transfer on real Android hardware.

## Privacy-policy preparation

Before publishing, write a public policy describing: private iCalendar tokens stored securely on device; deadline metadata cached locally; external Moodle server requests and optional Moodle web services; local notifications/background refresh; file imports and course sharing; whether analytics, crash reports or other SDKs transmit data; deletion and contact instructions. Audit all dependencies and Android components before completing the Google Play Data safety form.

## Verification

```sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
MASARI_CI_SMOKE_BUILD=true flutter build appbundle --release
```

The last command builds a debug-signed AAB with the permanent app ID for
local smoke checks only. Do not distribute it or upload it to Play. Outside
smoke mode, Gradle requires `PLAY_KEYSTORE_PATH`, `PLAY_STORE_PASSWORD`,
`PLAY_KEY_ALIAS` and `PLAY_KEY_PASSWORD`; a missing value fails the build.
`PLAY_STORE_BUILD` does not choose a separate app ID or bypass signing.
Use the signed release workflows for distribution and never commit or share
signing material.
