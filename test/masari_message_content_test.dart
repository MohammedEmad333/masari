import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/screens/masari_chat_message_bubble.dart';

void main() {
  Future<String> show(WidgetTester tester, String text) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MasariChatMessageBubble(
              text: text,
              fromUser: false,
              arabic: false,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    return tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((text) => text.data ?? text.textSpan!.toPlainText())
        .join('\n');
  }

  testWidgets('stars stay in maths and vanish around emphasis', (tester) async {
    for (final maths in ['2*3*4 = 24', '2 * 3 * 4', 'a*b*c', '2**3**2']) {
      expect(await show(tester, maths), maths);
    }
    expect(
      await show(tester, 'An *easy* and **bold** x'),
      'An easy and bold x',
    );
    expect(await show(tester, 'و**مهم** جدًا'), 'ومهم جدًا');
    expect(
      await show(tester, '## **Title**\n* one\n- two'),
      'Title\n• one\n• two',
    );
    expect(await show(tester, 'Use `a*b*c` now'), 'Use a*b*c now');
  });

  testWidgets('code keeps its text exactly, even when unfinished', (
    tester,
  ) async {
    expect(
      await show(tester, 'Try:\n```python\nx = 2 ** 3\n# note\n```\nDone'),
      'Try:\nx = 2 ** 3\n# note\nDone',
    );
    expect(await show(tester, '```\nint *p;'), 'int *p;');
  });

  testWidgets('tables become rows and columns', (tester) async {
    await show(
      tester,
      'Compare:\n| Name | Use |\n|:--|--:|\n| **RAM** | fast \\| small |\n| Disk |\nEnd',
    );
    expect(tester.widget<Table>(find.byType(Table)).children, hasLength(3));
    expect(find.text('RAM'), findsOneWidget);
    expect(find.text('fast | small'), findsOneWidget);
    expect(find.textContaining('---'), findsNothing);
    // A bar in ordinary text is not a table.
    expect(await show(tester, 'P(A|B)\nnext'), 'P(A|B)\nnext');
    expect(find.byType(Table), findsNothing);
  });
}
