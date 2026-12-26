import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/app_controller.dart';
import 'package:moodle_reminder/models/deadline.dart';
import 'package:moodle_reminder/screens/ai_assistant_screen.dart';
import 'package:moodle_reminder/screens/home_shell.dart';
import 'package:moodle_reminder/screens/local_courses_screen.dart';
import 'package:moodle_reminder/services/calendar_repository.dart';
import 'package:moodle_reminder/services/local_course_library.dart';
import 'package:moodle_reminder/services/localized_text.dart';
import 'package:moodle_reminder/services/course_share_codec.dart';
import 'package:moodle_reminder/services/study_insights.dart';
import 'package:moodle_reminder/screens/task_plans_screen.dart';
import 'package:moodle_reminder/theme/masari_theme.dart';
import 'package:moodle_reminder/theme/masari_course_colors.dart';
import 'package:moodle_reminder/theme/masari_components.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home, {bool arabic = false}) => MaterialApp(
  locale: Locale(arabic ? 'ar' : 'en'),
  supportedLocales: const [Locale('en'), Locale('ar')],
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: home,
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(prepareDateFormatting);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  Deadline task(
    String title,
    int days, {
    String course = '',
    String description = '',
    int priority = 1,
  }) => Deadline(
    uid: title,
    title: title,
    due: DateTime(today.year, today.month, today.day + days, 12),
    course: course,
    description: description,
    priority: priority,
  );

  Future<AppController> openShell(
    WidgetTester tester, {
    List<Deadline> tasks = const [],
    bool arabic = false,
    int tab = 0,
    void Function(AppController)? setup,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app =
        AppController(CalendarRepository(), reminderScheduler: () async {})
          ..initialized = true
          ..locale = Locale(arabic ? 'ar' : 'en')
          ..deadlines = tasks;
    setup?.call(app);
    addTearDown(app.dispose);
    await tester.pumpWidget(_app(HomeShell(controller: app), arabic: arabic));
    await _settle(tester);
    await tester.tap(find.byType(NavigationDestination).at(tab));
    await _settle(tester);
    return app;
  }

  test('Arabic and English counts agree with their number', () {
    String days(int n) => CountNoun.day.text(n, arabic: true);
    expect([0, 1, 2, 3, 10, 11, 99, 100, 103].map(days), [
      '0 أيام',
      'يوم واحد',
      'يومان',
      '3 أيام',
      '10 أيام',
      '11 يومًا',
      '99 يومًا',
      '100 يوم',
      '103 أيام',
    ]);
    expect(
      CountNoun.hour.text(2, arabic: true, afterPreposition: true),
      'ساعتين',
    );
    expect(CountNoun.file.text(1, arabic: false), '1 file');
    expect(CountNoun.file.text(0, arabic: false), '0 files');
  });

  testWidgets('long task details scroll and keep Mark completed reachable', (
    tester,
  ) async {
    final app = await openShell(
      tester,
      tab: 1,
      tasks: [task('Essay', 2, description: 'Read and answer in full. ' * 200)],
    );
    await tester.tap(find.text('Essay'));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    // Reminder choices sit below the description and update in place.
    final chip = find.widgetWithText(FilterChip, '3 days');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip.hitTestable());
    await _settle(tester);
    expect(tester.widget<FilterChip>(chip).selected, isTrue);
    expect(chip.hitTestable(), findsOneWidget);

    await tester.tap(find.text('Mark completed').hitTestable());
    await _settle(tester);
    expect(app.completedIds, contains('Essay'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every upcoming task is reachable', (tester) async {
    await openShell(
      tester,
      tab: 1,
      tasks: [for (var i = 1; i <= 18; i++) task('Homework $i', i)],
    );
    final list = find.byType(Scrollable).hitTestable().first;
    await tester.scrollUntilVisible(
      find.text('Show all 18'),
      300,
      scrollable: list,
    );
    expect(find.text('Homework 18'), findsNothing);
    await tester.tap(find.text('Show all 18'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Homework 18'),
      300,
      scrollable: list,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('course summary separates overdue and its sheet lists all', (
    tester,
  ) async {
    await openShell(
      tester,
      tab: 3,
      tasks: [
        task('Old', -3, course: 'Physics'),
        for (var i = 1; i <= 12; i++) task('Lab $i', i, course: 'Physics'),
      ],
    );
    expect(find.textContaining('12 upcoming • 1 overdue'), findsOneWidget);
    expect(find.textContaining('next: Overdue'), findsNothing);
    await tester.tap(find.text('Physics'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    final sheet = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(find.text('Old'), 200, scrollable: sheet);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('priority is shown and only overdue counts are red', (
    tester,
  ) async {
    await openShell(
      tester,
      tab: 1,
      tasks: [task('Exam', -1, priority: 3), task('Quiz', 1, priority: 2)],
    );
    expect(find.text('Urgent'), findsOneWidget);
    expect(find.text('High priority'), findsOneWidget);
    final badges = tester
        .widgetList<MasariCountBadge>(find.byType(MasariCountBadge))
        .where((badge) => badge.alert);
    expect(badges.single.count, '1');
    // "My tasks today" has nothing to count, so it shows no badge.
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('0')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('calendar keeps past and completed deadlines on their day', (
    tester,
  ) async {
    await openShell(
      tester,
      tab: 2,
      tasks: [
        Deadline(uid: 'past', title: 'Past quiz', due: today),
        Deadline(uid: 'done', title: 'Done lab', due: today),
      ],
      setup: (app) => app.completedIds = {'done'},
    );
    await tester.scrollUntilVisible(
      find.text('Done lab'),
      100,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(find.text('Past quiz'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an old sync shows its date', (tester) async {
    await openShell(
      tester,
      setup: (app) => app.lastSync = DateTime(2026, 1, 5, 9, 7),
    );
    expect(find.textContaining('Last synced Jan 5, 9:07'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pull to sync is offered on Tasks only when it can work', (
    tester,
  ) async {
    await openShell(tester, tab: 1);
    expect(find.byType(RefreshIndicator), findsNothing);
    expect(find.textContaining('Pull down'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await openShell(
      tester,
      tab: 1,
      setup: (app) => app.calendarConnected = true,
    );
    expect(find.textContaining('Pull down'), findsOneWidget);
    expect(find.byType(RefreshIndicator).hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Arabic dates and counts use one set of digits', (tester) async {
    await openShell(
      tester,
      arabic: true,
      tasks: [task('واجب', 3)],
      setup: (app) => app.lastSync = DateTime(2026, 1, 5, 9, 7),
    );
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .join('\n');
    expect(texts, contains('موعد واحد هذا الأسبوع'));
    expect(texts, contains('9:07'));
    expect(texts, isNot(matches(RegExp('[٠-٩]'))));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('time left does not squeeze the title at large Arabic text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openShell(
      tester,
      arabic: true,
      tab: 1,
      tasks: [
        Deadline(
          uid: 'a',
          title: 'مراجعة',
          due: now.add(const Duration(hours: 45, minutes: 36)),
        ),
      ],
    );
    tester.view.physicalSize = const Size(400, 1600);
    await _settle(tester);
    // Below the date it can use the full width, so no word is cut off.
    final left = find.textContaining('متبقي').hitTestable().first;
    final title = find.text('مراجعة').hitTestable().first;
    expect(
      tester.getTopLeft(left).dy,
      greaterThan(tester.getBottomLeft(title).dy),
    );
    expect(tester.getSize(title).width, greaterThan(80));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a task due today is listed once', (tester) async {
    final soon = DateTime(today.year, today.month, today.day, 23, 59, 59);
    await openShell(
      tester,
      tab: 1,
      tasks: [Deadline(uid: 't', title: 'Tonight', due: soon)],
    );
    expect(find.text('Tonight'), findsOneWidget);
    expect(find.text('Nothing due after today'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home insights match Tasks and open their list', (tester) async {
    await openShell(tester, tasks: [task('Recent', -2), task('Ancient', -40)]);
    final card = find.ancestor(
      of: find.text('Overdue'),
      matching: find.byType(Card),
    );
    expect(find.descendant(of: card, matching: find.text('1')), findsOneWidget);
    await tester.ensureVisible(card);
    await tester.pump();
    await tester.tap(card);
    await _settle(tester);
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('Recent')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Ancient')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a card completes in one tap and can be undone', (tester) async {
    final app = await openShell(tester, tab: 1, tasks: [task('Lab', 2)]);
    await tester.tap(find.byType(Checkbox).hitTestable());
    await _settle(tester);
    expect(app.completedIds, isNotEmpty);
    // The message must not cover the pinned button.
    expect(find.text('Add task').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(app.completedIds, isEmpty);
    expect(find.text('Undo'), findsNothing);

    await tester.tap(find.byType(Checkbox).hitTestable());
    await _settle(tester);
    await tester.pump(const Duration(seconds: 6));
    await _settle(tester);
    expect(find.text('Undo'), findsNothing);
    expect(app.completedIds, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a checkbox inside a course sheet updates in place', (
    tester,
  ) async {
    await openShell(tester, tab: 3, tasks: [task('Lab', 2, course: 'Physics')]);
    await tester.tap(find.text('Physics'));
    await _settle(tester);
    final box = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Checkbox),
    );
    await tester.tap(box);
    await _settle(tester);
    expect(tester.widget<Checkbox>(box).value, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  test('quick changes reschedule reminders one at a time', () async {
    var active = 0;
    var most = 0;
    final app = AppController(
      CalendarRepository(),
      reminderScheduler: () async {
        active++;
        if (active > most) most = active;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
      },
    );
    addTearDown(app.dispose);
    final lab = task('Lab', 2);
    await Future.wait([app.toggleCompleted(lab), app.toggleCompleted(lab)]);
    expect(most, 1);
    expect(app.completedIds, isEmpty);
  });

  test('a failed reminder keeps the completed task', () async {
    final app = AppController(
      CalendarRepository(),
      reminderScheduler: () async => throw StateError('no alarms'),
    );
    addTearDown(app.dispose);
    await app.toggleCompleted(task('Lab', 2));
    expect(app.completedIds, isNotEmpty);
    expect(app.reminderSchedulingFailed, isTrue);
  });

  testWidgets('Home lists the next three tasks', (tester) async {
    await openShell(
      tester,
      tasks: [for (var i = 1; i <= 5; i++) task('Essay $i', i)],
    );
    await tester.scrollUntilVisible(find.text('Essay 3'), 100);
    expect(find.text('Essay 4'), findsNothing);
    await tester.scrollUntilVisible(find.text('All tasks'), -100);
    await tester.tap(find.text('All tasks'));
    await _settle(tester);
    expect(find.widgetWithText(AppBar, 'Tasks'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('courses have distinct, readable colours', (tester) async {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
      return x > y ? x / y : y / x;
    }

    final names = [
      'Physics',
      'Maths',
      'Art',
      'فيزياء',
      'IT',
      'Law',
      'PE',
      'Bio',
    ];
    for (final theme in [MasariTheme.light, MasariTheme.dark]) {
      late Set<Color> used;
      await tester.pumpWidget(
        Theme(
          data: theme,
          child: Builder(
            builder: (context) {
              final colors = MasariCourseColors(names);
              used = {for (final name in names) colors.of(context, name)};
              return const SizedBox();
            },
          ),
        ),
      );
      final scheme = theme.colorScheme;
      expect(used, hasLength(8));
      for (final color in used) {
        // The avatar letter sits on this colour; dots sit on cards.
        expect(contrast(color, scheme.onPrimary), greaterThan(4.5));
        expect(contrast(color, scheme.surface), greaterThan(3));
      }
      for (final background in [
        scheme.surface,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
      ]) {
        expect(contrast(scheme.onSurfaceVariant, background), greaterThan(4.5));
        expect(contrast(scheme.primary, background), greaterThan(4.5));
      }
      expect(
        contrast(scheme.onSecondaryContainer, scheme.secondaryContainer),
        greaterThan(4.5),
      );
    }
  });

  testWidgets('search opens from the top bar and back closes it', (
    tester,
  ) async {
    await openShell(tester, tab: 1, tasks: [task('Lab', 2), task('Essay', 3)]);
    expect(find.byType(TextField).hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('Search tasks'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField).hitTestable(), 'lab');
    await _settle(tester);
    expect(find.text('Essay').hitTestable(), findsNothing);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.widgetWithText(AppBar, 'Tasks'), findsOneWidget);
    expect(find.text('Essay').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('course chips filter tasks and tap again to clear', (
    tester,
  ) async {
    await openShell(
      tester,
      tab: 1,
      tasks: [
        task('Lab', 2, course: 'Physics'),
        task('Essay', 3, course: 'Art'),
      ],
    );
    final chip = find.widgetWithText(ChoiceChip, 'Physics');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await _settle(tester);
    expect(find.text('Lab').hitTestable(), findsOneWidget);
    expect(find.text('Essay').hitTestable(), findsNothing);
    await tester.tap(chip);
    await _settle(tester);
    expect(find.text('Essay').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Settings is its own page and follows a language change', (
    tester,
  ) async {
    await openShell(tester, tab: 4);
    expect(find.text('Language'), findsNothing);
    await tester.tap(find.text('Settings'));
    await _settle(tester);
    await tester.tap(find.text('العربية'));
    await _settle(tester);
    expect(find.widgetWithText(AppBar, 'الإعدادات'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('disconnecting from Settings returns to Home', (tester) async {
    await openShell(
      tester,
      tab: 4,
      setup: (app) => app.calendarConnected = true,
    );
    await tester.tap(find.text('Settings'));
    await _settle(tester);
    final button = find.text('Disconnect Moodle');
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await _settle(tester);
    await tester.tap(find.text('Disconnect'));
    // Clearing saved data goes through platform channels.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await _settle(tester);
    }
    expect(find.widgetWithText(AppBar, 'Home'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a day in Week opens that day in the calendar', (tester) async {
    await openShell(tester, tab: 2, tasks: [task('Lab', 0)]);
    await tester.tap(find.text('Week'));
    await _settle(tester);
    expect(find.text('Add task').hitTestable(), findsOneWidget);
    // Off-stage tabs also mention the task, so scroll within Week.
    await tester.scrollUntilVisible(
      find.text('Lab').hitTestable(),
      100,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.tap(find.text('Lab').hitTestable());
    await _settle(tester);
    expect(find.byType(MasariCountBadge), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('week can start on the same day as the calendar', () {
    final saturday = DateTime(2030, 1, 12);
    for (var day = 12; day < 19; day++) {
      expect(
        StudyInsights.week(
          const [],
          DateTime(2030, 1, day),
          firstWeekday: DateTime.saturday,
        ).keys.first,
        saturday,
      );
    }
  });

  testWidgets('Android back goes Home before leaving', (tester) async {
    await openShell(tester, tab: 3);
    expect(find.widgetWithText(AppBar, 'Courses'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.widgetWithText(AppBar, 'Home'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the calendar link has its own Connect button', (tester) async {
    await openShell(tester);
    await tester.tap(find.text('Connect your university calendar'));
    await _settle(tester);
    final connect = tester.getCenter(find.text('Connect this link')).dy;
    expect(
      connect,
      greaterThan(tester.getCenter(find.text('Moodle calendar URL')).dy),
    );
    expect(
      connect,
      lessThan(
        tester.getCenter(find.text('Or connect using university sign-in')).dy,
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing an extra calendar asks first', (tester) async {
    await openShell(
      tester,
      tab: 4,
      setup: (app) =>
          app.additionalCalendarUrls = ['https://example.edu/export.php'],
    );
    await tester.tap(find.text('Settings'));
    await _settle(tester);
    final remove = find.byTooltip('Remove calendar');
    await tester.scrollUntilVisible(
      remove,
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.ensureVisible(remove);
    await tester.pump();
    await tester.tap(remove);
    await _settle(tester);
    expect(find.text('Remove calendar?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(remove, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('task plans separate finished tasks and confirm deletion', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'task_plans_v1':
          '{"Now":{"deadlineId":"Now","steps":[{"id":"1","title":"Read",'
          '"scheduledFor":"2030-01-01T00:00:00.000","status":"notStarted"}]}}',
    });
    final current = task('Now', 1);
    await tester.pumpWidget(
      _app(
        TaskPlansScreen(
          arabic: false,
          deadlines: [current, task('Ancient', -40), task('Finished', 2)],
          completedIds: {task('Finished', 2).stableKey},
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('Ancient'), findsNothing);
    expect(find.text('Finished'), findsNothing);
    await tester.tap(find.byTooltip('Delete step'));
    await _settle(tester);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(find.text('Read'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete step'));
    await _settle(tester);
    await tester.tap(find.text('Delete'));
    await _settle(tester);
    expect(find.text('Read'), findsNothing);
    await tester.tap(find.text('Completed and older tasks (2)'));
    await _settle(tester);
    expect(find.text('Ancient'), findsOneWidget);
    expect(find.text('Finished'), findsOneWidget);
  });

  test('deadline colours are readable on their card', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
      return x > y ? x / y : y / x;
    }

    for (final (background, colors) in [
      (
        MasariColors.surfaceLight,
        [
          MasariColors.dueTodayLight,
          MasariColors.dueSoonLight,
          MasariColors.dueThisWeekLight,
        ],
      ),
      (
        MasariColors.surfaceDark,
        [
          MasariColors.dueTodayDark,
          MasariColors.dueSoonDark,
          MasariColors.dueThisWeekDark,
        ],
      ),
    ]) {
      for (final color in colors) {
        expect(contrast(color, background), greaterThan(4.5));
      }
    }
  });

  test('a shared course keeps its long links', () {
    final library = LocalCourseLibrary(Directory.systemTemp);
    final url = 'https://example.edu/${'a' * 600}';
    final link = CourseShareCodec.encode(
      LocalCourse(
        id: 'c',
        name: 'Physics',
        chapters: [
          CourseChapter(
            id: 'h',
            name: 'Motion',
            materials: [library.createLink('Slides', url)],
          ),
        ],
      ),
    );
    final course = CourseShareCodec.decode(link, library);
    expect(course.chapters.single.materials.single.value, url);
  });

  testWidgets('assistant has a back button and keeps its chats', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const AiAssistantScreen(arabic: false),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.byTooltip('Chats'));
    await _settle(tester);
    expect(find.byType(Drawer), findsOneWidget);
    await tester.tapAt(const Offset(780, 300));
    await _settle(tester);
    await tester.tap(find.byType(BackButton));
    await _settle(tester);
    expect(find.byType(AiAssistantScreen), findsNothing);
  });

  testWidgets('library accepts a long link and shows the QR code', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('masari_ui');
    addTearDown(() => folder.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    Future<void> io() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await tester.runAsync(
      () => LocalCourseLibrary(folder).save(const [
        LocalCourse(
          id: 'c',
          name: 'Physics',
          chapters: [CourseChapter(id: 'h', name: 'Motion')],
        ),
      ]),
    );
    await tester.pumpWidget(_app(const LocalCoursesScreen(arabic: false)));
    await io();
    expect(find.text('1 chapter • 0 materials'), findsOneWidget);
    await tester.tap(find.text('Physics'));
    await _settle(tester);
    await tester.tap(find.text('Motion'));
    await _settle(tester);
    await tester.tap(find.text('Add link'));
    await _settle(tester);

    Finder field(String label) => find.widgetWithText(TextField, label);
    await tester.enterText(field('Link title'), 'Slides');
    await tester.enterText(field('Link address'), 'not a link');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.textContaining('starting with https://'), findsOneWidget);

    final url = 'https://example.edu/${'a' * 300}';
    await tester.enterText(field('Link address'), url);
    await tester.tap(find.text('Save'));
    await io();
    expect(find.text('Slides'), findsOneWidget);
    final saved = await tester.runAsync(LocalCourseLibrary(folder).load);
    expect(saved!.single.chapters.single.materials.single.value, url);

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await _settle(tester);
    await tester.tap(find.text('Show QR code'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Course QR code'), findsOneWidget);
  });
}
