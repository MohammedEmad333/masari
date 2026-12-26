import '../models/deadline.dart';

/// Chooses the link shown for a task. Links that carry credentials are never
/// returned, so they cannot be displayed, copied or opened from task details.
class MoodleTaskLink {
  const MoodleTaskLink._();

  static const _credentialKeys = {
    'token',
    'authtoken',
    'wstoken',
    'privatetoken',
    'access_token',
    'refresh_token',
    'id_token',
    'sesskey',
    'moodlesession',
    'password',
    'key',
  };

  static final _activity = RegExp(r'/mod/[a-z0-9_]+/view\.php$');
  static final _links = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
  static final _trailing = RegExp(r"[.,;:!?)\]'،؛؟]+$");

  /// The task's own page, when any source gives it. [others] are the tasks from
  /// every source: Moodle's calendar export has no page link, but the same task
  /// from a connected Moodle account does.
  static Uri? resolve(
    Deadline deadline, {
    Iterable<Deadline> others = const [],
  }) {
    // The feed's own link may be any page, but not an empty activity link.
    final own = _safe(deadline.url);
    if (own != null && (!_isActivity(own) || _has(own, 'id'))) return own;

    // Some feeds only mention the page in the description. Accept only
    // recognized Moodle pages there, since the text can contain any link.
    for (final match in _links.allMatches(deadline.description)) {
      final uri = _safe(match.group(0)!.replaceFirst(_trailing, ''));
      if (uri != null && uri.isScheme('https') && _isMoodlePage(uri)) {
        return uri;
      }
    }

    final title = deadline.title.trim().toLowerCase();
    Uri? match;
    for (final other in others) {
      final name = other.title.trim().toLowerCase();
      // The calendar adds words such as "is due" around the task's name.
      if (name.isEmpty ||
          !_containsName(title, name) ||
          !other.due.isAtSameMomentAs(deadline.due)) {
        continue;
      }
      final uri = _safe(other.url);
      if (uri == null || !_isActivity(uri) || !_has(uri, 'id')) continue;
      // Two courses can share a name and time; do not guess between them.
      if (match != null && match != uri) return null;
      match = uri;
    }
    return match;
  }

  static bool _containsName(String title, String name) => RegExp(
    '(?<![\\p{L}\\p{N}])${RegExp.escape(name)}(?![\\p{L}\\p{N}])',
    unicode: true,
  ).hasMatch(title);

  // Moodle writes "<event id>@<site address>", after our own source prefix.
  static final _eventUid = RegExp(r'(?:^|:)(\d+)@([^\s@:/?#]+\.[^\s@?#]+)$');

  /// The Moodle calendar day that lists this task and links to its page.
  static Uri? calendarDay(Deadline deadline) {
    final match = _eventUid.firstMatch(deadline.uid);
    if (match == null) return null;
    final site = match.group(2)!.replaceFirst(RegExp(r'/+$'), '');
    final time = deadline.due.millisecondsSinceEpoch ~/ 1000;
    return _safe(
      'https://$site/calendar/view.php?view=day&time=$time'
      '#event_${match.group(1)}',
    );
  }

  /// Joins list stars that Moodle leaves alone on a line with their text.
  static String tidy(String description) => description
      .replaceAll('\r\n', '\n')
      .replaceAllMapped(
        RegExp(r'^[ \t]*\*(?:[ \t]*\n\s*|[ \t]+)(?=\S)', multiLine: true),
        (_) => '• ',
      )
      .replaceAll(RegExp(r'\n\s*\n(?=• )'), '\n')
      .replaceAll(RegExp(r'\n(?:[ \t]*\n){2,}'), '\n\n')
      .trim();

  static bool _isActivity(Uri uri) =>
      _activity.hasMatch(uri.path.toLowerCase());

  static bool _has(Uri uri, String key) =>
      uri.queryParameters[key]?.trim().isNotEmpty ?? false;

  static bool _isMoodlePage(Uri uri) {
    final path = uri.path.toLowerCase();
    if (_isActivity(uri) || path.endsWith('/course/view.php')) {
      return _has(uri, 'id');
    }
    return (path.endsWith('/calendar/view.php') ||
            path.endsWith('/calendar/event.php')) &&
        (_has(uri, 'id') || _has(uri, 'eventid'));
  }

  static Uri? _safe(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    final path = uri.path.toLowerCase();
    // These carry the credential in the path or are the private feed itself.
    if (path.contains('/tokenpluginfile.php') ||
        path.endsWith('/calendar/export_execute.php')) {
      return null;
    }
    try {
      final keys = [
        ...uri.queryParameters.keys,
        ...Uri.splitQueryString(uri.fragment).keys,
      ];
      if (keys.any((k) => _credentialKeys.contains(k.trim().toLowerCase()))) {
        return null;
      }
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
    return uri;
  }
}
