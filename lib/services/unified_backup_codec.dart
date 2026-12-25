import 'dart:convert';
import '../models/deadline.dart';
import 'local_course_library.dart';
import 'oracle_personal_backup_codec.dart';

typedef Snapshot = Map<String, dynamic>;

class UnifiedBackupCodec {
  static Snapshot empty() => {
    'schema': 1,
    'calendars': [],
    'manualTasks': [],
    'calendarEvents': [],
    'apiEvents': [],
    'sessionEvents': [],
    'plans': [],
    'groups': [],
    'courses': [],
    'completed': [],
    'reminders': [],
    'offsets': [24, 6, 1],
    'theme': 'system',
    'locale': 'en',
    'offline': false,
    'moodle': null,
  };

  static Snapshot migratePersonal(Snapshot? data) {
    final old = OraclePersonalBackupCodec.decode(data);
    return {
      ...empty(),
      'manualTasks': [for (final t in old.tasks) t.toJson()],
      'plans': [for (final p in old.plans.values) p.toJson()],
    };
  }

  static List<Snapshot> metadata(List<LocalCourse> courses) {
    final result = [for (final course in courses) course.toJson()];
    for (final m in materials(result)) {
      if (!m['isLink']) m['value'] = '';
    }
    return result;
  }

  static Iterable<Snapshot> materials(List courses) sync* {
    for (final course in courses) {
      for (final chapter in course['chapters']) {
        for (final material in chapter['materials']) {
          yield material as Snapshot;
        }
      }
    }
  }

  static void _require(bool ok) {
    if (!ok) throw const FormatException('Invalid unified backup');
  }

  static final _unsafe = RegExp(
    r'\b(?:sesskey|MoodleSession|access_token|refresh_token|id_token)\s*=|\bmsrr?_[a-f0-9]{64}|(?:file|content)://',
    caseSensitive: false,
  );
  static bool _text(dynamic v) =>
      v is String && v.length <= 65536 && !_unsafe.hasMatch(v);
  static bool _id(dynamic v) =>
      _text(v) && v.trim().isNotEmpty && v.length <= 4096;
  static bool _web(dynamic v, {bool https = true}) {
    if (!_id(v)) return false;
    final u = Uri.tryParse(v);
    return u != null &&
        u.host.isNotEmpty &&
        u.userInfo.isEmpty &&
        (u.scheme == 'https' || (!https && u.scheme == 'http')) &&
        !u.queryParameters.keys.any((k) => _unsafe.hasMatch('$k='));
  }

  static void _fields(Snapshot row, String keys) {
    final names = keys.split(' ');
    _require(names.length == row.length && names.every(row.containsKey));
  }

  static String _key(String name, dynamic row) {
    if (row is String) return row;
    if (row.containsKey('uid')) return Deadline.fromJson(row).stableKey;
    return row[name == 'plans'
            ? 'deadlineId'
            : name == 'calendars'
            ? 'url'
            : 'id']
        as String;
  }

  static void _records(
    Snapshot s,
    String name,
    String fields,
    void Function(Snapshot) check,
  ) {
    final rows = s[name] as List;
    final ids = <String>{};
    _require(rows.length <= 20000);
    for (final row in rows) {
      _fields(row, fields);
      final key = _key(name, row);
      _require(_id(key) && ids.add(key));
      check(row);
    }
  }

  static bool _date(dynamic x) =>
      _text(x) &&
      RegExp(r'^\d{4}-\d\d-\d\dT').hasMatch(x) &&
      DateTime.tryParse(x) != null;
  static bool _status(dynamic x) =>
      const ['notStarted', 'inProgress', 'completed'].contains(x);
  static void _hours(List xs) => _require(
    xs.toSet().length == xs.length &&
        xs.every((x) => x is int && x > 0 && x <= 525600),
  );

  static Snapshot validate(Snapshot s) {
    _require(
      s['schema'] == 1 &&
          s['schema'] is int &&
          s.length == empty().length &&
          empty().keys.every(s.containsKey),
    );
    _require(utf8.encode(jsonEncode({'data': s})).length <= 4194304);
    _require(
      ['system', 'dark', 'light'].contains(s['theme']) &&
          ['en', 'ar'].contains(s['locale']) &&
          s['offline'] is bool,
    );
    _hours(s['offsets']);
    final completed = s['completed'] as List;
    _require(
      completed.every(_id) && completed.toSet().length == completed.length,
    );
    _records(s, 'reminders', 'id hours', (r) => _hours(r['hours']));
    _records(
      s,
      'calendars',
      'url label',
      (r) => _require(_web(r['url']) && _text(r['label'])),
    );
    final m = s['moodle'];
    if (m != null) {
      _fields(m, 'server token');
      _require(
        _web(m['server']) &&
            !m['server'].contains(RegExp(r'[?#]')) &&
            _id(m['token']),
      );
    }
    for (final k in [
      'manualTasks',
      'calendarEvents',
      'apiEvents',
      'sessionEvents',
    ]) {
      _records(
        s,
        k,
        'uid title due description course url location status sequence priority reminderMinutesBefore lastModified',
        (r) {
          _require(
            [
                  'uid',
                  'title',
                  'description',
                  'course',
                  'location',
                  'status',
                ].every((f) => _text(r[f])) &&
                (r['url'] == '' || _web(r['url'], https: false)) &&
                _date(r['due']) &&
                (r['lastModified'] == null || _date(r['lastModified'])) &&
                r['priority'] is int &&
                r['sequence'] is int &&
                (r['reminderMinutesBefore'] == null ||
                    r['reminderMinutesBefore'] is int),
          );
        },
      );
    }
    _records(
      s,
      'plans',
      'deadlineId steps',
      (p) => _records(
        p,
        'steps',
        'id title scheduledFor status',
        (r) => _require(
          _text(r['title']) && _date(r['scheduledFor']) && _status(r['status']),
        ),
      ),
    );
    _records(s, 'groups', 'id deadlineId name members parts', (g) {
      _require(_id(g['deadlineId']) && _text(g['name']));
      _records(g, 'members', 'id name', (r) => _require(_text(r['name'])));
      _records(
        g,
        'parts',
        'id title assigneeId status',
        (r) => _require(
          _text(r['title']) && _text(r['assigneeId']) && _status(r['status']),
        ),
      );
    });
    _records(s, 'courses', 'id name chapters', (c) {
      _require(_text(c['name']));
      _records(c, 'chapters', 'id name materials', (ch) {
        _require(_text(ch['name']));
        _records(
          ch,
          'materials',
          'id title isLink value',
          (r) => _require(
            _text(r['title']) &&
                r['isLink'] is bool &&
                (r['isLink']
                    ? _web(r['value'], https: false)
                    : r['value'] == ''),
          ),
        );
      });
    });
    return s;
  }

  // Missing base members are additions. A missing descendant of a known
  // member means deletion, even if the other device edited it offline.
  // JSON object order varies between a migrated archive and local stores.
  // Array order matters for calendar priority, course order and plan steps.
  static bool same(dynamic a, dynamic b) {
    if (identical(a, b)) return true;
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && same(a[k], b[k]));
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!same(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }

  static dynamic _merge(
    String field,
    dynamic base,
    dynamic local,
    dynamic remote,
  ) {
    if (same(local, remote) || same(base, remote)) return local;
    if (same(base, local)) return remote;
    if (local == null || remote == null) return null;
    if (_isRecords(field, local) && _isRecords(field, remote)) {
      Map<String, dynamic> index(List rows) => {
        for (final r in rows) _key(field, r): r,
      };
      final b = index(base ?? []), l = index(local), r = index(remote);
      final out = [];
      for (final key in {...r.keys, ...l.keys}) {
        if (b.containsKey(key) &&
            (!l.containsKey(key) || !r.containsKey(key))) {
          continue;
        }
        out.add(
          !l.containsKey(key)
              ? r[key]
              : !r.containsKey(key)
              ? l[key]
              : _merge(field, b[key], l[key], r[key]),
        );
      }
      return out;
    }
    // Credentials and file/link discriminators must remain atomic.
    if (local is Map &&
        remote is Map &&
        field != 'moodle' &&
        field != 'materials') {
      return <String, dynamic>{
        for (final k in local.keys) k: _merge(k, base?[k], local[k], remote[k]),
      };
    }
    return remote;
  }

  static bool _isRecords(String field, dynamic value) =>
      value is List && field != 'hours' && field != 'offsets';

  static dynamic _union(String field, dynamic server, dynamic device) {
    if (_isRecords(field, server) && _isRecords(field, device)) {
      final own = {for (final r in device) _key(field, r): r};
      return [
        for (final r in server)
          own.containsKey(_key(field, r))
              ? _union(field, r, own.remove(_key(field, r)))
              : r,
        ...own.values,
      ];
    }
    if (server is Map &&
        device is Map &&
        field != 'moodle' &&
        field != 'materials') {
      return <String, dynamic>{
        for (final k in device.keys) k: _union(k, server[k], device[k]),
      };
    }
    return device;
  }

  /// Combines a server copy older than this device's base with the device.
  /// Items from both sides stay. The device wins every other difference,
  /// including values that are empty or at their default: unlike a merge
  /// without a base, those are not mistaken for values that were never set.
  static Snapshot mergeRestored(Snapshot server, Snapshot device) {
    validate(server);
    validate(device);
    return validate(_union('', server, device));
  }

  static Snapshot merge(Snapshot? base, Snapshot local, Snapshot remote) {
    validate(local);
    validate(remote);
    if (base != null) validate(base);
    return validate(_merge('', base ?? empty(), local, remote));
  }
}
