import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/models/deadline.dart';
import 'package:moodle_reminder/services/calendar_repository.dart';
import 'package:moodle_reminder/services/local_course_library.dart';
import 'package:moodle_reminder/services/moodle_api_credentials_store.dart';
import 'package:moodle_reminder/services/unified_backup_codec.dart';
import 'package:moodle_reminder/services/unified_workspace.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final empty = UnifiedBackupCodec.empty;
  final merge = UnifiedBackupCodec.merge;
  final task = Deadline(
    uid: 'a',
    title: 'واجب',
    due: DateTime.utc(2027),
  ).toJson();
  test('three-way deletion wins against offline edits in either direction', () {
    final base = empty()..['manualTasks'] = [task];
    final edit = empty()
      ..['manualTasks'] = [
        {...task, 'title': 'Offline'},
      ];
    expect(merge(base, edit, empty())['manualTasks'], isEmpty);
    expect(merge(base, empty(), edit)['manualTasks'], isEmpty);
    expect(merge(base, base, empty())['manualTasks'], isEmpty);
  });
  test('restored server copy never overrides default or cleared values', () {
    Map<String, dynamic> material(String title) => {
      'id': 'm',
      'title': title,
      'isLink': false,
      'value': '',
    };
    List courses(String title) => [
      {
        'id': 'c',
        'name': 'c',
        'chapters': [
          {
            'id': 'h',
            'name': 'h',
            'materials': [material(title)],
          },
        ],
      },
    ];
    final server = empty()
      ..addAll({
        'theme': 'dark',
        'locale': 'ar',
        'offline': true,
        'offsets': [1],
        'moodle': {'server': 'https://moodle.example', 'token': 'old'},
        'reminders': [
          {
            'id': 'a',
            'hours': [1],
          },
        ],
        'completed': ['a'],
        'manualTasks': [
          {...task, 'reminderMinutesBefore': 30, 'description': 'old'},
          {...task, 'uid': 'server'},
        ],
        'courses': courses('old'),
      });
    final device = empty()
      ..addAll({
        'reminders': [
          {
            'id': 'a',
            'hours': [24, 1],
          },
        ],
        'completed': ['b'],
        'manualTasks': [
          task,
          {...task, 'uid': 'device'},
        ],
        'courses': courses('new'),
      });
    final before = jsonEncode([server, device]);
    expect(UnifiedBackupCodec.mergeRestored(server, device), {
      ...device,
      'completed': ['a', 'b'],
      'manualTasks': [
        task,
        {...task, 'uid': 'server'},
        {...task, 'uid': 'device'},
      ],
    });
    expect(jsonEncode([server, device]), before);

    // Values set only on the device survive a copy that lacks them.
    final set = empty()
      ..addAll({
        'theme': 'dark',
        'moodle': {'server': 'https://moodle.example', 'token': 'new'},
        'manualTasks': [
          {...task, 'reminderMinutesBefore': 30},
        ],
      });
    expect(
      UnifiedBackupCodec.mergeRestored(empty()..['manualTasks'] = [task], set),
      set,
    );
  });
  test('independent step edits merge and a deleted step stays deleted', () {
    Snapshot step(String id) => {
      'id': id,
      'title': id,
      'scheduledFor': task['due'],
      'status': 'notStarted',
    };
    Snapshot plan(List steps) => empty()
      ..['plans'] = [
        {'deadlineId': 'a', 'steps': steps},
      ];
    final a = step('a'), b = step('b');
    final result = merge(
      plan([a, b]),
      plan([
        {...a, 'title': 'edited'},
      ]),
      plan([
        {...a, 'status': 'completed'},
        b,
        step('c'),
      ]),
    );
    expect(result['plans'].single['steps'], [
      {...a, 'title': 'edited', 'status': 'completed'},
      step('c'),
    ]);
  });
  test('legacy personal data is normalized without a calendar password', () {
    final upgraded = UnifiedBackupCodec.migratePersonal({
      'schema': 1,
      'manualTasks': [task],
      'plans': [],
    });
    expect(UnifiedBackupCodec.validate(upgraded)['manualTasks'], [task]);
  });
  test('unsupported fields, unsafe URIs and unknown schemas fail closed', () {
    for (final extra in [
      {'schema': 2},
      {'cookies': []},
      {'googleToken': 'x'},
      {'locale': true},
      {
        'calendars': [
          {'url': 'https://example.org/?sesskey=test', 'label': ''},
        ],
      },
      {
        'manualTasks': [task, task],
      },
    ]) {
      expect(
        () => UnifiedBackupCodec.validate({...empty(), ...extra}),
        throwsFormatException,
      );
    }
  });
  test(
    'guest, A and B are isolated, metadata restores without local paths',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'masari_account_oracle_session_token_v1': 'never-send',
        'cookie': 'private-cookie',
      });
      SharedPreferences.setMockInitialValues({
        'manual_deadlines_v1': jsonEncode([task]),
        'theme_mode': 'dark',
        'completed_deadline_ids': ['a'],
        'task_reminder_offsets_v1': '{"a":[2]}',
      });
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final library = LocalCourseLibrary(dir);
      await library.save(const [
        LocalCourse(
          id: 'c',
          name: 'Course',
          chapters: [
            CourseChapter(
              id: 'ch',
              name: 'Chapter',
              materials: [
                CourseMaterial(
                  id: 'pdf',
                  title: 'slides',
                  value: '/private/test.pdf',
                  isLink: false,
                ),
                CourseMaterial(
                  id: 'url',
                  title: 'link',
                  value: 'https://example.org/lesson',
                  isLink: true,
                ),
              ],
            ),
          ],
        ),
      ]);
      final repo = CalendarRepository();
      const url =
          'https://example.org/calendar/export_execute.php?authtoken=fake';
      await repo.saveCalendarUrl(url);
      await repo.addAdditionalCalendarUrl('$url-2');
      await repo.saveCalendarLabel('$url-2', 'Second');
      final credentials = MoodleApiCredentialsStore(
        const FlutterSecureStorage(),
      );
      await credentials.save(
        server: Uri.https('example.org'),
        token: 'test-token',
      );
      final w = UnifiedWorkspace(
        await SharedPreferences.getInstance(),
        library,
      );
      await w.switchTo('A');
      final cloud = await w.snapshot();
      expect(await w.read('original'), isNotNull);
      for (final secret in [
        'never-send',
        'private-cookie',
        '/private/test.pdf',
      ]) {
        expect(jsonEncode(cloud), isNot(contains(secret)));
      }
      await w.switchTo(UnifiedWorkspace.guest);
      expect(await w.snapshot(), empty());
      await w.switchTo('B');
      expect(await w.snapshot(), empty());
      expect(await credentials.load(), isNull);
      await w.switchTo('A');
      expect(await w.snapshot(), cloud);
      expect(
        (await library.load()).single.chapters.single.materials.first.value,
        '/private/test.pdf',
      );
      await library.save([]);
      await w.apply('A', cloud);
      expect(
        (await library.load()).single.chapters.single.materials.first.value,
        isEmpty,
      );
      expect(await repo.loadCalendarUrl(), url);
      expect(await repo.loadCalendarLabels(), {'$url-2': 'Second'});
      expect((await credentials.load())?.token, 'test-token');
      expect(await repo.loadTaskReminderOffsets(), {
        'a': [2],
      });
      expect(await repo.loadCompletedIds(), {'a'});
      expect(await w.snapshot(), cloud);
    },
  );

  test(
    'startup parks the previous account workspace when its session is gone',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({
        UnifiedWorkspace.ownerKey: 'account-a',
        'manual_deadlines_v1': jsonEncode([task]),
      });
      final prefs = await SharedPreferences.getInstance();
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final workspace = UnifiedWorkspace(prefs, LocalCourseLibrary(dir));

      await UnifiedWorkspace.prepareStartup(workspace: workspace);

      expect(workspace.owner, UnifiedWorkspace.guest);
      expect(prefs.getString('manual_deadlines_v1'), isNull);
      final parked = await workspace.read('workspace_account-a');
      expect(parked?['manual_deadlines_v1'], jsonEncode([task]));
    },
  );
}
