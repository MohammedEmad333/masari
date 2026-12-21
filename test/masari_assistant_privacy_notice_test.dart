import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/screens/ai_assistant_screen.dart';
import 'package:moodle_reminder/screens/masari_assistant_privacy_notice.dart';
import 'package:moodle_reminder/theme/masari_theme.dart';

void main() {
  for (final arabic in [false, true]) {
    for (final dark in [false, true]) {
      testWidgets(
        'assistant privacy guidance fits narrow screens in ${arabic ? 'Arabic' : 'English'}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? MasariTheme.dark : MasariTheme.light,
              home: Directionality(
                textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: MasariAssistantPrivacyNotice(arabic: arabic),
                    ),
                  ),
                ),
              ),
            ),
          );

          expect(
            find.text(arabic ? 'خصوصية المساعد' : 'Assistant privacy'),
            findsOneWidget,
          );
          expect(find.byIcon(Icons.privacy_tip_outlined), findsOneWidget);
          expect(find.byType(Card), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'privacy notice explains chat context and sensitive information only',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: MasariAssistantPrivacyNotice(arabic: false)),
        ),
      );

      expect(find.textContaining('up to 12 recent messages'), findsOneWidget);
      expect(find.textContaining('calendar tokens'), findsOneWidget);
      expect(find.textContaining('Groq'), findsNothing);
      expect(find.textContaining('TokenRouter'), findsNothing);
      expect(find.textContaining('cannot read tasks'), findsNothing);
    },
  );

  for (final arabic in [false, true]) {
    testWidgets('canceling the notice preserves the draft ($arabic)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(home: AiAssistantScreen(arabic: arabic)),
      );
      final composer = find.byType(TextField);
      await tester.enterText(composer, 'Explain fractions');
      await tester.pump();
      final send = find.byTooltip(arabic ? 'إرسال الرسالة' : 'Send message');
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.byType(MasariAssistantPrivacyNotice), findsOneWidget);
      expect(
        find.text(arabic ? 'إشعار الخصوصية' : 'Privacy notice'),
        findsOneWidget,
      );
      expect(find.textContaining('Groq'), findsNothing);
      expect(find.textContaining('TokenRouter'), findsNothing);
      expect(
        find.textContaining(arabic ? 'رموز تقويم' : 'calendar tokens'),
        findsOneWidget,
      );
      expect(
        find.text(arabic ? 'أوافق وأرسل' : 'Agree and send'),
        findsOneWidget,
      );
      await tester.tap(find.text(arabic ? 'إلغاء' : 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(MasariAssistantPrivacyNotice), findsNothing);
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'Explain fractions',
      );
    });
  }
}
