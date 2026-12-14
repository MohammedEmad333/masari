import 'dart:ui' show IsolateNameServer;
import 'package:flutter/widgets.dart';
import '../app_controller.dart';
import 'oracle_automatic_sync.dart';
import 'oracle_account_client.dart';
import 'unified_workspace.dart';
import 'package:workmanager/workmanager.dart';

import 'calendar_repository.dart';
import 'deadline_collection.dart';
import 'notification_service.dart';

const _backgroundTaskName = 'moodle-calendar-sync';
const _backgroundUniqueName = 'moodle-calendar-periodic-sync';

@pragma('vm:entry-point')
void callbackDispatcher() {
  WidgetsFlutterBinding.ensureInitialized();
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName != _backgroundTaskName) return true;

    try {
      final repository = CalendarRepository();

      // Reuse the UI isolate's session refresh queue while it is alive.
      final ui = IsolateNameServer.lookupPortByName(
        OracleAutomaticSync.workerPort,
      );
      if (ui != null) {
        ui.send(null);
        return true;
      }
      await UnifiedWorkspace.prepareStartup();
      await repository.migrateLegacyStorage();
      final account = OracleAccountClient();
      final controller = AppController(repository);
      final cloud = OracleAutomaticSync(controller, account: account);
      try {
        if (await account.hasStoredSession()) {
          await controller.initialize(restored: true);
          cloud.enabled = true;
          await cloud.sync();
        }
      } finally {
        cloud.dispose();
        controller.dispose();
      }
      if (await repository.loadCalendarUrl() == null) return true;

      final calendar = await repository.sync();
      // scheduleAll cancels all existing alarms before rescheduling.
      // Include every persisted deadline source or the six-hour worker would
      // inadvertently erase manual, API-only and session-based reminders.
      final deadlines = DeadlineCollection.combine(
        calendar: calendar,
        api: await repository.loadCachedApiDeadlines(),
        session: await repository.loadSessionDeadlines(),
        manual: await repository.loadManualDeadlines(),
      );
      final offsets = await repository.loadReminderOffsets();
      final completed = await repository.loadCompletedIds();
      final perTask = await repository.loadTaskReminderOffsets();
      await NotificationService.init(requestPermissions: false);
      await NotificationService.scheduleAll(
        deadlines,
        reminderOffsetsHours: offsets,
        completedIds: completed,
        taskReminderOffsets: perTask,
        arabic: (await repository.loadLocale()) == 'ar',
      );
      return true;
    } catch (_) {
      // The next periodic run will retry. Avoid an aggressive retry loop for
      // invalid or expired Moodle calendar tokens.
      return true;
    }
  });
}

class BackgroundSyncService {
  BackgroundSyncService._();

  static Future<void> initialize() async {
    await Workmanager().initialize(callbackDispatcher);
    await Workmanager().registerPeriodicTask(
      _backgroundUniqueName,
      _backgroundTaskName,
      frequency: const Duration(hours: 6),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      constraints: Constraints(
        networkType: NetworkType.connected,
        requiresBatteryNotLow: true,
      ),
    );
  }
}
