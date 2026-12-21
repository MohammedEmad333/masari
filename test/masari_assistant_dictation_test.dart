import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/screens/ai_assistant_screen.dart';
import 'package:moodle_reminder/screens/masari_assistant_privacy_notice.dart';

const _channel = MethodChannel('moodle_reminder/assistant_dictation');
final _mic = find.byTooltip('Dictate message');
final _stop = find.byTooltip('Cancel dictation');
final _field = find.byType(TextField);

void _bridge(Future<Object?> Function(MethodCall) call) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, call);
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
}

Future<void> _show(WidgetTester tester, {bool arabic = false}) async {
  await tester.pumpWidget(MaterialApp(home: AiAssistantScreen(arabic: arabic)));
  await tester.pumpAndSettle();
}

String _draft(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

void main() {
  for (final arabic in [false, true]) {
    testWidgets(
      'mic only starts on tap and supplies an editable draft ($arabic)',
      (tester) async {
        final events = <MethodCall>[];
        final pending = Completer<Object?>();
        _bridge((call) {
          events.add(call);
          return call.method == 'start' ? pending.future : Future.value(null);
        });
        await _show(tester, arabic: arabic);
        expect(events, isEmpty);
        await tester.tap(arabic ? find.byTooltip('إملاء الرسالة') : _mic);
        await tester.pump();
        expect(events.single.method, 'start');
        expect(events.single.arguments, {'language': arabic ? 'ar' : 'en'});
        expect(
          find.byTooltip(arabic ? 'إلغاء الإملاء' : 'Cancel dictation'),
          findsOneWidget,
        );
        final transcript = arabic ? 'اشرح لي الكسور' : 'Explain fractions';
        pending.complete({'status': 'ok', 'text': transcript});
        await tester.pumpAndSettle();
        expect(_draft(tester), transcript);
        expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
        await tester.enterText(_field, '$transcript!');
        await tester.pump();
        expect(_draft(tester), '$transcript!');
        await tester.tap(
          find.byTooltip(arabic ? 'إرسال الرسالة' : 'Send message'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(MasariAssistantPrivacyNotice), findsOneWidget);
      },
    );
  }

  for (final outcome in ['permission_denied', 'unavailable', 'no_speech']) {
    testWidgets('$outcome falls back to editable typing', (tester) async {
      _bridge(
        (call) async => call.method == 'start' ? {'status': outcome} : null,
      );
      await _show(tester);
      await tester.tap(_mic);
      await tester.pumpAndSettle();
      expect(find.textContaining('type your message'), findsOneWidget);
      expect(_draft(tester), isEmpty);
      await tester.enterText(_field, 'Typed instead');
      expect(_draft(tester), 'Typed instead');
    });
  }

  for (final action in ['cancel', 'type', 'background', 'drawer', 'route']) {
    testWidgets('$action cancels and discards a delayed result', (
      tester,
    ) async {
      final events = <String>[];
      final pending = Completer<Object?>();
      _bridge((call) {
        events.add(call.method);
        return call.method == 'start' ? pending.future : Future.value(null);
      });
      if (action == 'background') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await _show(tester);
      await tester.tap(_mic);
      await tester.pump();
      switch (action) {
        case 'cancel':
          await tester.tap(_stop);
        case 'type':
          await tester.enterText(_field, 'Keep my text');
        case 'background':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
        case 'drawer':
          await tester.tap(find.byTooltip('Chats'));
        case 'route':
          final nav = tester.state<NavigatorState>(find.byType(Navigator));
          unawaited(
            nav.push<void>(
              MaterialPageRoute(
                builder: (_) => const Scaffold(body: Text('Another screen')),
              ),
            ),
          );
      }
      await tester.pumpAndSettle();
      expect(events, ['start', 'cancel']);
      pending.complete({'status': 'ok', 'text': 'Ignore this old transcript'});
      if (action == 'route' || action == 'drawer') {
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
      }
      if (action == 'background') {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpAndSettle();
      expect(_draft(tester), action == 'type' ? 'Keep my text' : '');
      expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
    });
  }
}
