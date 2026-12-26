import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moodle_reminder/app_controller.dart';
import 'package:moodle_reminder/models/deadline.dart';
import 'package:moodle_reminder/screens/home_shell.dart';
import 'package:moodle_reminder/services/calendar_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(initializeDateFormatting);

  const page = 'https://moodle.example.edu/mod/assign/view.php?id=7';
  for (final (name, url, shown) in [
    ('shows an ordinary link', page, true),
    ('hides a link with a token', '$page&token=secret', false),
  ]) {
    testWidgets('task details $name', (tester) async {
      tester.view.physicalSize = const Size(500, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final controller =
          AppController(CalendarRepository(), reminderScheduler: () async {})
            ..initialized = true
            ..locale = const Locale('en')
            ..manualDeadlines = [
              Deadline(
                uid: 'a',
                title: 'Essay',
                due: DateTime.now().add(const Duration(days: 1)),
                url: url,
              ),
            ];
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: HomeShell(controller: controller)),
      );
      await tester.pump();
      await tester.tap(find.text('Tasks').last);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Essay').last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(BottomSheet), findsOneWidget);
      final matcher = shown ? findsOneWidget : findsNothing;
      expect(find.text('Open in Moodle'), matcher);
      expect(find.text('Copy link'), matcher);
      expect(find.textContaining('token=secret'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
