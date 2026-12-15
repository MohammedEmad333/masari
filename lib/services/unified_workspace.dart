import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_task_repository.dart';
import 'local_course_library.dart';
import 'moodle_api_credentials_store.dart';
import 'task_plan_repository.dart';
import 'oracle_account_session_store.dart';
import 'unified_backup_codec.dart';
import 'unified_changes.dart';

/// Only these existing stores form the active workspace. Auth, chat and
/// notification permissions are deliberately outside this allowlist.
class UnifiedWorkspace {
  UnifiedWorkspace(this.prefs, this.library);
  final SharedPreferences prefs;
  final LocalCourseLibrary library;
  static const _secure = FlutterSecureStorage();
  static const ownerKey = unifiedOwnerKey;
  static const _pending = 'unified_pending_v1';
  static const _feeds = 'moodle_calendar_sources_v1';
  static const _primary = 'moodle_calendar_url';
  static const _labels = 'moodle_calendar_labels_v1';
  static const _api = MoodleApiCredentialsStore.storageKey;
  static const _collections = {
    'manualTasks': 'manual_deadlines_v1',
    'calendarEvents': 'deadline_cache_v2',
    'apiEvents': 'moodle_api_deadline_cache_v1',
    'sessionEvents': 'moodle_session_events_v1',
    'groups': GroupTaskRepository.storageKey,
  };
  static const _plans = TaskPlanRepository.storageKey;
  static const _hours = 'reminder_offsets_hours';
  static const _tasks = 'task_reminder_offsets_v1';
  static const _done = 'completed_deadline_ids';
  static const _theme = 'theme_mode';
  static const _language = 'locale';
  static const _offline = 'offline_study_mode_v1';
  static const _last = 'last_sync_at';
  static const _secrets = [_primary, _feeds, _labels, _api];
  static final _keys = [
    ..._collections.values,
    _plans,
    _hours,
    _tasks,
    _done,
    _theme,
    _language,
    _offline,
    _last,
    'calendar_url',
    'deadline_cache',
  ];

  /// Replay an interrupted local install before reading any active data.
  static Future<void> prepareStartup({UnifiedWorkspace? workspace}) async {
    final prefs = workspace?.prefs ?? await SharedPreferences.getInstance();
    final pending = await _secure.containsKey(key: 'unified_$_pending');
    final id =
        (await OracleAccountSessionStore.shared.read()).session?.accountId;
    final target = id ?? guest;
    final previous = prefs.getString(ownerKey);
    if (!pending &&
        (previous == target || (id == null && previous == null))) {
      return;
    }
    final active =
        workspace ?? UnifiedWorkspace(prefs, await LocalCourseLibrary.open());
    await active.recover();
    if (active.owner != target) await active.switchTo(target);
  }

  String? get owner => prefs.getString(ownerKey);
  Future<Snapshot?> read(String key) async {
    final raw = await _secure.read(key: 'unified_$key');
    return raw == null ? null : jsonDecode(raw) as Snapshot;
  }

  Future<void> write(String key, Snapshot value) =>
      _secure.write(key: 'unified_$key', value: jsonEncode(value));

  Future<Snapshot> _capture() async => {
    for (final k in _keys) k: prefs.get(k),
    for (final k in _secrets) k: await _secure.read(key: k),
    'courses': [for (final c in await library.load()) c.toJson()],
  };

  Future<Snapshot> snapshot() async {
    final raw = await _capture();
    final labels = jsonDecode(raw[_labels] ?? '{}') as Map;
    final sources = <String>{
      if (raw[_primary] != null) raw[_primary],
      ...List<String>.from(jsonDecode(raw[_feeds] ?? '[]')),
    };
    final plans = jsonDecode(raw[_plans] ?? '{}') as Map;
    final reminders = jsonDecode(raw[_tasks] ?? '{}') as Map;
    return UnifiedBackupCodec.validate({
      'schema': 1,
      'calendars': [
        for (final url in sources) {'url': url, 'label': labels[url] ?? ''},
      ],
      for (final e in _collections.entries)
        e.key: jsonDecode(raw[e.value] ?? '[]'),
      'plans': plans.values.toList(),
      'reminders': [
        for (final k in reminders.keys) {'id': k, 'hours': reminders[k]},
      ],
      'completed': raw[_done] ?? [],
      'offsets':
          (raw[_hours] as List?)?.cast<String>().map(int.parse).toList() ??
          [24, 6, 1],
      'theme': raw[_theme] ?? 'system',
      'locale': raw[_language] ?? 'en',
      'offline': raw[_offline] ?? false,
      'moodle': jsonDecode(raw[_api] ?? 'null'),
      'courses': UnifiedBackupCodec.metadata([
        for (final c in raw['courses']) LocalCourse.fromJson(c),
      ]),
    });
  }

  Future<void> _install(Snapshot raw, String id) async {
    for (final k in _keys) {
      final v = raw[k];
      final ok = v == null
          ? await prefs.remove(k)
          : v is bool
          ? await prefs.setBool(k, v)
          : v is List
          ? await prefs.setStringList(k, List<String>.from(v))
          : await prefs.setString(k, v);
      if (!ok) throw StateError('Local write failed');
    }
    for (final k in _secrets) {
      if (raw[k] == null) {
        await _secure.delete(key: k);
      } else {
        await _secure.write(key: k, value: raw[k]);
      }
    }
    await library.save([
      for (final c in raw['courses'] ?? []) LocalCourse.fromJson(c),
    ]);
    if (!await prefs.setString(ownerKey, id)) {
      throw StateError('Local binding failed');
    }
    await _secure.delete(key: 'unified_$_pending');
  }

  Future<bool> recover() async {
    final pending = await read(_pending);
    if (pending == null) return false;
    await _install(pending['raw'], pending['id']);
    return true;
  }

  Future<void> _commit(Snapshot raw, String id) async {
    await write(_pending, {'raw': raw, 'id': id});
    await _install(raw, id);
  }

  // A signed-out workspace is never implicitly imported on a later login.
  static const guest = 'guest';
  Future<bool> switchTo(String id) async {
    final recovered = await recover();
    final current = owner;
    if (current == id) return recovered;
    final raw = await _capture();
    if (current == null) {
      if (await read('original') == null) await write('original', raw);
      if (!await prefs.setString(ownerKey, id)) {
        throw StateError('Local binding failed');
      }
      return recovered;
    }
    await write('workspace_$current', raw);
    final target = await read('workspace_$id') ?? {};
    await _commit(target, id);
    return true;
  }

  Future<void> apply(String id, Snapshot s) async {
    UnifiedBackupCodec.validate(s);
    if (owner != id) throw StateError('Workspace changed');
    final courses = jsonDecode(jsonEncode(s['courses'])) as List;
    final paths = {
      for (final c in await library.load())
        for (final ch in c.chapters)
          for (final m in ch.materials)
            if (!m.isLink) m.id: m.value,
    };
    for (final m in UnifiedBackupCodec.materials(courses)) {
      if (!m['isLink']) m['value'] = paths[m['id']] ?? '';
    }
    final urls = s['calendars'] as List;
    await _commit({
      _primary: urls.firstOrNull?['url'],
      _feeds: jsonEncode([for (final c in urls.skip(1)) c['url']]),
      _labels: jsonEncode({
        for (final c in urls)
          if (c['label'] != '') c['url']: c['label'],
      }),
      _api: s['moodle'] == null ? null : jsonEncode(s['moodle']),
      for (final e in _collections.entries) e.value: jsonEncode(s[e.key]),
      _plans: jsonEncode({for (final p in s['plans']) p['deadlineId']: p}),
      _tasks: jsonEncode({for (final r in s['reminders']) r['id']: r['hours']}),
      _done: s['completed'],
      _hours: [for (final h in s['offsets']) h.toString()],
      _theme: s['theme'],
      _language: s['locale'],
      _offline: s['offline'],
      _last: prefs.getString(_last),
      'courses': courses,
    }, id);
  }
}
