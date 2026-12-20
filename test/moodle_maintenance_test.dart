import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:moodle_reminder/services/moodle_maintenance.dart';

const _stock =
    '<!DOCTYPE html><html><head><title>University</title></head>'
    '<body id="page-maintenance-message"><h2>قيد الصيانة</h2></body></html>';

http.StreamedResponse _response(
  String body, {
  int status = 503,
  String? reason,
  Map<String, String> headers = const {},
}) => http.StreamedResponse(
  Stream.value(utf8.encode(body)),
  status,
  reasonPhrase: reason,
  headers: headers,
);

void main() {
  test('recognizes Moodle-specific reason phrase and Status header', () async {
    expect(
      await MoodleMaintenance.matches(
        _response('', reason: 'Moodle under maintenance'),
      ),
      isTrue,
    );
    expect(
      await MoodleMaintenance.matches(
        _response('', headers: {'status': '503 Moodle under maintenance'}),
      ),
      isTrue,
    );
  });

  test(
    'stock Moodle page and layout work without a custom status phrase',
    () async {
      expect(await MoodleMaintenance.matches(_response(_stock)), isTrue);
      expect(
        await MoodleMaintenance.matches(
          _response(
            "<html><body class='format-site pagelayout-maintenance other'></body></html>",
            headers: {'content-type': 'text/html; charset=utf-8'},
          ),
        ),
        isTrue,
      );
    },
  );

  test(
    'generic service unavailable, CDN, and Retry-After are not Moodle maintenance',
    () async {
      final fixtures = [
        _response(
          '<html><body>503 Service Unavailable</body></html>',
          headers: {'retry-after': '300'},
        ),
        _response('<html><body><h1>Site under maintenance</h1></body></html>'),
        _response(
          '<html><head><!-- <body id="page-maintenance-message"> --></head><body>Offline</body></html>',
        ),
        _response(
          '<html><head><script>const text = \'<body id="page-maintenance-message">\';</script></head><body>Error</body></html>',
        ),
        _response(
          '<html><body data-id="page-maintenance-message" data-note=\' class="pagelayout-maintenance"\'>Error</body></html>',
        ),
        _response(_stock, headers: {'content-type': 'text/plain'}),
        _response(_stock, status: 200),
        _response(_stock, status: 502),
      ];
      for (final response in fixtures) {
        expect(await MoodleMaintenance.matches(response), isFalse);
      }
    },
  );

  test(
    'recognizes the plain CLI template, but not other bootstrap errors',
    () async {
      String cli(String title, String message) =>
          '<!DOCTYPE html><html><body>'
          '<div id="page"><div id="region-main"><h1>$title</h1>'
          "<div class='alert-danger'>$message</div></div></div></body></html>";
      expect(
        await MoodleMaintenance.matches(
          _response(
            cli(
              'Synthetic campus under maintenance',
              'This portal is undergoing maintenance and is not available at the moment.',
            ),
          ),
        ),
        isTrue,
      );
      expect(
        await MoodleMaintenance.matches(
          _response(
            cli(
              'البوابة التجريبية قيد الصيانة',
              'النظام غير متاح الآن بسبب الصيانة.',
            ),
          ),
        ),
        isTrue,
      );
      expect(
        await MoodleMaintenance.matches(
          _response(cli('Error', 'The database server is not available.')),
        ),
        isFalse,
      );
      expect(
        await MoodleMaintenance.matches(
          _response(cli('Portal under maintenance', 'Database error')),
        ),
        isFalse,
      );
    },
  );

  test('ignores a marker outside the bounded HTML prefix', () async {
    final response = http.StreamedResponse(
      Stream.fromIterable([
        utf8.encode('<!DOCTYPE html><html><head>'),
        List.filled(64 * 1024, 32),
        utf8.encode(
          '</head><body id="page-maintenance-message"></body></html>',
        ),
      ]),
      503,
    );
    expect(await MoodleMaintenance.matches(response), isFalse);
  });

  test(
    'can classify a split body marker when the rest of the stream stalls',
    () async {
      final cancelled = Completer<void>();
      final controller = StreamController<List<int>>(
        onCancel: cancelled.complete,
      );
      addTearDown(controller.close);
      controller.add(utf8.encode('<html><body id="page-maintenance-'));
      controller.add(utf8.encode('message">'));
      expect(
        await MoodleMaintenance.matches(
          http.StreamedResponse(controller.stream, 503),
        ),
        isTrue,
      );
      await cancelled.future;
    },
  );
}
