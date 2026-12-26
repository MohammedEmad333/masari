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
Finder _iconButton(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

final _bar = find.byKey(const ValueKey('assistant-message-bar'));

Finder _inline(String text) =>
    find.descendant(of: _bar, matching: find.text(text));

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
        expect(events.single.arguments, {
          'language': arabic ? 'ar' : 'en',
          'previewSession': isA<int>(),
        });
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

  for (final outcome in ['permission_denied', 'unavailable']) {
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

  const diagnostics = {
    'unsupported_android': 'requires Android 12',
    'no_local_service': 'does not offer an on-device speech service',
    'permission_request_failed': 'could not open microphone permission',
    'permission_focus_timeout': 'did not resume after the microphone prompt',
    'permission_or_policy': 'did not allow the speech service to start',
    'recognizer_create_failed': 'could not open the on-device speech service',
    'recognizer_start_failed': 'did not start listening',
    'recognizer_not_ready': 'did not become ready',
    'service_disconnected': 'disconnected the on-device speech service',
    'language_unavailable': 'is not installed for dictation',
    'language_unsupported': 'does not support English',
    'audio_failed': 'could not capture audio',
    'busy': 'dictation is busy',
    'recognition_failed': 'stopped after listening started',
    'bridge_unavailable': 'could not reach its dictation controls',
  };
  for (final entry in diagnostics.entries) {
    testWidgets('safe local diagnostic for ${entry.key}', (tester) async {
      var calls = 0;
      _bridge((call) async {
        calls++;
        expect(call.method, 'start');
        return {'status': entry.key, 'text': 'MUST NOT BE SHOWN'};
      });
      await _show(tester);
      expect(calls, 0);
      await tester.tap(_mic);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.textContaining(entry.value), findsOneWidget);
      expect(
        find.textContaining('You can still type your message.'),
        findsOneWidget,
      );
      expect(find.textContaining('MUST NOT BE SHOWN'), findsNothing);
      expect(_draft(tester), isEmpty);
      expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
    });
  }

  const noTextReasons = {
    'speech_input_timeout': 'Android timed out waiting for speech.',
    'speech_no_match': 'Android found no matching text.',
    'empty_final_result': 'Android returned an empty dictation result.',
    'missing_final_result':
        'Android got ready but did not return a final result in time.',
  };
  for (final entry in noTextReasons.entries) {
    testWidgets('no-text diagnostic distinguishes ${entry.key}', (
      tester,
    ) async {
      var count = 0;
      _bridge((call) async {
        count++;
        expect(call.method, 'start');
        return {
          'status': entry.key,
          'selectedLanguageTag': 'en-GB',
          'speechBegan': true,
          'speechEnded': false,
          'text': 'Do not show failure text',
        };
      });
      await _show(tester);
      await tester.tap(_mic);
      await tester.pumpAndSettle();
      expect(find.textContaining(entry.value), findsOneWidget);
      expect(
        find.textContaining(
          'Language: en-GB. Speech start: reported. End: not reported.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Do not show failure text'), findsNothing);
      expect(_draft(tester), isEmpty);
      expect(_mic, findsOneWidget);
      expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
      expect(count, 1);
    });
  }

  testWidgets('absent stage metadata is not shown as no speech', (
    tester,
  ) async {
    _bridge((call) async => {'status': 'empty_final_result'});
    await _show(tester);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(noTextReasons['empty_final_result']!),
      findsOneWidget,
    );
    expect(find.textContaining('Speech start:'), findsNothing);
  });

  testWidgets('named installed alternative requires a separate tap', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    _bridge((call) async {
      calls.add(call);
      if (calls.length > 1) return {'status': 'ok', 'text': 'Bonjour'};
      return {
        'status': 'installed_alternative',
        'requestedLanguage': 'English',
        'alternativeTag': 'fr-FR',
        'alternativeLanguage': 'French (France)',
      };
    });
    await _show(tester);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(calls.length, 1);
    expect(
      find.textContaining('Dictation in English is not ready'),
      findsOneWidget,
    );
    expect(_draft(tester), isEmpty);
    await tester.tap(find.text('Use French'));
    await tester.pumpAndSettle();
    expect(calls.length, 2);
    expect(calls.last.arguments, {
      'language': 'en',
      'installedAlternative': 'fr-FR',
      'previewSession': isA<int>(),
    });
    expect(_draft(tester), 'Bonjour');
    expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
  });

  testWidgets('a dictation notice leaves the message box free and closes', (
    tester,
  ) async {
    _bridge(
      (call) async => {
        'status': 'installed_alternative',
        'requestedLanguage': 'English',
        'alternativeTag': 'fr-FR',
        'alternativeLanguage': 'French (France)',
      },
    );
    await _show(tester);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    final notice = find.textContaining('Dictation in English is not ready');
    expect(
      tester.getBottomLeft(notice).dy,
      lessThan(tester.getTopLeft(_field).dy),
    );
    expect(_mic.hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('the notice keeps the region between two forms of a language', (
    tester,
  ) async {
    _bridge(
      (call) async => {
        'status': 'installed_alternative',
        'requestedLanguage': 'English (United Kingdom)',
        'alternativeTag': 'en-US',
        'alternativeLanguage': 'English (United States)',
      },
    );
    await _show(tester);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(find.text('Use English (United States)'), findsOneWidget);
  });

  testWidgets('a stale language alternative cannot start the microphone', (
    tester,
  ) async {
    var starts = 0;
    _bridge((call) async {
      starts++;
      return {
        'status': 'installed_alternative',
        'requestedLanguage': 'English',
        'alternativeTag': 'fr-FR',
        'alternativeLanguage': 'French (France)',
      };
    });
    await _show(tester);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'Changed');
    await tester.enterText(_field, '');
    await tester.tap(find.text('Use French'));
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(_draft(tester), isEmpty);
  });

  testWidgets('local model guidance names the actual requested region', (
    tester,
  ) async {
    _bridge(
      (call) async => {
        'status': 'language_unavailable',
        'requestedLanguage': 'English (United Kingdom)',
      },
    );
    await _show(tester);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(find.textContaining('English (United Kingdom)'), findsOneWidget);
    expect(find.textContaining('offline speech recognition'), findsOneWidget);
    expect(_draft(tester), isEmpty);
  });

  Future<void> partial(WidgetTester tester, int session, String text) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('partial', {'previewSession': session, 'text': text}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'local partials revise the preview without making a sendable draft',
    (tester) async {
      final pending = Completer<Object?>();
      late int session;
      _bridge((call) {
        session = call.arguments['previewSession'] as int;
        return pending.future;
      });
      await _show(tester);
      await tester.tap(_mic);
      await tester.pump();
      await partial(tester, session, 'how to');
      expect(_inline('how to'), findsOneWidget);
      expect(
        tester.getRect(_bar).contains(tester.getCenter(_inline('how to'))),
        isTrue,
      );
      expect(find.text('Message…'), findsNothing);
      expect(_stop, findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
      expect(_draft(tester), isEmpty);
      expect(find.byTooltip('Send message'), findsNothing);
      await partial(tester, session, 'how do I');
      expect(find.text('how to'), findsNothing);
      expect(_inline('how do I'), findsOneWidget);
      pending.complete({'status': 'ok', 'text': 'How do I study?'});
      await tester.pumpAndSettle();
      expect(find.text('how do I'), findsNothing);
      expect(_draft(tester), 'How do I study?');
      expect(find.byTooltip('Send message'), findsOneWidget);
      expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
      await tester.enterText(_field, 'Editable text');
      expect(_draft(tester), 'Editable text');
    },
  );

  testWidgets(
    'cancelled, stale and failed previews cannot leak into the draft',
    (tester) async {
      final old = Completer<Object?>();
      final current = Completer<Object?>();
      final sessions = <int>[];
      _bridge((call) {
        if (call.method != 'start') return Future.value(null);
        sessions.add(call.arguments['previewSession'] as int);
        return sessions.length == 1 ? old.future : current.future;
      });
      await _show(tester);
      await tester.enterText(_field, 'Original draft');
      await tester.pumpAndSettle();
      await tester.tap(_mic);
      await tester.pump();
      await partial(tester, sessions.first, 'first preview');
      expect(_inline('Original draft first preview'), findsOneWidget);
      await tester.tap(_stop);
      await tester.pumpAndSettle();
      expect(find.text('Original draft first preview'), findsNothing);
      expect(_draft(tester), 'Original draft');
      await tester.tap(_mic);
      await tester.pump();
      await partial(tester, sessions.first, 'stale preview');
      expect(find.text('Original draft stale preview'), findsNothing);
      await partial(tester, sessions.last, 'current preview');
      expect(_inline('Original draft current preview'), findsOneWidget);
      old.complete({'status': 'ok', 'text': 'old final'});
      await tester.pumpAndSettle();
      expect(_inline('Original draft current preview'), findsOneWidget);
      current.complete({'status': 'speech_no_match'});
      await tester.pumpAndSettle();
      expect(find.text('Original draft current preview'), findsNothing);
      expect(_draft(tester), 'Original draft');
      expect(_mic, findsOneWidget);
    },
  );

  for (final arabic in [false, true]) {
    testWidgets('dictation appends to a typed or dictated draft ($arabic)', (
      tester,
    ) async {
      final completions = <Completer<Object?>>[];
      late int session;
      _bridge((call) {
        if (call.method != 'start') return Future.value(null);
        session = call.arguments['previewSession'] as int;
        final completion = Completer<Object?>();
        completions.add(completion);
        return completion.future;
      });
      final base = arabic ? 'اشرح لي ' : 'Help me ';
      final first = arabic ? 'الدرس' : 'study';
      final second = arabic ? 'اليوم' : 'today';
      final mic = arabic ? find.byTooltip('إملاء الرسالة') : _mic;
      final send = _iconButton(arabic ? 'إرسال الرسالة' : 'Send message');
      await _show(tester, arabic: arabic);
      await tester.enterText(_field, base);
      await tester.pumpAndSettle();
      for (final (draft, spoken, expected) in [
        (base, first, '$base$first'),
        ('$base$first', second, '$base$first $second'),
      ]) {
        expect(mic, findsOneWidget);
        expect(tester.widget<IconButton>(send).onPressed, isNotNull);
        await tester.tap(mic);
        await tester.pump();
        await partial(tester, session, spoken);
        expect(_inline(expected), findsOneWidget);
        expect(_draft(tester), draft);
        expect(tester.widget<IconButton>(send).onPressed, isNull);
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await tester.pumpAndSettle();
        expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
        completions.last.complete({'status': 'ok', 'text': spoken});
        await tester.pumpAndSettle();
        expect(_draft(tester), expected);
        expect(tester.widget<IconButton>(send).onPressed, isNotNull);
        expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
      }
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.byType(MasariAssistantPrivacyNotice), findsOneWidget);
    });
  }

  testWidgets('dictation uses remaining graphemes and never trims the draft', (
    tester,
  ) async {
    final pending = Completer<Object?>();
    late int session;
    _bridge((call) {
      session = call.arguments['previewSession'] as int;
      return pending.future;
    });
    final original = List.filled(498, 'a').join();
    const family = '👩‍👧‍👦';
    await _show(tester);
    await tester.enterText(_field, original);
    await tester.pumpAndSettle();
    await tester.tap(_mic);
    await tester.pump();
    await partial(tester, session, '$family and more');
    expect(_inline('$original $family'), findsOneWidget);
    expect(_draft(tester), original);
    pending.complete({'status': 'ok', 'text': '$family and more'});
    await tester.pumpAndSettle();
    expect(_draft(tester), '$original $family');
    expect(
      tester.widget<IconButton>(_iconButton('Dictate message')).onPressed,
      isNull,
    );
    expect(find.byTooltip('Send message'), findsOneWidget);
  });

  for (final action in ['cancel', 'type', 'background', 'drawer', 'route']) {
    testWidgets('$action cancels and discards a delayed result', (
      tester,
    ) async {
      final events = <String>[];
      final pending = Completer<Object?>();
      late int session;
      _bridge((call) {
        events.add(call.method);
        if (call.method != 'start') return Future.value(null);
        session = call.arguments['previewSession'] as int;
        return pending.future;
      });
      if (action == 'background') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await _show(tester);
      await tester.tap(_mic);
      await tester.pump();
      await partial(tester, session, 'Provisional words');
      expect(_inline('Provisional words'), findsOneWidget);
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
      expect(find.text('Provisional words'), findsNothing);
      expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
    });
  }
}
