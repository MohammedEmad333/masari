import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moodle_reminder/screens/ai_assistant_screen.dart';
import 'package:moodle_reminder/services/assistant_conversation_repository.dart';
import 'package:moodle_reminder/services/oracle_account_client.dart';
import 'package:moodle_reminder/services/oracle_account_session_store.dart';
import 'package:moodle_reminder/theme/masari_theme.dart';

const _a = '11111111-1111-4111-8111-111111111111';
const _b = '22222222-2222-4222-8222-222222222222';
const _chatA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _chatB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const _loading = 'Loading saved chats…';
const _welcomeChip = 'Explain a topic';
const _loadFailed = 'Saved chats could not be loaded.';
final _stamp = DateTime.utc(2026, 12, 20, 10);

class _Sessions extends OracleAccountSessionStore {
  String? account = _a;
  bool expired = false;
  Completer<void>? gate;

  @override
  Future<OracleAccountState> read() async {
    final pending = gate;
    if (pending != null) await pending.future;
    final owner = account;
    return OracleAccountState(
      session: owner == null
          ? null
          : OracleAccountSession(
              'msr_${(owner == _a ? 'a' : 'b') * 64}',
              DateTime.now().toUtc().add(Duration(minutes: expired ? -5 : 30)),
              accountId: owner,
            ),
    );
  }
}

class _Local extends AssistantConversationLocalStore {
  final data = <String, Map<String, AssistantConversation>>{};
  String? owner;
  Completer<void>? gate;

  @override
  bool get isOpen => owner != null;

  @override
  Future<void> open(String accountId) async {
    final pending = gate;
    if (pending != null) await pending.future;
    owner = accountId;
  }

  @override
  Future<Map<String, AssistantConversation>> readAll() async =>
      Map.of(data[owner] ?? {});

  @override
  Future<void> writeAll(Map<String, AssistantConversation> items) async {
    data[owner!] = Map.of(items);
  }

  @override
  Future<void> close() async => owner = null;
}

AssistantConversation _conversation(String id, String text) =>
    AssistantConversation(
      id: id,
      title: 'Synthetic study chat',
      createdAt: _stamp,
      titleUpdatedAt: _stamp,
      updatedAt: _stamp,
      messages: [
        AssistantMessage(
          id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
          role: 'user',
          content: text,
          createdAt: _stamp,
        ),
      ],
    );

http.Response _response(Object data, [int status = 200]) =>
    http.Response(jsonEncode(data), status);
http.Response _list([AssistantConversation? convo]) => _response({
  'items': [if (convo != null) convo.toJson()],
  'nextCursor': null,
});

Future<void> _screen(
  WidgetTester tester, {
  required _Sessions sessions,
  required _Local local,
  required Future<http.Response> Function(http.Request) handler,
  bool arabic = false,
}) async {
  final wire = MockClient((req) {
    expect(req.method, 'GET');
    expect(req.url.path, startsWith('/v1/assistant/conversations'));
    return handler(req);
  });
  addTearDown(wire.close);
  final client = OracleAccountClient(
    client: wire,
    endpoint: Uri.https('accounts.example.test'),
    sessions: sessions,
    googleIdentityToken: () async => fail('Unexpected Google sign-in'),
  );
  addTearDown(client.dispose);
  tester.view.physicalSize = const Size(375, 770);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: MasariTheme.light,
      home: Directionality(
        textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
        child: AiAssistantScreen(
          arabic: arabic,
          accountClient: client,
          conversationStore: local,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows cached history before the background download completes', (
    tester,
  ) async {
    final cloud = Completer<http.Response>();
    final local = _Local()
      ..data[_a] = {_chatA: _conversation(_chatA, 'Synthetic saved history')};
    var reads = 0;
    await _screen(
      tester,
      sessions: _Sessions(),
      local: local,
      handler: (_) {
        reads++;
        return cloud.future;
      },
    );
    await tester.pump();
    expect(reads, 1);
    expect(find.text('Synthetic saved history'), findsOneWidget);
    expect(find.text(_welcomeChip), findsNothing);
    expect(find.text(_loading), findsNothing);
    cloud.complete(_response({}, 503));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic saved history'), findsOneWidget);
    expect(find.text(_loadFailed), findsNothing);
  });

  for (final arabic in [false, true]) {
    testWidgets(
      'remote-only history uses loading and then shows the chat ($arabic)',
      (tester) async {
        final cloud = Completer<void>();
        final remote = _conversation(_chatA, 'Synthetic restored history');
        await _screen(
          tester,
          sessions: _Sessions(),
          local: _Local(),
          arabic: arabic,
          handler: (req) async {
            await cloud.future;
            return req.url.path.endsWith(_chatA)
                ? _response(remote.toJson())
                : _list(remote);
          },
        );
        await tester.pump(const Duration(milliseconds: 340));
        expect(
          find.text(arabic ? 'جارٍ تحميل الدردشات المحفوظة' : _loading),
          findsOneWidget,
        );
        expect(find.byType(ActionChip), findsNothing);
        expect(tester.widget<TextField>(find.byType(TextField)).enabled, false);
        cloud.complete();
        await tester.pumpAndSettle();
        expect(find.text('Synthetic restored history'), findsOneWidget);
        expect(find.byType(ActionChip), findsNothing);
        expect(tester.widget<TextField>(find.byType(TextField)).enabled, true);
      },
    );
  }

  testWidgets('local placeholder waits for its history instead of greeting', (
    tester,
  ) async {
    final cloud = Completer<void>();
    final remote = _conversation(_chatA, 'Synthetic restored history');
    final local = _Local()
      ..data[_a] = {
        _chatA: remote.copyWith(title: 'New conversation', messages: const []),
      };
    await _screen(
      tester,
      sessions: _Sessions(),
      local: local,
      handler: (req) async {
        await cloud.future;
        return req.url.path.endsWith(_chatA)
            ? _response(remote.toJson())
            : _list(remote);
      },
    );
    await tester.pump();
    expect(find.text(_loading), findsOneWidget);
    expect(find.text(_welcomeChip), findsNothing);
    cloud.complete();
    await tester.pumpAndSettle();
    expect(find.text('Synthetic restored history'), findsOneWidget);
    expect(find.text(_welcomeChip), findsNothing);
  });

  testWidgets('empty account sees welcome only after the remote check', (
    tester,
  ) async {
    final cloud = Completer<http.Response>();
    await _screen(
      tester,
      sessions: _Sessions(),
      local: _Local(),
      handler: (_) => cloud.future,
    );
    await tester.pump();
    expect(find.text(_loading), findsOneWidget);
    expect(find.text(_welcomeChip), findsNothing);
    cloud.complete(_list());
    await tester.pumpAndSettle();
    expect(find.text(_welcomeChip), findsOneWidget);
    expect(find.text(_loading), findsNothing);
  });

  testWidgets('remote error without a local chat allows a truthful retry', (
    tester,
  ) async {
    var offline = true;
    await _screen(
      tester,
      sessions: _Sessions(),
      local: _Local(),
      handler: (_) async => offline ? _response({}, 503) : _list(),
    );
    await tester.pumpAndSettle();
    expect(find.text(_loadFailed), findsOneWidget);
    expect(find.text(_welcomeChip), findsNothing);
    expect(find.text(_loading), findsNothing);
    offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text(_welcomeChip), findsOneWidget);
    expect(find.text(_loadFailed), findsNothing);
  });

  testWidgets(
    'offline expired access does not hide the current local archive',
    (tester) async {
      final local = _Local()
        ..data[_a] = {
          _chatA: _conversation(_chatA, 'Synthetic offline history'),
        };
      await _screen(
        tester,
        sessions: _Sessions()..expired = true,
        local: local,
        handler: (_) async => fail('Unexpected network request'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Synthetic offline history'), findsOneWidget);
      expect(find.text(_welcomeChip), findsNothing);
    },
  );

  testWidgets(
    'account switch during a delayed local open never shows old history',
    (tester) async {
      final sessions = _Sessions()..expired = true;
      final disk = Completer<void>();
      final local = _Local()
        ..gate = disk
        ..data.addAll({
          _a: {_chatA: _conversation(_chatA, 'Synthetic account A')},
          _b: {_chatB: _conversation(_chatB, 'Synthetic account B')},
        });
      await _screen(
        tester,
        sessions: sessions,
        local: local,
        handler: (_) async => fail('Unexpected network request'),
      );
      await tester.pump();
      expect(find.text(_loading), findsOneWidget);
      sessions.account = _b;
      disk.complete();
      await tester.pumpAndSettle();
      expect(find.text('Synthetic account A'), findsNothing);
      expect(find.text('Synthetic account B'), findsOneWidget);
    },
  );

  testWidgets(
    'foreground revalidates identity and drops the late old-account result',
    (tester) async {
      final sessions = _Sessions();
      final cloudA = Completer<http.Response>();
      final local = _Local()
        ..data.addAll({
          _a: {_chatA: _conversation(_chatA, 'Synthetic A cached')},
          _b: {_chatB: _conversation(_chatB, 'Synthetic B cached')},
        });
      await _screen(
        tester,
        sessions: sessions,
        local: local,
        handler: (req) async {
          final auth = req.headers['authorization'];
          return auth == 'Bearer msr_${'a' * 64}' ? cloudA.future : _list();
        },
      );
      await tester.pump();
      expect(find.text('Synthetic A cached'), findsOneWidget);
      sessions.account = _b;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('Synthetic A cached'), findsNothing);
      cloudA.complete(
        _list(_conversation(_chatA, 'Synthetic A late cloud history')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Synthetic A cached'), findsNothing);
      expect(find.text('Synthetic A late cloud history'), findsNothing);
      expect(find.text('Synthetic B cached'), findsOneWidget);
    },
  );
  testWidgets('late dictation never crosses a Masari account change', (
    tester,
  ) async {
    const channel = MethodChannel('moodle_reminder/assistant_dictation');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final transcript = Completer<Map<String, String>>();
    final events = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) {
      events.add(call.method);
      return call.method == 'start' ? transcript.future : Future.value(null);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final sessions = _Sessions();
    final local = _Local()
      ..data.addAll({
        _a: {_chatA: _conversation(_chatA, 'Synthetic A only')},
        _b: {_chatB: _conversation(_chatB, 'Synthetic B only')},
      });
    await _screen(
      tester,
      sessions: sessions,
      local: local,
      handler: (_) async => _list(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dictate message'));
    await tester.pump();
    expect(events, ['start']);
    sessions.account = _b;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(events, ['start', 'cancel']);
    transcript.complete({'status': 'ok', 'text': 'Synthetic A transcript'});
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('Synthetic A only'), findsNothing);
    expect(find.text('Synthetic B only'), findsOneWidget);
  });
}
