# Masari language and device QA checklist

> This is a reusable manual test checklist, originally written for v2.2.10.
> It is not evidence that the current release has been tested. Record the
> current app version, Android device, language, install source and results
> when executing it.

Automated Flutter tests verify translated notification text, proper nouns,
saved language, selected reminder rescheduling, data compatibility and
source-language propagation. They cannot prove OEM battery or
foreground/background notification behavior. Run device checks on an
official signed APK, not a CI smoke build.

## User actions

1. **Switch languages:** Settings → Language → Arabic and then English.
   Confirm Home, Tasks, Study plan, Calendar, Courses, Settings, dialogs,
   date/time pickers, errors and navigation labels change immediately.
   Restart Masari and confirm the chosen language persists.
2. **Immediate notification:** Select Arabic → Settings → Test notification.
   Confirm the title, description and Android channel text are Arabic and
   use the Masari name. Repeat in English.
3. **Scheduled Arabic notification:** Create a task due in 10 minutes with
   a reminder 5 minutes before due. Exit to the home screen (do not
   force-stop the app). Confirm the notification arrives around the
   scheduled time and labels are Arabic; the task title remains unchanged.
4. **Language switch with pending reminder:** Create a second task reminder,
   switch to English before it fires, then confirm the pending reminder uses
   English labels. Repeat in reverse to verify Arabic.
5. **Restart / reboot:** Create another reminder, close the app normally and
   reopen it; confirm the task and selected language remain. Reboot the
   phone and test scheduled delivery; OEM alarm policies can vary.
6. **Battery restrictions:** Verify notifications are enabled. If reminders
   are late, review app battery/background settings. Exact scheduling is
   not guaranteed when Android permits only inexact alarms.
7. **ICS calendar connection:** Test a private Moodle calendar link in
   Chrome incognito, then test Connect → Refresh. Never include the private
   URL in screenshots, issue reports or shared logs.
8. **Offline:** Disconnect the network and open cached task/course lists.
   Confirm tasks remain visible and offline/sync warning text is localized.
9. **Courses and sharing:** Add a local course with a chapter and file,
   view its QR sharing dialog in Arabic and English, scan/import its link,
   and confirm saved course/file names remain unchanged.
10. **Widgets:** Place the Masari home-screen widget, select Arabic inside
    Masari while the phone system locale remains English, and confirm the
    widget's fallback text/date switch to Arabic. Repeat for English.
11. **Other screens:** Check Pomodoro, study plan and course ZIP import
    preview. Open Moodle in the embedded WebView and confirm Masari guidance
    and error banners match the selected language. Moodle's remote pages use
    the language configured on the university server.
12. **English task flow:** Change Masari to English and repeat manual task
    creation, edit, delete and an immediate notification.

## Expected limitations

- Moodle task/course titles, user notes, file names and imported content
  remain in their original languages; Masari does not silently translate them.
- Android system settings and university-hosted Moodle pages are outside
  Masari's own language selection.
- Flutter CI passing confirms code/Android build checks, not notification
  delivery under all battery/background restrictions.
- Never share private calendar tokens or personal account data in reports.
