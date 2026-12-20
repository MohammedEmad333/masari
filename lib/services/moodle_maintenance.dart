import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Recognizes explicit Moodle maintenance responses, not general outages.
class MoodleMaintenance {
  const MoodleMaintenance._();

  static const message = 'Moodle is currently under maintenance.';
  static const _moodleStatus = 'moodle under maintenance';
  static const _maxPrefixBytes = 64 * 1024;
  static const _sampleTimeout = Duration(seconds: 3);
  static final _bodyTag = RegExp(
    r'''<body(?=[\s>])(?:"[^"]*"|'[^']*'|[^"'>])*>''',
    caseSensitive: false,
  );
  static final _nonPageMarkup = RegExp(
    r'<!--[\s\S]*?(?:-->|$)|<(script|style|template)\b[^>]*>[\s\S]*?(?:</\1\s*>|$)',
    caseSensitive: false,
  );
  static final _htmlStart = RegExp(
    r'^\s*(?:<!doctype\s+html\b|<html\b|<body\b)',
    caseSensitive: false,
  );
  // The stock CLI template uses Moodle's bootstrap error layout, whose
  // structure is shared with other errors. Match its maintenance title AND
  // alert in supported languages so a generic Moodle bootstrap 503 stays 503.
  static final _cliPage = RegExp(
    r'''<div\s+id=["']page["']\s*>\s*<div\s+id=["']region-main["']\s*>\s*<h1>([^<]*)</h1>\s*<div\s+class=["']alert-danger["']\s*>([^<]*)</div>''',
    caseSensitive: false,
  );
  static final _bodyAttribute = RegExp(
    r'''\s([^\s=/<>]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    caseSensitive: false,
  );

  /// Moodle sends a distinct reason phrase/Status header in maintenance mode.
  /// HTTP/2 and some proxies strip those values, so inspect a bounded HTML
  /// prefix for the stock Moodle body identity or maintenance layout class.
  static Future<bool> matches(http.StreamedResponse response) async {
    if (response.statusCode != 503) return false;
    final reason = response.reasonPhrase?.trim().toLowerCase();
    final status = response.headers['status']?.trim().toLowerCase();
    final explicit = reason == _moodleStatus || status == '503 $_moodleStatus';
    final type = response.headers['content-type']?.split(';').first.trim();
    if (explicit || (type != null && type.toLowerCase() != 'text/html')) {
      unawaited(_cancelQuietly(() => response.stream.listen((_) {}).cancel()));
      return explicit;
    }

    final chunks = StreamIterator<List<int>>(response.stream);
    try {
      final clock = Stopwatch()..start();
      final bytes = BytesBuilder(copy: false);
      try {
        while (bytes.length < _maxPrefixBytes) {
          final remaining = _sampleTimeout - clock.elapsed;
          if (remaining <= Duration.zero ||
              !await chunks.moveNext().timeout(remaining)) {
            break;
          }
          final chunk = chunks.current;
          final space = _maxPrefixBytes - bytes.length;
          bytes.add(chunk.length <= space ? chunk : chunk.sublist(0, space));
        }
      } on TimeoutException {
        // Use bytes already gathered even if the rest of the body stalled.
      }
      final html = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      final normalized = html.replaceFirst('\uFEFF', '');
      if (!_htmlStart.hasMatch(normalized)) return false;
      final page = normalized.replaceAll(_nonPageMarkup, '');
      final tag = _bodyTag.firstMatch(page)?.group(0);
      if (tag == null) return false;
      for (final attribute in _bodyAttribute.allMatches(tag)) {
        final value = (attribute[2] ?? attribute[3] ?? attribute[4]!).trim();
        final name = attribute[1]?.toLowerCase();
        if (name == 'id' && value == 'page-maintenance-message') return true;
        if (name == 'class' &&
            value.split(RegExp(r'\s+')).contains('pagelayout-maintenance')) {
          return true;
        }
      }
      final cli = _cliPage.firstMatch(page);
      if (cli == null) return false;
      final title = _normalizeText(cli[1]!);
      final alert = _normalizeText(cli[2]!);
      return (title.endsWith('under maintenance') &&
              alert.contains('undergoing maintenance') &&
              alert.contains('not available')) ||
          (title.endsWith('قيد الصيانة') &&
              alert.contains('غير متاح') &&
              alert.contains('بسبب الصيانة'));
    } catch (_) {
      // Optional diagnostics must not replace the user's original HTTP error.
      return false;
    } finally {
      // Release the HTTP stream after the sample cap or on timeout.
      unawaited(_cancelQuietly(chunks.cancel));
    }
  }

  static String _normalizeText(String value) => value
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();

  static Future<void> _cancelQuietly(Future<void> Function() cancel) async {
    try {
      await cancel();
    } catch (_) {
      // A failed HTTP cleanup must not replace the original status.
    }
  }
}
