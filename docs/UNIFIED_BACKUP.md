# Masari Unified Cloud Backup & Sync

Released in the v2.4.5 app. See the
[current QA record](release-qa-v2.4.6.md#open-after-release) for the open device
acceptance. The matching server update was deployed on 2026-12-26. Local study features work without Google.
Explicit Google sign-in starts sync. Opening the app, returning to it,
edits after a short debounce, a foreground minute tick and Android's
network-constrained periodic worker retry with cached Oracle credentials.
The OS controls worker timing. After absolute expiry use the account screen.
Sync now is optional. No password is needed for new backups.

## Protocol

Use HTTPS and an Oracle access bearer. The server derives the UUID from
authentication. Never send an account selector. GET /v1/backups/unified
returns JSON `{revision, data}`. Only a missing record is revision zero
(404). PUT sends `{data}` as application/json up to 4 MiB including the
envelope. PUT and DELETE require X-Backup-Revision equal to the last read
revision, including zero for creation. Both advance the revision by one.
DELETE leaves encrypted null so old writes conflict. Account deletion
removes the entire row in its existing transaction. Invalid input returns
400, missing authentication 401, stale revisions 409, oversize 413 and
storage failures 503. Avoid logging bodies, URLs, tokens or response data.

Schema 1 requires every field. See the executable contract in
[the store](../server/ai-proxy/unified_backup.mjs) and the
[Flutter codec](../lib/services/unified_backup_codec.dart).

| Fields | Contents |
| --- | --- |
| schema, calendars | Integer 1 and ordered HTTPS URL/label pairs. First feed is primary. |
| manualTasks, calendarEvents, apiEvents, sessionEvents | Deadline records with UID, due time, sequence and last modification |
| plans, groups | Deadline plans with step IDs, dates and status, groups with members and assigned parts |
| completed, reminders, offsets | Completed stable IDs, per-ID hours and global hours |
| theme, locale, offline | Appearance, language and offline study preference |
| moodle | Null or HTTPS server and Web Services token, treated as a single credential |
| courses | Courses, chapters, external links and local file descriptors |

A local material has isLink=false, a stable ID, a title and empty value.
Preserve a known device path by ID. Otherwise display an unavailable file.
No bytes, file paths or object uploads are part of the protocol. A future
schema can add a separately authorized object reference. Reject unknown
versions before applying. Chat history, Google and Oracle credentials,
Moodle cookies and sesskeys, device permissions and alarms stay outside
the snapshot. Rebuild alarms from restored local data without requesting
permissions. AI conversation synchronization remains independent.

## Merge, migration and recovery

Persist the last acknowledged data and revision per account in secure
storage. Compare each field to that base. Keep one-sided edits, union new
IDs, merge nested records by ID and prefer the server for simultaneous
changes to the same scalar, credentials or material. Preserve server
order, then append new local IDs. For an ID present in the base, deletion
wins against an edit. This assumes the device retains its base. A device
without one cannot distinguish an old unbound item from a new addition.
Re-read after 409 up to three attempts per cycle. Reconcile edits made
during network I/O before installing. Leave failed transfers for retry.
A missing or regressed remote revision after a known save means the server was
restored from an older copy. See below.

### Restoring an older server backup

Each unified write gets a random ID. The server keeps the last 500 per account
in the backup row, so a database restore also takes this history back. Devices
send the ID of their last acknowledged write in `X-Backup-Base`, and the
server replies with `baseKnown`.

If the revision went back or the ID is unknown, the device merges without its
base. It keeps items from both sides, prefers its own version of conflicting
fields and uploads the result. This includes fields that are empty or at their
default, so a disconnected Moodle account stays disconnected. Nothing is treated as a deletion, so items
deleted after the backup was taken can reappear. A cloud-backup deletion
found in this state is also not applied to the device.

Limits:

- The Accounts API must include write IDs. Without them the app detects only
  a revision that went back, not one that another device has already passed.
- A device saves its first write ID on its first sync with an updated server.
- A device more than 500 writes behind also merges without its base.
- Data that existed only on the server and was written after the backup
  cannot be recovered.
- An account created after the backup is unknown to the restored server. The
  next Google sign-in creates a new account ID and the app opens an empty
  workspace. The old data stays on the device, but the app cannot open it.
  [Carry accounts over](../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md#carry-accounts-over-a-restore)
  before the restored server accepts sign-ins. If the replaced database cannot
  be read, there is no recovery path in the app yet.

After any restore, check that a real snapshot decrypts, because `/health` also
returns 200 with the wrong key. Do not raise revisions by hand: the revision
is part of the encryption's authenticated data.

Before first binding keep a secure original snapshot. Sign-out parks the
account workspace and activates a separate guest workspace. Later guest
edits stay there. Switch back with the same account to recover local paths
and offline changes. A pending secure install record supports crash replay.
These device copies are sensitive. Clearing application storage loses them.

Only when the unified document has never existed, import valid legacy
personal tasks and plans and merge the current local calendars. Never
read, decrypt, overwrite or delete the password-protected calendar archive.
Keep the old endpoints for compatible builds. A user with only an old
calendar archive needs the original password and a compatible legacy build
to recover links before migration. Later edits made by old clients do not
automatically feed a migrated snapshot.

## Two-device acceptance

1. Use disposable Google identities A and B and synthetic Moodle data.
   Start offline on device 1. Create a task, steps, group, reminders,
   two feeds, API and authorized-session events, links and a local PDF.
2. Sign in as A. Confirm the first successful sync, then sign in as A on
   a clean device 2. Check every field, Arabic text, missing PDF marker,
   notification rebuild, separate AI history and no password prompt.
3. Edit separate steps offline on both devices. Delete one task while
   editing it on the other. Reconnect, resume and force a revision race.
   Verify convergence after repeated restarts and no resurrected task.
4. Sign out, switch to B and verify empty data, widgets and reminders.
   Return to A and open the original PDF on device 1. Simulate killed
   installs, background execution and expired sessions without Google UI.
5. Verify legacy document digests in a disposable PostgreSQL copy and perform
   the isolated [restore drill](../server/ai-proxy/ORACLE_ACCOUNTS_ROLLOUT.md).
   Complete physical-device acceptance with the published APK after the
   separately authorized backend update. No dedicated staging server is
   maintained.
