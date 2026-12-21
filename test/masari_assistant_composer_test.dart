import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/screens/masari_assistant_composer.dart';
import 'package:moodle_reminder/theme/masari_theme.dart';

void main() {
  for (final arabic in [false, true]) {
    testWidgets('one trailing action in the bar, mirrored ($arabic)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var sends = 0;
      var dictates = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: MasariTheme.dark,
          home: Directionality(
            textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
            child: Scaffold(
              body: MasariAssistantComposer(
                controller: controller,
                arabic: arabic,
                loading: false,
                onSend: () => sends++,
                onDictate: () => dictates++,
              ),
            ),
          ),
        ),
      );
      final mic = find.byTooltip(arabic ? 'إملاء الرسالة' : 'Dictate message');
      final send = find.byTooltip(arabic ? 'إرسال الرسالة' : 'Send message');
      final field = find.byType(TextField);
      final bar = tester.getRect(
        find.byKey(const ValueKey('assistant-message-bar')),
      );
      expect(mic, findsOneWidget);
      expect(send, findsNothing);
      expect(bar.contains(tester.getCenter(mic)), isTrue);
      expect((tester.getCenter(mic).dx < tester.getCenter(field).dx), arabic);
      expect(
        find.textContaining(
          arabic ? 'سيتم إرسال نص سؤالك' : 'shares your question',
        ),
        findsNothing,
      );
      await tester.enterText(field, '   ');
      await tester.pump();
      expect(mic, findsOneWidget);
      await tester.tap(mic);
      expect(dictates, 1);
      expect(sends, 0);
      await tester.enterText(field, 'Help me study');
      await tester.pump();
      expect(mic, findsNothing);
      expect(send, findsOneWidget);
      expect(bar.contains(tester.getCenter(send)), isTrue);
      expect(sends, 0);
      await tester.tap(send);
      expect(sends, 1);
      await tester.enterText(field, '');
      await tester.pump();
      expect(mic, findsOneWidget);
      expect(send, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('disabled controls and send progress do not offer mic or send', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    Future<void> show({required bool loading, required bool enabled}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MasariAssistantComposer(
              controller: controller,
              arabic: false,
              loading: loading,
              enabled: enabled,
              onSend: () => fail('Unexpected send'),
              onDictate: () => fail('Unexpected mic'),
            ),
          ),
        ),
      );
    }

    await show(loading: false, enabled: false);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, false);
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
    await show(loading: true, enabled: true);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
  });
}
