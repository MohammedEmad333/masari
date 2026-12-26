import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';

import '../models/deadline.dart';
import 'localized_text.dart';
import 'notification_text.dart';
import 'pomodoro_state.dart';
import 'reminder_policy.dart';
import 'reminder_schedule_time.dart';

class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  static NotificationDetails _details() => const NotificationDetails(
    android: AndroidNotificationDetails(
      'masari_reminders_v1',
      'Masari • مساري',
      channelDescription: 'تذكيرات الدراسة • Study reminders',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
    ),
    iOS: DarwinNotificationDetails(),
  );

  static Future<void> init({bool requestPermissions = true}) async {
    if (!_initialized) {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('masari_notification'),
        iOS: DarwinInitializationSettings(),
      );
      await _plugin.initialize(settings: settings);
      _initialized = true;
    }

    if (!requestPermissions) return;

    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    // Do not re-request a permission Android has already granted.
    if (await android?.areNotificationsEnabled() != true) {
      await android?.requestNotificationsPermission();
    }
    // Exact alarms are optional. Do not request the special OS access while
    // initializing notifications: MIUI can reject that flow even when normal
    // notifications are enabled. scheduleAll uses an inexact fallback.
    await _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);
  }

  static Future<bool?> notificationsEnabled() async {
    await init(requestPermissions: false);
    return _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.areNotificationsEnabled();
  }

  static Future<void> scheduleAll(
    List<Deadline> deadlines, {
    required List<int> reminderOffsetsHours,
    Set<String> completedIds = const {},
    Map<String, List<int>> taskReminderOffsets = const {},
    bool arabic = false,
  }) async {
    await prepareDateFormatting();
    await init(requestPermissions: false);

    final scheduleMode = await _scheduleMode();

    final now = DateTime.now();
    final pending = <_ScheduledReminder>[];
    for (final deadline in deadlines) {
      if (deadline.isPast || completedIds.contains(deadline.stableKey)) {
        continue;
      }
      // Manual tasks may specify a short reminder (5/15/30 minutes);
      // existing Moodle and older manual tasks keep global hour offsets.
      final minutesBefore = deadline.reminderMinutesBefore;
      if (minutesBefore == -1) continue;
      if (minutesBefore != null) {
        final fireAt = deadline.due.subtract(Duration(minutes: minutesBefore));
        if (minutesBefore > 0 && fireAt.isAfter(now)) {
          pending.add(
            _ScheduledReminder(
              id: _stableId('${deadline.stableKey}|before-min|$minutesBefore'),
              title: NotificationText.dueSoon(deadline, arabic: arabic),
              body: NotificationText.body(
                deadline,
                NotificationText.remainingMinutes(
                  minutesBefore,
                  arabic: arabic,
                ),
                arabic: arabic,
              ),
              when: fireAt,
              payload: deadline.stableKey,
            ),
          );
        }
      } else {
        for (final hours in offsetsForDeadline(
          deadline,
          reminderOffsetsHours,
          taskReminderOffsets,
        )) {
          final fireAt = deadline.due.subtract(Duration(hours: hours));
          if (!fireAt.isAfter(now)) continue;
          pending.add(
            _ScheduledReminder(
              id: _stableId('${deadline.stableKey}|before|$hours'),
              title: NotificationText.dueSoon(deadline, arabic: arabic),
              body: NotificationText.body(
                deadline,
                NotificationText.remainingHours(hours, arabic: arabic),
                arabic: arabic,
              ),
              when: fireAt,
              payload: deadline.stableKey,
            ),
          );
        }
      }
      if (deadline.due.isAfter(now)) {
        pending.add(
          _ScheduledReminder(
            id: _stableId('${deadline.stableKey}|due'),
            title: NotificationText.dueNow(deadline, arabic: arabic),
            body: NotificationText.body(
              deadline,
              arabic ? 'الموعد الآن' : 'Due now',
              arabic: arabic,
            ),
            when: deadline.due,
            payload: deadline.stableKey,
          ),
        );
      }
    }

    // Schedule upcoming notifications first; Android has a finite pending
    // notification capacity and an overflowing list should not erase the
    // soonest alerts.
    pending.sort((a, b) => a.when.compareTo(b.when));
    await _plugin.cancelAll();
    for (final reminder in pending.take(400)) {
      await _scheduleOne(
        id: reminder.id,
        title: reminder.title,
        body: reminder.body,
        when: reminder.when,
        payload: reminder.payload,
        scheduleMode: scheduleMode,
      );
    }

    // cancelAll above also dropped the end of a running focus session.
    try {
      final timer = await PomodoroState.load();
      if (timer?.endsAt?.isAfter(DateTime.now()) ?? false) {
        await schedulePomodoro(timer!, requestPermissions: false);
      }
    } catch (_) {
      // The timer must never make deadline reminders look broken.
    }
  }

  static const _pomodoroId = 2147483001;

  static Future<void> schedulePomodoro(
    PomodoroState state, {
    bool requestPermissions = true,
  }) async {
    final end = state.endsAt;
    if (end == null) return;
    await init(requestPermissions: requestPermissions);
    if (!end.isAfter(DateTime.now())) return;
    await _scheduleOne(
      id: _pomodoroId,
      title: NotificationText.pomodoroTitle(state),
      body: NotificationText.pomodoroBody(state),
      when: end,
      payload: 'pomodoro',
      scheduleMode: await _scheduleMode(),
    );
  }

  static Future<void> cancelPomodoro() async {
    await init(requestPermissions: false);
    await _plugin.cancel(id: _pomodoroId);
  }

  /// Android may delay an inexact alarm by minutes. While the app is running,
  /// replace one that has not fired yet with an immediate alert.
  static Future<void> finishPomodoro(PomodoroState state) async {
    await init(requestPermissions: false);
    final pending = await _plugin.pendingNotificationRequests();
    if (!pending.any((request) => request.id == _pomodoroId)) return;
    await _plugin.cancel(id: _pomodoroId);
    await _plugin.show(
      id: _pomodoroId,
      title: NotificationText.pomodoroTitle(state),
      body: NotificationText.pomodoroBody(state),
      notificationDetails: _details(),
    );
  }

  static Future<AndroidScheduleMode> _scheduleMode() async {
    try {
      final exact = await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.canScheduleExactNotifications();
      if (exact ?? false) return AndroidScheduleMode.exactAllowWhileIdle;
    } catch (_) {
      // OEM-specific failures must not block inexact reminder scheduling.
    }
    return AndroidScheduleMode.inexactAllowWhileIdle;
  }

  static Future<void> _scheduleOne({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    required String payload,
    required AndroidScheduleMode scheduleMode,
  }) async {
    Future<void> schedule(AndroidScheduleMode mode) => _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: reminderScheduledInstant(when),
      notificationDetails: _details(),
      payload: payload,
      androidScheduleMode: mode,
    );
    try {
      await schedule(scheduleMode);
    } on PlatformException {
      if (scheduleMode == AndroidScheduleMode.inexactAllowWhileIdle) rethrow;
      await schedule(AndroidScheduleMode.inexactAllowWhileIdle);
    }
  }

  static int _stableId(String value) {
    // Deterministic 31-bit FNV-1a hash so the same Moodle UID maps to the
    // same Android notification ID across syncs and app restarts.
    var hash = 0x811c9dc5;
    for (final byte in value.codeUnits) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  static Future<void> showTest({bool arabic = false}) async {
    await prepareDateFormatting();
    await init(requestPermissions: true);
    if (await notificationsEnabled() == false) {
      throw StateError('Android notifications are disabled');
    }
    await _plugin.show(
      id: 2147483000,
      title: NotificationText.testTitle(arabic: arabic),
      body: NotificationText.testBody(arabic: arabic),
      notificationDetails: _details(),
    );
  }
}

class _ScheduledReminder {
  const _ScheduledReminder({
    required this.id,
    required this.title,
    required this.body,
    required this.when,
    required this.payload,
  });

  final int id;
  final String title;
  final String body;
  final DateTime when;
  final String payload;
}
