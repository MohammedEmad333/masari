import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/screens/masari_assistant_composer.dart';
import 'package:moodle_reminder/theme/masari_theme.dart';

void main() {
  for (final arabic in [false, true]) {
    testWidgets(
      'mic and Send share the bar when a draft is present, mirrored ($arabic)',
      (tester) async {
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
        final mic = find.byTooltip(
          arabic ? 'إملاء الرسالة' : 'Dictate message',
        );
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
        expect(mic, findsOneWidget);
        expect(send, findsOneWidget);
        expect(bar.contains(tester.getCenter(mic)), isTrue);
        expect((tester.getCenter(send).dx < tester.getCenter(mic).dx), arabic);
        await tester.tap(mic);
        expect(dictates, 2);
        expect(bar.contains(tester.getCenter(send)), isTrue);
        expect(sends, 0);
        await tester.tap(send);
        expect(sends, 1);
        await tester.enterText(field, '');
        await tester.pump();
        expect(mic, findsOneWidget);
        expect(send, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('long RTL dictation stays inside the bar without enabling Send', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController(text: '   ');
    addTearDown(controller.dispose);
    final preview = List.filled(12, 'أريد مراجعة الدرس اليوم').join(' ');
    var cancels = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: MasariAssistantComposer(
              controller: controller,
              arabic: true,
              loading: false,
              dictating: true,
              dictationPreview: preview,
              onSend: () => fail('A partial must not send'),
              onDictate: () => cancels++,
            ),
          ),
        ),
      ),
    );
    final bar = tester.getRect(
      find.byKey(const ValueKey('assistant-message-bar')),
    );
    final text = find.text(preview);
    final stop = find.byTooltip('إلغاء الإملاء');
    final scroll = find.byType(SingleChildScrollView);
    final bounds = tester.getRect(scroll);
    expect(bar.contains(bounds.topLeft), isTrue);
    expect(bar.contains(bounds.bottomRight), isTrue);
    expect(bounds.left, greaterThan(tester.getRect(stop).right));
    expect(text, findsOneWidget);
    final previewScroll = tester.state<ScrollableState>(
      find.descendant(of: scroll, matching: find.byType(Scrollable)),
    );
    expect(previewScroll.position.maxScrollExtent, greaterThan(0));
    expect(previewScroll.position.axisDirection, AxisDirection.up);
    expect(previewScroll.position.pixels, 0);
    expect(find.byTooltip('إرسال الرسالة'), findsNothing);
    expect(controller.text, '   ');
    await tester.tap(stop);
    expect(cancels, 1);
    expect(tester.takeException(), isNull);
  });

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
