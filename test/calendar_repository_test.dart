import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:moodle_reminder/models/deadline.dart';
import 'package:moodle_reminder/services/calendar_repository.dart';
import 'package:moodle_reminder/services/unified_changes.dart';

class _ChunkedCalendarClient extends http.BaseClient {
  _ChunkedCalendarClient(this.chunks);
  final List<List<int>> chunks;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(Stream<List<int>>.fromIterable(chunks), 200);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final saved = <String, String>{};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    saved.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final key = args['key'] as String?;
          if (call.method == 'read') return saved[key];
          if (call.method == 'write') saved[key!] = args['value'] as String;
          if (call.method == 'delete') saved.remove(key);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'calendar and study mutations publish automatic unified-sync changes',
    () async {
      final events = unifiedChanges.stream.take(4).toList();
      final repository = CalendarRepository();
      await repository.saveCalendarUrl(
        'https://moodle.example.edu/calendar.ics',
      );
      await repository.saveManualDeadlines([
        Deadline(uid: 'manual', title: 'Homework', due: DateTime.utc(2030)),
      ]);
      await repository.saveReminderOffsets([24, 6, 1]);
      await repository.saveLocale('ar');
      expect(await events, hasLength(4));
    },
  );

  test('late calendar response never writes into a switched account', () async {
    final prefs = await SharedPreferences.getInstance();
    const key = 'oracle_auto_sync_account_id_v1';
    await prefs.setString(key, 'A');
    final client = MockClient((_) async {
      await prefs.setString(key, 'B');
      return http.Response(
        'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:a-only\n'
        'SUMMARY:Private\nDTSTART:20300504T100000Z\nEND:VEVENT\nEND:VCALENDAR',
        200,
      );
    });
    addTearDown(client.close);
    final repo = CalendarRepository(client: client);
    await expectLater(
      repo.sync(calendarUrl: 'https://example.org/calendar.ics'),
      throwsA(
        isA<CalendarSyncException>().having(
          (e) => e.message,
          'message',
          contains('source changed'),
        ),
      ),
    );
    expect(await repo.loadCalendarUrl(), isNull);
    expect(await repo.loadCachedDeadlines(), isEmpty);
  });

  test('private Moodle feeds require HTTPS before any network request', () async {
    var requested = false;
    final client = MockClient((request) async {
      requested = true;
      return http.Response('BEGIN:VCALENDAR\\nEND:VCALENDAR', 200);
    });
    final repository = CalendarRepository(client: client);
    const insecure =
        'http://moodle.example.edu/calendar/export_execute.php?authtoken=private';

    await expectLater(
      repository.saveCalendarUrl(insecure),
      throwsA(isA<CalendarSyncException>()),
    );
    await expectLater(
      repository.addAdditionalCalendarUrl(insecure),
      throwsA(isA<CalendarSyncException>()),
    );
    await expectLater(
      repository.sync(calendarUrl: insecure),
      throwsA(isA<CalendarSyncException>()),
    );
    expect(requested, isFalse);
    client.close();
  });

  test(
    'cached overdue and upcoming assignments survive offline loading',
    () async {
      final now = DateTime.now();
      final past = Deadline(
        uid: 'past',
        title: 'Late assignment',
        due: now.subtract(const Duration(days: 1)),
      );
      final future = Deadline(
        uid: 'future',
        title: 'Upcoming quiz',
        due: now.add(const Duration(days: 1)),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'deadline_cache_v2',
        jsonEncode([future.toJson(), past.toJson()]),
      );

      final restored = await CalendarRepository().loadCachedDeadlines();
      expect(restored.map((d) => d.uid).toList(), ['past', 'future']);
    },
  );

  test(
    'per-task overrides are saved, restored and cleared on disconnect',
    () async {
      final repository = CalendarRepository();
      await repository.saveTaskReminderOffsets({
        'assignment-id': [24, 6],
        'no-early-alerts': [],
      });

      final restored = await repository.loadTaskReminderOffsets();
      expect(restored['assignment-id'], [24, 6]);
      expect(restored['no-early-alerts'], isEmpty);

      await repository.clearCachedCalendarData();
      expect(await repository.loadTaskReminderOffsets(), isEmpty);
    },
  );

  test('global reminder selection remains disabled after restart', () async {
    final repository = CalendarRepository();
    await repository.saveReminderOffsets([]);
    expect(await CalendarRepository().loadReminderOffsets(), isEmpty);
  });

  test(
    'invalid saved offsets do not silently re-enable early alerts',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('reminder_offsets_hours', ['invalid', '-2']);
      expect(await CalendarRepository().loadReminderOffsets(), isEmpty);
    },
  );

  test('missing reminder preferences retain safe defaults', () async {
    expect(await CalendarRepository().loadReminderOffsets(), [24, 6, 1]);
  });

  test(
    'sync prefers custom period and preserves original stored URL',
    () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:custom-1\n'
          'SUMMARY:Custom period assignment\nDTSTART:20300504T100000Z\n'
          'END:VEVENT\nEND:VCALENDAR',
          200,
        );
      });
      final repository = CalendarRepository(client: client);
      const original =
          'https://moodle.example.edu/calendar/export_execute.php'
          '?userid=7&authtoken=secret&preset_time=monthnow';
      final values = await repository.sync(calendarUrl: original);
      expect(values.single.uid, 'custom-1');
      expect(requests.length, 1);
      expect(requests.single.queryParameters['preset_time'], 'custom');
      expect(await repository.loadCalendarUrl(), original);
      client.close();
    },
  );

  test('failed custom period retries original export', () async {
    final periods = <String?>[];
    final client = MockClient((request) async {
      final period = request.url.queryParameters['preset_time'];
      periods.add(period);
      if (period == 'custom') return http.Response('Bad request', 400);
      return http.Response(
        'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:original-1\n'
        'SUMMARY:Original period assignment\nDTSTART:20300504T100000Z\n'
        'END:VEVENT\nEND:VCALENDAR',
        200,
      );
    });
    final repository = CalendarRepository(client: client);
    final values = await repository.sync(
      calendarUrl:
          'https://moodle.example.edu/calendar/export_execute.php'
          '?userid=7&authtoken=secret&preset_time=monthnow',
    );
    expect(periods, ['custom', 'monthnow']);
    expect(values.single.uid, 'original-1');
    client.close();
  });

  test(
    'both export failures retain offline cache and report failure',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('deadline_cache_v2', 'existing-cache');
      final periods = <String?>[];
      final client = MockClient((request) async {
        periods.add(request.url.queryParameters['preset_time']);
        return http.Response('Invalid authentication', 200);
      });
      final repository = CalendarRepository(client: client);
      await expectLater(
        repository.sync(
          calendarUrl:
              'https://moodle.example.edu/calendar/export_execute.php'
              '?authtoken=secret&preset_time=monthnow',
        ),
        throwsA(isA<CalendarSyncException>()),
      );
      expect(periods, ['custom', 'monthnow']);
      expect(prefs.getString('deadline_cache_v2'), 'existing-cache');
      client.close();
    },
  );

  test('sync retains old events outside current export window', () async {
    final prefs = await SharedPreferences.getInstance();
    final historical = Deadline(
      uid: 'old-assignment',
      title: 'Last semester assignment',
      due: DateTime.utc(2024, 2, 1),
    );
    await prefs.setString(
      'deadline_cache_v2',
      jsonEncode([historical.toJson()]),
    );
    final client = MockClient(
      (request) async => http.Response('BEGIN:VCALENDAR\nEND:VCALENDAR', 200),
    );
    final repository = CalendarRepository(client: client);
    final values = await repository.sync(
      calendarUrl: 'https://moodle.example.edu/calendar.ics',
    );
    expect(values.map((value) => value.uid), contains('old-assignment'));
    expect(
      (await repository.loadCachedDeadlines()).single.uid,
      'old-assignment',
    );
    client.close();
  });

  test('fresh version replaces historical event without duplication', () async {
    final prefs = await SharedPreferences.getInstance();
    final historical = Deadline(
      uid: 'revised-event',
      title: 'Old title',
      due: DateTime.utc(2024, 2, 1),
    );
    await prefs.setString(
      'deadline_cache_v2',
      jsonEncode([historical.toJson()]),
    );
    final client = MockClient(
      (request) async => http.Response(
        'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:revised-event\n'
        'SUMMARY:Updated title\nDTSTART:20300504T100000Z\n'
        'END:VEVENT\nEND:VCALENDAR',
        200,
      ),
    );
    final repository = CalendarRepository(client: client);
    final values = await repository.sync(
      calendarUrl: 'https://moodle.example.edu/calendar.ics',
    );
    expect(values, hasLength(1));
    expect(values.single.title, 'Updated title');
    expect(values.single.due.year, 2030);
    client.close();
  });

  test(
    'future items missing from a successful export are not archived',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final future = Deadline(
        uid: 'removed-future',
        title: 'No longer in feed',
        due: DateTime.now().add(const Duration(days: 20)),
      );
      await prefs.setString('deadline_cache_v2', jsonEncode([future.toJson()]));
      final client = MockClient(
        (request) async => http.Response('BEGIN:VCALENDAR\nEND:VCALENDAR', 200),
      );
      final repository = CalendarRepository(client: client);
      final values = await repository.sync(
        calendarUrl: 'https://moodle.example.edu/calendar.ics',
      );
      expect(values, isEmpty);
      client.close();
    },
  );

  test('HTTP sync failure preserves offline deadlines and timestamp', () async {
    final prefs = await SharedPreferences.getInstance();
    final deadline = Deadline(
      uid: 'cached',
      title: 'Saved quiz',
      due: DateTime.utc(2030, 1, 15),
    );
    final cached = jsonEncode([deadline.toJson()]);
    const lastSync = '2026-10-01T10:00:00.000';
    await prefs.setString('deadline_cache_v2', cached);
    await prefs.setString('last_sync_at', lastSync);

    final client = MockClient((request) async => http.Response('Offline', 503));
    final repository = CalendarRepository(client: client);

    await expectLater(
      repository.sync(calendarUrl: 'https://moodle.example/calendar.ics'),
      throwsA(isA<CalendarSyncException>()),
    );
    expect(prefs.getString('deadline_cache_v2'), cached);
    expect(prefs.getString('last_sync_at'), lastSync);
    expect((await repository.loadCachedDeadlines()).single.uid, 'cached');
    client.close();
  });

  test(
    'Moodle maintenance keeps saved deadlines and the last good sync',
    () async {
      const url =
          'https://moodle.example/calendar/export_execute.php'
          '?authtoken=synthetic&time=week';
      const maintenance =
          '<!DOCTYPE html><html lang="ar"><head>'
          '<title>Synthetic university portal</title></head>'
          '<body id="page-maintenance-message"><h2>قيد الصيانة</h2></body></html>';
      var available = true;
      final requested = <Uri>[];
      final client = MockClient((request) async {
        requested.add(request.url);
        return available
            ? http.Response(
                'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:saved\n'
                'SUMMARY:Saved quiz\nDTSTART:20300504T100000Z\n'
                'END:VEVENT\nEND:VCALENDAR',
                200,
              )
            : http.Response(
                maintenance,
                503,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
      });
      addTearDown(client.close);
      final repository = CalendarRepository(client: client);
      await repository.sync(calendarUrl: url);
      final lastSync = await repository.loadLastSync();
      expect(lastSync, isNotNull);
      requested.clear();
      available = false;

      await expectLater(
        repository.sync(),
        throwsA(
          isA<MoodleMaintenanceException>().having(
            (exception) => exception.message,
            'message',
            'Moodle is currently under maintenance.',
          ),
        ),
      );
      expect(requested, hasLength(1));
      expect(requested.single.queryParameters['preset_time'], 'custom');
      expect(await repository.loadCalendarUrl(), url);
      expect(await repository.loadLastSync(), lastSync);
      expect((await repository.loadCachedDeadlines()).single.uid, 'saved');
    },
  );

  test('invalid iCalendar response preserves previous cache', () async {
    final prefs = await SharedPreferences.getInstance();
    final deadline = Deadline(
      uid: 'persist',
      title: 'Offline assignment',
      due: DateTime.utc(2030, 2, 1),
    );
    final cached = jsonEncode([deadline.toJson()]);
    await prefs.setString('deadline_cache_v2', cached);

    final client = MockClient(
      (request) async => http.Response('<html>Login</html>', 200),
    );
    final repository = CalendarRepository(client: client);

    await expectLater(
      repository.sync(calendarUrl: 'https://moodle.example/calendar.ics'),
      throwsA(isA<CalendarSyncException>()),
    );
    expect(prefs.getString('deadline_cache_v2'), cached);
    client.close();
  });

  test('HTTP 200 Moodle invalid authentication is reported safely', () async {
    final client = MockClient((request) async {
      return http.Response('Invalid authentication', 200);
    });
    final repository = CalendarRepository(client: client);
    await expectLater(
      repository.sync(calendarUrl: 'https://moodle.example/calendar.ics'),
      throwsA(
        isA<CalendarSyncException>().having(
          (exception) => exception.message,
          'message',
          contains('rejected the private calendar authorization'),
        ),
      ),
    );
    client.close();
  });

  test('calendar response decodes UTF-8', () async {
    final bytes = utf8.encode(
      '\uFEFFBEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:arabic-1\n'
      'SUMMARY:واجب جامعي\nDTSTART:20300504T100000Z\n'
      'END:VEVENT\nEND:VCALENDAR',
    );
    final client = MockClient((request) async {
      return http.Response.bytes(
        bytes,
        200,
        headers: {'content-type': 'text/plain'},
      );
    });
    final repository = CalendarRepository(client: client);
    final deadlines = await repository.sync(
      calendarUrl: 'https://moodle.example/calendar.ics',
    );
    expect(deadlines.single.title, 'واجب جامعي');
    client.close();
  });

  test('Moodle disabled calendar export reports specific error', () async {
    final client = MockClient((request) async {
      return http.Response('no export', 200);
    });
    final repository = CalendarRepository(client: client);
    await expectLater(
      repository.sync(calendarUrl: 'https://moodle.example/calendar.ics'),
      throwsA(
        isA<CalendarSyncException>().having(
          (exception) => exception.message,
          'message',
          contains('disabled by the university server'),
        ),
      ),
    );
    client.close();
  });

  test('truncated calendar does not replace cached deadlines', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('deadline_cache_v2', 'previous-cache');
    final client = MockClient(
      (request) async => http.Response('BEGIN:VCALENDAR\nBEGIN:VEVENT', 200),
    );
    final repository = CalendarRepository(client: client);
    await expectLater(
      repository.sync(calendarUrl: 'https://moodle.example/calendar.ics'),
      throwsA(isA<CalendarSyncException>()),
    );
    expect(prefs.getString('deadline_cache_v2'), 'previous-cache');
    client.close();
  });

  test('HTML-wrapped calendar does not replace cache', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('deadline_cache_v2', 'previous-cache');
    final client = MockClient(
      (request) async =>
          http.Response('<html>BEGIN:VCALENDAR\nEND:VCALENDAR</html>', 200),
    );
    final repository = CalendarRepository(client: client);
    await expectLater(
      repository.sync(calendarUrl: 'https://moodle.example/calendar.ics'),
      throwsA(isA<CalendarSyncException>()),
    );
    expect(prefs.getString('deadline_cache_v2'), 'previous-cache');
    client.close();
  });

  test(
    'manual tasks persist with priority without affecting Moodle cache',
    () async {
      final repository = CalendarRepository();
      final manual = Deadline(
        uid: 'manual-1',
        title: 'Study chemistry',
        due: DateTime.utc(2030, 4, 1),
        priority: 3,
      );
      await repository.saveManualDeadlines([manual]);
      final restored = await CalendarRepository().loadManualDeadlines();
      expect(restored.single.title, 'Study chemistry');
      expect(restored.single.priority, 3);
      expect(await repository.loadCachedDeadlines(), isEmpty);
      await repository.clearCachedCalendarData();
      expect((await repository.loadManualDeadlines()).single.uid, 'manual-1');
    },
  );

  test('invalid manual task storage is handled safely', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('manual_deadlines_v1', 'not-json');
    expect(await CalendarRepository().loadManualDeadlines(), isEmpty);
  });

  test('priority defaults for legacy Moodle tasks', () {
    final deadline = Deadline.fromJson({
      'uid': 'legacy',
      'title': 'Old task',
      'due': '2030-01-01T10:00:00.000',
    });
    expect(deadline.priority, 1);
  });

  test('failed extra feed keeps cached deadlines', () async {
    final prefs = await SharedPreferences.getInstance();
    final cached = Deadline(
      uid: 'cached-extra',
      title: 'Previously downloaded assignment',
      due: DateTime.utc(2030, 5, 3),
    );
    await prefs.setString('deadline_cache_v2', jsonEncode([cached.toJson()]));
    final client = MockClient((request) async {
      if (request.url.host == 'secondary.example') {
        return http.Response('Unavailable', 503);
      }
      return http.Response(
        'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:primary-1\n'
        'SUMMARY:Primary deadline\nDTSTART:20300504T100000Z\n'
        'END:VEVENT\nEND:VCALENDAR',
        200,
      );
    });
    final repository = CalendarRepository(client: client);
    final deadlines = await repository.sync(
      calendarUrl: 'https://primary.example/calendar.ics',
      additionalCalendarUrls: ['https://secondary.example/calendar.ics'],
    );
    expect(deadlines.length, 2);
    expect(deadlines.any((value) => value.uid == 'cached-extra'), isTrue);
    expect(deadlines.any((value) => value.uid == 'primary-1'), isTrue);
    expect(repository.lastSyncWarning, isNotNull);
    client.close();
  });

  test('additional calendar rejects non-HTTP URLs before storage', () async {
    final repository = CalendarRepository();
    await expectLater(
      repository.addAdditionalCalendarUrl('javascript:alert(1)'),
      throwsA(isA<CalendarSyncException>()),
    );
    await expectLater(
      repository.addAdditionalCalendarUrl('file:///private/calendar.ics'),
      throwsA(isA<CalendarSyncException>()),
    );
  });

  test('invalid persisted override data falls back to empty', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('task_reminder_offsets_v1', '{oops');
    expect(await CalendarRepository().loadTaskReminderOffsets(), isEmpty);
  });

  test(
    'chunked oversized Moodle response is stopped before full buffering',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('deadline_cache_v2', 'previous-cache');
      final limit = CalendarRepository.maxCalendarResponseBytes;
      final client = _ChunkedCalendarClient([
        List<int>.filled(limit, 65),
        [65],
      ]);
      final repository = CalendarRepository(client: client);
      await expectLater(
        repository.sync(calendarUrl: 'https://moodle.example/calendar.ics'),
        throwsA(
          isA<CalendarSyncException>().having(
            (error) => error.message,
            'message',
            contains('5 MiB safety limit'),
          ),
        ),
      );
      expect(prefs.getString('deadline_cache_v2'), 'previous-cache');
      client.close();
    },
  );
}
