import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moodle_reminder/app_controller.dart';
import 'package:moodle_reminder/models/deadline.dart';
import 'package:moodle_reminder/screens/home_shell.dart';
import 'package:moodle_reminder/screens/oracle_account_screen.dart';
import 'package:moodle_reminder/services/calendar_repository.dart';
import 'package:moodle_reminder/services/oracle_account_client.dart';
import 'package:moodle_reminder/services/oracle_account_session_store.dart';
import 'package:moodle_reminder/services/oracle_automatic_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _photo = 'https://lh3.googleusercontent.com/a/photo=s96-c';

String _idToken(Map<String, dynamic> claims) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.s';

Map<String, dynamic> _session(String digit) {
  final now = DateTime.now().toUtc();
  return {
    'token': 'msr_${digit * 64}',
    'expiresAt': now.add(const Duration(minutes: 15)).toIso8601String(),
    'refreshToken': 'msrr_${digit * 64}',
    'refreshExpiresAt': now.add(const Duration(days: 30)).toIso8601String(),
    'absoluteExpiresAt': now.add(const Duration(days: 90)).toIso8601String(),
    'accountId': 'b60cfadd-a659-48d3-a238-8b8ccf796632',
  };
}

void main() {
  setUpAll(initializeDateFormatting);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  AppController controller() {
    final value =
        AppController(CalendarRepository(), reminderScheduler: () async {})
          ..initialized = true
          ..locale = const Locale('en');
    addTearDown(value.dispose);
    return value;
  }

  test('keeps only a trusted photo and survives a malformed token', () {
    GoogleProfile read(String picture) => GoogleProfile.fromIdToken(
      _idToken({'name': 'محمد', 'email': 'a@example.com', 'picture': picture}),
    );
    expect(read(_photo).name, 'محمد');
    expect(read(_photo).photoUrl, _photo);
    for (final url in [
      'http://lh3.googleusercontent.com/a',
      'https://evil.example/a',
      'https://googleusercontent.com.evil.example/a',
    ]) {
      expect(read(url).photoUrl, isNull);
    }
    expect(GoogleProfile.fromIdToken('not-a-token').email, isNull);
  });

  test(
    'profile is saved at sign-in, kept while signed in, then removed',
    () async {
      final store = OracleAccountSessionStore();
      var name = 'Alice';
      final client = OracleAccountClient(
        sessions: store,
        endpoint: Uri.https('accounts.example.com'),
        googleIdentityToken: () async => _idToken({
          if (name.isNotEmpty) 'name': name,
          'email': 'a@example.com',
        }),
        client: MockClient(
          (request) async => http.Response(
            jsonEncode(
              _session(request.url.path == '/v1/auth/refresh' ? 'b' : 'a'),
            ),
            200,
          ),
        ),
      );
      await client.signIn();
      expect((await client.storedGoogleProfile())?.name, 'Alice');

      // A finished logout from an earlier session must not drop it.
      final state = await store.read();
      await store.write(
        OracleAccountState(
          deviceKey: state.deviceKey,
          session: state.session,
          logouts: [(token: 'msr_old', expiresAt: DateTime.utc(2020))],
          googleProfile: state.googleProfile,
        ),
      );
      await client.flushPendingLogouts();
      expect((await store.read()).logouts, isEmpty);
      expect((await client.storedGoogleProfile())?.name, 'Alice');

      // Another sign-in never inherits the previous person's details.
      name = '';
      await client.signIn();
      expect((await client.storedGoogleProfile())?.name, isNull);

      await client.signOut();
      expect(await client.storedGoogleProfile(), isNull);
    },
  );

  test('renewing the session keeps the profile', () async {
    final store = OracleAccountSessionStore();
    final old = _session('a');
    old['absoluteExpiresAt'] = DateTime.utc(2100).toIso8601String();
    await store.write(
      OracleAccountState(
        deviceKey: 'e' * 64,
        session: OracleAccountSession.fromJson(old),
        googleProfile: const GoogleProfile(name: 'Alice'),
      ),
    );
    final client = OracleAccountClient(
      sessions: store,
      endpoint: Uri.https('accounts.example.com'),
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            ..._session('b'),
            'absoluteExpiresAt': old['absoluteExpiresAt'],
          }),
          200,
        ),
      ),
    );
    final renewed = await client.ensureValidSession(
      rejectedAccessToken: old['token'] as String,
    );
    expect(renewed?.token, 'msr_${'b' * 64}');
    expect((await client.storedGoogleProfile())?.name, 'Alice');
  });

  for (final (label, google, texts) in [
    (
      'shows name and email offline',
      const GoogleProfile(
        name: 'Alice',
        email: 'a@example.com',
        photoUrl: _photo,
      ),
      ['Alice', 'a@example.com', 'A'],
    ),
    (
      'explains how to show details for an older sign-in',
      null,
      [
        'Signed in to Masari',
        'To show your name, email and photo, sign out and sign in again.',
      ],
    ),
  ]) {
    testWidgets('account page $label', (tester) async {
      final store = OracleAccountSessionStore();
      await store.write(
        OracleAccountState(
          session: OracleAccountSession.fromJson(_session('a')),
          googleProfile: google,
        ),
      );
      final client = OracleAccountClient(
        sessions: store,
        endpoint: Uri.https('accounts.example.com'),
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      final sync = OracleAutomaticSync(controller(), account: client);
      await tester.pumpWidget(
        MaterialApp(
          home: OracleAccountScreen(
            arabic: false,
            autoSync: sync,
            account: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final text in texts) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.text('Sign out'), findsOneWidget);
    });
  }

  testWidgets('Add task stays in place while the task list scrolls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = controller()
      ..manualDeadlines = [
        for (var i = 0; i < 12; i++)
          Deadline(
            uid: '$i',
            title: 'Essay $i',
            due: DateTime.now().add(Duration(days: i + 1)),
          ),
      ];
    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: app)));
    await tester.pump();
    await tester.tap(find.text('Tasks').last);
    await tester.pump(const Duration(seconds: 1));
    final button = find.widgetWithText(FilledButton, 'Add task').hitTestable();
    final before = tester.getRect(button);
    await tester.drag(find.text('Upcoming deadlines'), const Offset(0, -400));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('My tasks today').hitTestable(), findsNothing);
    expect(tester.getRect(button), before);
    await tester.tap(button);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TextField).hitTestable(), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
}
