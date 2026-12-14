import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moodle_reminder/app_controller.dart';
import 'package:moodle_reminder/models/deadline.dart';
import 'package:moodle_reminder/models/task_step.dart';
import 'package:moodle_reminder/services/calendar_repository.dart';
import 'package:moodle_reminder/services/local_course_library.dart';
import 'package:moodle_reminder/services/oracle_account_client.dart';
import 'package:moodle_reminder/services/oracle_account_session_store.dart';
import 'package:moodle_reminder/services/oracle_automatic_sync.dart';
import 'package:moodle_reminder/services/task_plan_repository.dart';
import 'package:moodle_reminder/services/unified_backup_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'offline refresh, reconnect and revision conflict preserve local data',
    () async {
      const accountId = 'b60cfadd-a659-48d3-a238-8b8ccf796632';
      const otherId = 'a7251b22-dced-4227-b3b7-cd39924de0ce';
      final now = DateTime.now().toUtc();
      final local = Deadline(uid: 'local', title: 'Local task', due: now);
      final cached = Deadline(uid: 'cached', title: 'Calendar', due: now);
      final remote = Deadline(uid: 'remote', title: 'Remote task', due: now);
      final plan = TaskPlan(
        deadlineId: local.uid,
        steps: [TaskStep(id: 'review', title: 'Review', scheduledFor: now)],
      );
      SharedPreferences.setMockInitialValues({
        OracleAutomaticSync.accountKey: accountId,
        'deadline_cache_v2': jsonEncode([cached.toJson()]),
      });
      FlutterSecureStorage.setMockInitialValues({});
      final repo = CalendarRepository();
      final controller = AppController(repo, reminderScheduler: () async {})
        ..initialized = true
        ..manualDeadlines = [local];
      addTearDown(controller.dispose);
      await repo.saveManualDeadlines([local]);
      const plans = TaskPlanRepository();
      await plans.save(plan);
      final directory = await Directory.systemTemp.createTemp(
        'masari-library-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final library = LocalCourseLibrary(directory);
      await library.save(const [LocalCourse(id: 'course', name: 'Library')]);

      final store = OracleAccountSessionStore();
      final absolute = now.add(const Duration(days: 60));
      final oldToken = 'msr_${'a' * 64}';
      final newToken = 'msr_${'b' * 64}';
      final initial = OracleAccountSession(
        oldToken,
        now.subtract(const Duration(minutes: 1)),
        accountId: accountId,
        refreshToken: 'msrr_${'c' * 64}',
        refreshExpiresAt: now.add(const Duration(days: 28)),
        absoluteExpiresAt: absolute,
      );
      final renewed = OracleAccountSession(
        newToken,
        now.add(const Duration(minutes: 15)),
        accountId: accountId,
        refreshToken: 'msrr_${'d' * 64}',
        refreshExpiresAt: now.add(const Duration(days: 30)),
        absoluteExpiresAt: absolute,
      );
      await store.write(
        OracleAccountState(deviceKey: 'e' * 64, session: initial),
      );

      var networkAvailable = false;
      var reads = 0;
      final revisions = <String>[];
      final httpClient = MockClient((request) async {
        if (!networkAvailable) throw http.ClientException('offline');
        if (request.url.path == '/v1/auth/refresh') {
          return http.Response(jsonEncode(renewed.toJson()), 200);
        }
        if (request.url.path == '/v1/auth/logout') {
          return http.Response('{"status":"signed_out"}', 200);
        }
        expect(request.url.path, '/v1/backups/unified');
        expect(request.headers['authorization'], 'Bearer $newToken');
        if (request.method == 'GET') {
          reads++;
          final body = {
            'revision': reads,
            'data': {
              ...UnifiedBackupCodec.empty(),
              'manualTasks': reads == 1 ? [] : [remote.toJson()],
            },
          };
          return http.Response(jsonEncode(body), 200);
        }
        revisions.add(request.headers['x-backup-revision']!);
        return http.Response('{}', revisions.length == 1 ? 409 : 200);
      });
      addTearDown(httpClient.close);
      final client = OracleAccountClient(
        sessions: store,
        client: httpClient,
        endpoint: Uri.https('accounts.example.com'),
        googleIdentityToken: () async => fail('automatic sync invoked Google'),
      );
      final sync = OracleAutomaticSync(
        controller,
        account: client,
        library: library,
      )..enabled = true;
      addTearDown(sync.dispose);

      await sync.sync();
      expect(reads, 0);
      expect((await repo.loadManualDeadlines()).single.uid, local.uid);
      networkAvailable = true;
      await sync.sync();
      expect(revisions, ['1', '2']);
      expect(
        (await repo.loadManualDeadlines()).map((task) => task.uid),
        containsAll([local.uid, remote.uid]),
      );

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(OracleAutomaticSync.accountKey, otherId);
      await sync.sync();
      expect(reads, 2);
      await client.signOut();
      expect((await plans.load(local.uid))?.steps.single.id, 'review');
      expect((await library.load()).single.id, 'course');
      expect((await repo.loadCachedDeadlines()).single.uid, cached.uid);
      expect(await client.currentSession(), isNull);
    },
  );
}
