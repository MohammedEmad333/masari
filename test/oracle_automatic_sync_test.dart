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
import 'package:moodle_reminder/services/moodle_api_credentials_store.dart';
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
  test(
    'first sync imports personal once, then restores on a clean install and propagates deletion',
    () async {
      const id = 'b60cfadd-a659-48d3-a238-8b8ccf796632';
      const url = 'https://moodle.example.org/ics?authtoken=fake';
      final now = DateTime.now().toUtc();
      final old = Deadline(uid: 'old', title: 'مهمة قديمة', due: now);
      final local = Deadline(uid: 'new', title: 'مهمة جديدة', due: now);
      Map<String, dynamic>? cloud;
      var revision = 0, personalReads = 0;
      final httpClient = MockClient((request) async {
        http.Response respond(Object body) =>
            http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
        if (request.url.path == '/v1/backups/personal') {
          personalReads++;
          expect(request.method, 'GET');
          return respond({
            'revision': 1,
            'data': {
              'schema': 1,
              'manualTasks': [old.toJson()],
              'plans': [],
            },
          });
        }
        expect(request.url.path, '/v1/backups/unified');
        if (request.method == 'GET') {
          return cloud == null
              ? http.Response('{"error":"backup_not_found"}', 404)
              : respond({'revision': revision, 'data': cloud});
        }
        expect(request.method, 'PUT');
        expect(request.headers['x-backup-revision'], '$revision');
        expect(request.body, isNot(contains('msr_')));
        cloud = jsonDecode(utf8.decode(request.bodyBytes))['data'];
        return respond({'revision': ++revision});
      });
      addTearDown(httpClient.close);
      Future<OracleAutomaticSync> install() async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final store = OracleAccountSessionStore();
        await store.write(
          OracleAccountState(
            deviceKey: 'e' * 64,
            session: OracleAccountSession(
              'msr_${'a' * 64}',
              now.add(const Duration(minutes: 15)),
              accountId: id,
              refreshToken: 'msrr_${'b' * 64}',
              refreshExpiresAt: now.add(const Duration(days: 30)),
              absoluteExpiresAt: now.add(const Duration(days: 90)),
            ),
          ),
        );
        final dir = await Directory.systemTemp.createTemp();
        addTearDown(() => dir.delete(recursive: true));
        final controller = AppController(
          CalendarRepository(),
          reminderScheduler: () async {},
        )..initialized = true;
        addTearDown(controller.dispose);
        final sync = OracleAutomaticSync(
          controller,
          library: LocalCourseLibrary(dir),
          account: OracleAccountClient(
            client: httpClient,
            sessions: store,
            endpoint: Uri.https('accounts.example.org'),
            googleIdentityToken: () async => fail('unexpected Google UI'),
          ),
        );
        addTearDown(sync.dispose);
        return sync..enabled = true;
      }

      final first = await install();
      final repo = CalendarRepository();
      await repo.saveManualDeadlines([local]);
      await repo.saveCalendarUrl(url);
      await repo.saveReminderOffsets([12, 1]);
      await first.sync();
      expect(first.status.value, CloudState.synced);
      expect(revision, 1);
      final second = await install();
      await second.sync();
      expect(second.status.value, CloudState.synced);
      expect(
        second.controller.manualDeadlines.map((e) => e.title),
        containsAll([old.title, local.title]),
      );
      expect(second.controller.reminderOffsets, [12, 1]);
      expect(await repo.loadCalendarUrl(), url);
      expect(revision, 1);
      await repo.saveManualDeadlines([local]);
      await second.sync();
      expect(revision, 2);
      expect(cloud!['manualTasks'].single['uid'], 'new');
      await second.sync();
      expect(personalReads, 1);
      expect(revision, 2);
    },
  );

  group('server restored from an older copy', () {
    const id = 'b60cfadd-a659-48d3-a238-8b8ccf796632';
    final now = DateTime.utc(2027);
    Map<String, dynamic> task(String uid, [String? title]) =>
        Deadline(uid: uid, title: title ?? uid, due: now).toJson();
    Map<String, dynamic> cloudOf(List<Map<String, dynamic>> tasks) => {
      ...UnifiedBackupCodec.empty(),
      'manualTasks': tasks,
    };

    /// Syncs a device that last saved [base] at revision 5.
    Future<
      ({
        CloudState state,
        Map<String, String> local,
        Map<String, dynamic>? sent,
        Map<String, dynamic> base,
      })
    >
    run({
      required List<Map<String, dynamic>> base,
      required List<Map<String, dynamic>> local,
      required http.Response Function(http.Request) get,
    }) async {
      SharedPreferences.setMockInitialValues({
        OracleAutomaticSync.accountKey: id,
        'manual_deadlines_v1': jsonEncode(local),
      });
      FlutterSecureStorage.setMockInitialValues({
        'unified_base_$id': jsonEncode({
          'data': cloudOf(base),
          'revision': 5,
          'writeId': '5-aaaaaaaaaaaaaaaa',
          'time': now.toIso8601String(),
        }),
      });
      Map<String, dynamic>? sent;
      final client = MockClient((request) async {
        expect(request.url.path, '/v1/backups/unified');
        if (request.method == 'GET') {
          expect(request.headers['x-backup-base'], '5-aaaaaaaaaaaaaaaa');
          return get(request);
        }
        sent = jsonDecode(utf8.decode(request.bodyBytes))['data'];
        final next = int.parse(request.headers['x-backup-revision']!) + 1;
        return http.Response(
          jsonEncode({'revision': next, 'writeId': '$next-bbbbbbbbbbbbbbbb'}),
          200,
        );
      });
      addTearDown(client.close);
      final store = OracleAccountSessionStore();
      final time = DateTime.now().toUtc();
      await store.write(
        OracleAccountState(
          deviceKey: 'e' * 64,
          session: OracleAccountSession(
            'msr_${'a' * 64}',
            time.add(const Duration(minutes: 15)),
            accountId: id,
            refreshToken: 'msrr_${'b' * 64}',
            refreshExpiresAt: time.add(const Duration(days: 30)),
            absoluteExpiresAt: time.add(const Duration(days: 90)),
          ),
        ),
      );
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final repo = CalendarRepository();
      final controller = AppController(repo, reminderScheduler: () async {})
        ..initialized = true;
      addTearDown(controller.dispose);
      final sync = OracleAutomaticSync(
        controller,
        library: LocalCourseLibrary(dir),
        account: OracleAccountClient(
          client: client,
          sessions: store,
          endpoint: Uri.https('accounts.example.org'),
          googleIdentityToken: () async => fail('unexpected Google UI'),
        ),
      )..enabled = true;
      addTearDown(sync.dispose);
      await sync.sync();
      return (
        state: sync.status.value,
        local: {
          for (final t in await repo.loadManualDeadlines()) t.uid: t.title,
        },
        sent: sent,
        base:
            jsonDecode(
                  (await const FlutterSecureStorage().read(
                    key: 'unified_base_$id',
                  ))!,
                )
                as Map<String, dynamic>,
      );
    }

    http.Response Function(http.Request) server(
      int revision,
      List<Map<String, dynamic>>? tasks, {
      bool? baseKnown,
    }) =>
        (_) => http.Response(
          jsonEncode({
            'revision': revision,
            'data': tasks == null ? null : cloudOf(tasks),
            'writeId': '$revision-cccccccccccccccc',
            'baseKnown': ?baseKnown,
          }),
          200,
        );

    test('older revision keeps local items and newer local edits', () async {
      final result = await run(
        base: [task('old', 'edited'), task('new')],
        local: [task('old', 'edited'), task('new')],
        get: server(3, [task('old'), task('elsewhere')]),
      );
      expect(result.state, CloudState.synced);
      expect(result.local, {
        'old': 'edited',
        'new': 'new',
        'elsewhere': 'elsewhere',
      });
      expect(result.sent!['manualTasks'], hasLength(3));
      expect(result.base['revision'], 4);
      expect(result.base['writeId'], '4-bbbbbbbbbbbbbbbb');
    });

    test('disconnected Moodle and default settings stay that way', () async {
      final result = await run(
        base: [task('a')],
        local: [task('a')],
        get: (_) => http.Response(
          jsonEncode({
            'revision': 3,
            'data': {
              ...cloudOf([task('a')]),
              'theme': 'dark',
              'moodle': {'server': 'https://moodle.example', 'token': 'old'},
            },
          }),
          200,
        ),
      );
      expect(result.state, CloudState.synced);
      expect(result.sent!['moodle'], isNull);
      expect(result.sent!['theme'], 'system');
      expect(
        await const FlutterSecureStorage().read(
          key: MoodleApiCredentialsStore.storageKey,
        ),
        isNull,
      );
    });

    test('server already pushed past this device loses nothing', () async {
      final result = await run(
        base: [task('old'), task('new')],
        local: [task('old'), task('new')],
        get: server(9, [task('old'), task('other')], baseKnown: false),
      );
      expect(result.state, CloudState.synced);
      expect(result.local.keys, containsAll(['old', 'new', 'other']));
      expect(result.base['revision'], 10);
    });

    test('backup missing or deleted in the older copy keeps local', () async {
      for (final get in [
        (http.Request _) => http.Response('{"error":"backup_not_found"}', 404),
        server(2, null, baseKnown: false),
      ]) {
        final result = await run(
          base: [task('a')],
          local: [task('a')],
          get: get,
        );
        expect(result.state, CloudState.synced);
        expect(result.local.keys, ['a']);
        expect(result.sent!['manualTasks'], hasLength(1));
      }
    });

    test('normal deletions still propagate', () async {
      for (final known in [true, null]) {
        final result = await run(
          base: [task('a'), task('b')],
          local: [task('a'), task('b')],
          get: server(6, [task('a')], baseKnown: known),
        );
        expect(result.state, CloudState.synced);
        expect(result.local.keys, ['a']);
        expect(result.sent, isNull);
        expect(result.base['writeId'], '6-cccccccccccccccc');
      }
    });

    test('older server without the endpoint changes nothing', () async {
      final result = await run(
        base: [task('a')],
        local: [task('a')],
        get: (_) => http.Response('{"error":"not_found"}', 404),
      );
      expect(result.state, CloudState.failed);
      expect(result.local.keys, ['a']);
      expect(result.sent, isNull);
      expect(result.base['revision'], 5);
    });
  });
}
