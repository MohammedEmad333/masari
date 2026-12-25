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

  static Uri? resolve(Deadline deadline) {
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
    return null;
  }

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
