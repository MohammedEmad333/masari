# Changelog

## 2.4.6

- Scroll long task and course details, with Mark completed always visible, and show every task through Show all.
- Show task priority on cards and details, and keep past and completed deadlines on their calendar day.
- Separate upcoming from overdue tasks in Courses, and add the date to the last sync when it was not today.
- Add long study library links in one dialog that explains an invalid address, and fix the course QR dialog.
- Add a back button to the Study Assistant and pull-to-sync to Tasks.
- Correct Arabic arrows, plurals and mixed digits; space out cards and keep red badges for overdue tasks.
- List each task once in Tasks, count the same overdue tasks on Home, and open the matching tasks from Home insights.
- Show dates in Week, open a day by tapping it, and start Week and Calendar on the same day.
- Keep the Pomodoro timer running after it is closed and notify when time is up.
- Move completed and older tasks into their own section in Task plans, and confirm before deleting steps or calendars.
- Display tables and code in assistant answers, and keep the stars in expressions such as 2*3*4.
- Explain study library errors by action, and keep copied files when a deletion could not be saved.
- Add sign-in to Cloud backup, and return to Home with the Android back button.
- Keep Add task fixed at the bottom of the Tasks tab.
- Show your Google name, email and photo on the Masari account page. They stay on the device; if you are already signed in, sign out and in once to show them.
- Hide task links that carry a token or password, and find the Moodle page in the task description when the calendar gives no link.
- Fix assignment links from Moodle Web Services when Moodle runs in a subdirectory, and show no link when Moodle omits the page ID.
- Complete a task from its card with one tap and an Undo option.
- Give each course one colour across task cards, Courses, Calendar and Week.
- Show the next three tasks on Home in place of links that repeated the tabs.
- Match dialogs, sheets and chat bubbles to the app's blue tones in both themes.
- Open task search from the top bar and filter by course with one row of chips.
- Shorten free days in Week and tasks without steps in Task plans, and use one style for task names.
- Move settings from More to their own page, and explain the study library while it is empty.
- Fill the whole launcher icon shape, removing the white line under the icon on some phones.
- Show each assistant message in its own direction, so English questions end with their question mark in the Arabic app.
- Show dictation notices above the message box instead of over it, and close them on time.
- Keep brackets and punctuation in place in English task and course names in the Arabic app, and in Arabic names in the English app.
- Shorten the notice shown when a language is not ready for dictation.
- Open every Moodle task from its details: its own page when the link is known, or its day in the Moodle calendar. The button is now above the description.
- Show lists in Moodle descriptions as bullets.

## 2.4.5

- Add unified encrypted cloud backup and automatic account sync after explicit Google sign-in for supported calendar feeds, study tasks and plans, group tasks, reminders, preferences, Moodle Web Services credentials and course metadata.
- Reconcile offline edits using account-scoped workspaces, a retained base snapshot and revision-checked writes; keep course files and device-local paths on the device.
- Trigger foreground cloud synchronization when calendar and study data change. Preserve legacy personal/calendar backup compatibility and keep AI conversation storage independent.
- Show Study Assistant chat history as it loads, and protect the current chat when accounts switch. Recover queued conversation changes that could not sync immediately.
- Add on-device dictation beside Send on supported Android devices. Words appear after the current draft inside the bar, Send stays disabled while listening, and Cancel keeps the draft unchanged.
- Keep device data when the server is restored from an older backup, instead of treating missing items as deletions. Settings at their default and a disconnected Moodle account also stay as they are on the device.
- Clear encrypted backups and conversations left behind when an account is deleted while an older server is active.
- Physical two-device acceptance and production rollout remain separate release gates.

## 2.4.4

- Renew Masari cloud sessions automatically with 15-minute access tokens, 30-day sliding inactivity, and a 90-day absolute session limit.
- Recover interrupted refresh requests without signing out the device. Logout and suspicious reuse invalidate the affected device session, and local study data remains available offline.

- Stop automatic Google Sign-In renewal during app startup and background synchronization; expired Oracle sessions no longer open a blocking Google authentication sheet.
- Keep Google authentication explicit from the Masari account screen; local tasks, study plans, course library, cached calendars and reminders remain independent of account sign-in and network availability.
- Add a regression test to ensure the cached-session lookup never invokes Google Sign-In or network authentication.

## 2.4.3

- Harden Google OIDC sign-in against unauthenticated rate-limit exhaustion with bounded per-client and verified-subject limits.
- Isolate device-pairing rate limits by client address behind the explicitly trusted Caddy proxy; ignore untrusted forwarding headers.
- Inspect ZIP central-directory metadata before decompression and reject oversized, unsupported or malformed archives before allocating expanded content.
- Stream Moodle calendar downloads with a 5 MiB response limit, including chunked responses without Content-Length, while preserving the previous cache on rejection.
- Add regression coverage for sign-in isolation, trusted-proxy pairing, oversized ZIP declarations and oversized chunked calendar responses.


## 2.4.2

- Move the Add task action from the top of the Tasks screen to a full-width button at the bottom of the task list.
- Keep the add-task icon and Arabic/English label while preserving the existing task creation flow.

## 2.4.1

- Remove the Assistant preview action from the Tasks screen.
- Replace the Add task text button with a compact icon-only control while preserving task creation and accessibility labels.
- Apply the same icon-only task action in the weekly study plan screen.

## 2.4.0

- Remove Firebase Core, Authentication, App Check and Cloud Firestore from the Android application and server runtime.
- Use Google OIDC directly with the Masari Oracle account API; Oracle-issued sessions are the only account and AI authentication method.
- Move all AI usage quotas to the Masari PostgreSQL database and remove the Firestore quota backend.
- Keep local Moodle calendars, tasks, plans, notifications and offline use independent of cloud services.
- Preserve the existing Android application ID, signing identity and local storage. Existing Firestore backups are not deleted or migrated automatically; restore them with a legacy build before upgrading if needed.

## 2.3.0

- Redesign the study assistant as a chat interface with message bubbles, quick prompts, a fixed composer, pending-message and loading states.
- Remove the large assistant privacy card and the technical Oracle connection status label while retaining a compact disclosure that messages are sent to the external AI service only after the user explicitly sends them.
- Add Open in Moodle and Copy link actions to task details when a task has a valid stored URL.
- Preserve existing Oracle/Google authentication, secure sessions, task storage, reminders, package ID, and official signing identity.
- Device testing was reported successful by the project owner on 2026-11-19; see the release QA record for the distinction between owner-reported results and attached device evidence.

## 2.2.19

- Update the Firebase Core, Authentication, App Check, and Cloud Firestore packages together, with Kotlin 2.4 and Android Gradle Plugin 9 compatibility.
- Update flutter_local_notifications to 23.0.0 and compile against Android SDK 37, preserving targetSdk 36 and existing notification permissions.
- Distinguish missing App Check tokens, rejected Firebase-backed HTTP 403 requests, and Oracle session access denials without bypassing authentication or exposing tokens.
- Fix the Google Play AAB build guard to verify the active release signing configuration instead of a deleted Gradle variable.
- Add release, notification, and AI authentication regression tests. Real-device validation of sign-in, backup, reminders, and AI is required before publishing.
- Preserve existing offline data, course ZIP safety, stable Android package ID, and registered upload signing identity.

## 2.2.18

- Update the course ZIP `archive` dependency to 4.6.0, preserving the existing import and share workflow.
- Add regression coverage for ZIP manifests referencing missing attachments, rejecting invalid imports without changing local course data.
- Retain the verified Oracle accounts and AI endpoints, existing official signing identity, and all user data.

## 2.2.17

- Enable the production Oracle account API alongside the AI assistant in all official signed Android APK and Google Play AAB builds, matching the successfully device-tested Oracle accounts and AI configuration.
- Keep Google OIDC sign-in, encrypted account sessions, and AI requests on their established HTTPS endpoints; no credentials or API keys are bundled in the app.
- Add release-workflow regression checks so future official builds cannot silently omit the Oracle account endpoint.

## 2.2.16

- Add optional Oracle AI device pairing with a one-time code and encrypted Android session storage.
- Use a validated Oracle session for the AI assistant without Firebase App Check; retain Google calendar and backup authentication unchanged.
- Display Arabic and English pairing/session errors. Oracle authentication must be enabled and securely provisioned on the server before pairing works.

## 2.2.15

- Enable the optional TokenRouter-powered online study assistant in the normally signed Masari release, behind Firebase Google sign-in, Firebase App Check (Play Integrity) and explicit per-question consent.
- Route online questions exclusively through the existing Oracle proxy over HTTPS; never embed TokenRouter keys or Moodle calendar tokens in the APK.
- Keep offline calendar, manual tasks, and notifications available without online AI.

## 2.2.14

- Filter courses by primary or additional Moodle calendars, or show all together.
- Keep private Moodle calendar tokens hidden from the course filter UI.


## 2.2.13

- Open the Masari home screen without requiring a Moodle connection.
- Offer an optional calendar connection card on the home screen and move connection/import methods to Settings.
- Keep offline tasks, plans, Google sign-in and backups accessible without Moodle.


## 2.2.12

- Add optional Firestore backup and additive restore for manual tasks and plans.
- Add end-to-end encrypted backup of primary and additional Moodle calendar URLs using a separate user-provided passphrase.
- Keep Moodle passwords and session cookies off cloud storage; enforce user-owned backup access in Firestore security rules.


## 2.2.11

- Add optional Google account sign-in and sign-out using Firebase Authentication, without moving Moodle credentials or tasks to the cloud.
- Unify Android package identity to `com.mohammedemad333.masari` across APK and AAB builds.
- Require the stable official upload certificate for distributable GitHub and Google Play builds; prevent CI-only signatures from being published.
- Register Firebase configuration and Google OAuth for the official Masari package and signed releases.


## 2.2.10

- Localize immediate and scheduled Masari reminders, including test messages, due-date timestamps, and singular/plural minute/hour/day labels for Arabic and English.
- Preserve imported task and course names exactly as provided by students and Moodle.
- Propagate saved language to background Moodle notifications, re-schedule future alerts when switching languages, and display widget summaries according to Masari's selected language.
- Localize Android's course sharing chooser, replace raw browser connectivity errors with translated feedback, and complete Moodle calendar network error translations.
- Add automated regression tests for notifications, saved locale changes, native widget language propagation, and browser error coverage.

## 2.2.9

- Replace the manual task dialog with independent date and time pickers, optional notes, priority, and clear form validation.
- Provide 5, 15, and 30 minute reminders alongside 1, 6, and 24 hour options, a global default, and a no-notifications choice.
- Show task-specific reminder settings in the details sheet and allow editing or deleting saved manual tasks.
- Save or update manual tasks by stable ID before scheduling Android reminders, avoiding duplicate tasks after scheduling errors.
- Preserve existing tasks with backwards-compatible reminder settings and add regression tests.

## 2.2.8

- Fix Android notification initialization by replacing the old launcher mipmap reference with a dedicated white notification drawable, retained in release builds.
- Decouple immediate test notifications from device timezone-plugin lookups.
- Schedule one-shot reminder instants using UTC; preserve their absolute timestamps even if an Android OEM reports an unrecognized timezone alias.
- Add regression tests for UTC alarm conversion and release notification resources.

## 2.2.7

- Fix the misleading permission-denied message shown when Android reminders fail to initialize or schedule despite notification access being enabled.
- Skip redundant notification permission requests and optional exact-alarm prompts, while retaining inexact scheduling fallback when special alarm access is unavailable.
- Display separate permission, initialization, and scheduling errors; handle test notification failures in the UI.
- Add regression tests for each repair outcome.

## 2.2.6

- Correct false Moodle synchronization failures when Android notification scheduling fails after the calendar has already downloaded and been saved.
- Keep actual calendar download errors distinct from reminder errors, and show a reminder-repair warning in the app.
- Add regression tests for successful calendar refresh with notification failure and for real HTTP errors.

## 2.2.5

- Differentiate Moodle's HTTP 200 calendar-export authentication, disabled export, HTML and empty response failures without revealing tokens.
- Decode ICS response bytes as UTF-8 despite incorrect server charset headers.
- Add offline import of previously downloaded Moodle ICS files, with a clear note that manual imports do not auto-refresh.
- Translate these calendar error messages to Arabic.

## 2.2.4

- Allow primary Moodle calendar refresh to succeed when an additional feed is unavailable, while retaining previously cached deadlines and showing a partial-sync warning.
- Distinguish connection, timeout, HTTP and non-iCalendar responses to improve troubleshooting of private Moodle calendar links.
- Build a separately versioned, officially signed Android APK after successful main-branch CI, with application ID `com.mohammedemad333.masari`.

## 2.2.3

- Improved Moodle iCalendar feed validation and errors for HTML/login responses.
- Applied the clean Masari launcher icon without black corners.
- Removed downloadable legacy smoke APK from Flutter CI so users install only stable-signed official GitHub Releases.
- Prepared official version 2.2.3 (build 7) for publishing after verified main CI.

## 2.2.2

- Simplified Moodle connection to a secure iCalendar URL, with assisted university sign-in and on-device link capture where supported.
- Added safe editing of the private calendar URL; invalid replacements preserve the saved feed and deadlines.
- Added a reminder-repair control and platform timezone configuration with inexact alarm fallback and bounded scheduling.
- Kept manual tasks and existing offline caches intact.

## 2.2.1

- Incremented Android version and build number to **2.2.1+5**.
- Fixed startup black-screen risks and made failed initialization recoverable.
- Preserved manual, Moodle API and session reminders during background sync; improved offline planning and widget updates.
- Improved Arabic Moodle sync error feedback and RTL course filtering.
- Signed official Android APK releases with the existing Google Play upload secrets, instead of per-run debug keys.
- Explicitly separated legacy CI smoke artifacts from installable official releases.
- Preserved the legacy package and its data during transition to the registered Play package `com.mohammedemad333.masari`.

## 2.2.0

- Renamed the application to **مساري / Masari** with a refreshed launcher icon and localized Android app labels.
- Updated the widget and in-app branding while preserving the existing Android application ID and course-sharing links.
- Improved the verified GitHub APK release pipeline and added checksums for signed Google Play AAB artifacts.
- Prepared Android 16 (SDK 36) support and an opt-in signed Google Play bundle workflow.
- Updated the notification dependency and GitHub Actions checkout tooling.


## 2.1.0

- Added a local study library with courses, chapters, copied files, and educational links.
- Added course sharing with links, QR codes, and ZIP bundles that include local attachments.
- Added preview and confirmation before importing shared courses or extracting ZIP attachments.
- Added safe ZIP validation, size limits, and private storage for imported files.
- Added duplicate course detection and merging of new chapters and links.
- Added SHA-256 attachment comparison to skip identical content and preserve changed versions.
- Added a ZIP import preview showing new chapters, new files, changed versions, skipped duplicates and new links.
- Improved study planning and course workflows while retaining the Moodle deadline reminders.

## 2.0.0

- Added secure storage for the private Moodle calendar URL and migration from the old SharedPreferences key.
- Added periodic background calendar synchronization using Android WorkManager.
- Added multiple reminder offsets and stable notification IDs derived from Moodle event UIDs.
- Added exact-alarm permission handling for modern Android versions.
- Expanded ICS parsing to support UID, URL, location, status, sequence, last-modified and TZID values.
- Added local completed/deadline state that suppresses reminders for completed work.
- Added Home, Calendar, Courses and Settings destinations.
- Added Arabic/English UI switching and system/light/dark themes.
- Added onboarding for connecting a Moodle iCalendar feed.
- Added parser unit tests.
- Added GitHub Actions verification for formatting, analysis, tests, and release APK builds.
