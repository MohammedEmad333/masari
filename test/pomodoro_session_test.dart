import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/screens/pomodoro_dialog.dart';
import 'package:moodle_reminder/services/notification_text.dart';
import 'package:moodle_reminder/services/pomodoro_clock.dart';
import 'package:moodle_reminder/services/pomodoro_session.dart';
import 'package:moodle_reminder/services/pomodoro_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Alerts implements PomodoroAlerts {
  final calls = <String>[];

  @override
  Future<void> schedule(PomodoroState state) async => calls.add('schedule');
  @override
  Future<void> cancel() async => calls.add('cancel');
  @override
  Future<void> finish(PomodoroState state) async =>
      calls.add(state.onBreak ? 'break over' : 'focus over');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('countdown survives closing the dialog and alerts at the end', (
    tester,
  ) async {
    var now = DateTime(2030);
    final alerts = _Alerts();
    final timer = PomodoroSession(alerts: alerts, now: () => now);
    addTearDown(timer.dispose);
    await tester.pumpWidget(
      MaterialApp(home: PomodoroDialog(arabic: false, session: timer)),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpWidget(const SizedBox());
    now = now.add(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(
      MaterialApp(home: PomodoroDialog(arabic: false, session: timer)),
    );
    expect(find.text('20:00'), findsOneWidget);

    now = now.add(const Duration(minutes: 20));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text("Time's up!"), findsOneWidget);
    expect(alerts.calls, ['schedule', 'focus over']);

    await tester.tap(find.text('Start break'));
    await tester.pump();
    expect(find.text('05:00'), findsOneWidget);
    expect(timer.running && timer.onBreak, isTrue);
    timer.pause();
    await tester.pump();
    expect(alerts.calls.last, 'cancel');
  });

  testWidgets('a running countdown is restored after a restart', (
    tester,
  ) async {
    var now = DateTime(2030);
    final first = PomodoroSession(alerts: _Alerts(), now: () => now)
      ..start(arabic: true);
    await tester.pump();
    await tester.pump();
    first.dispose();

    now = now.add(const Duration(minutes: 10));
    final alerts = _Alerts();
    final second = PomodoroSession(alerts: alerts, now: () => now);
    await second.restore();
    expect(second.running, isTrue);
    expect(second.left, const Duration(minutes: 15));
    second.dispose();

    // One that ended while closed was already announced by the alarm.
    now = now.add(const Duration(hours: 1));
    final third = PomodoroSession(alerts: alerts, now: () => now);
    await third.restore();
    expect(third.finished, isTrue);
    await tester.pump();
    expect(alerts.calls, isEmpty);
    third.dispose();
  });

  test('alert text matches the session that ended', () {
    expect(
      NotificationText.pomodoroTitle(const PomodoroState()),
      'Focus session finished',
    );
    expect(
      NotificationText.pomodoroTitle(
        const PomodoroState(onBreak: true, arabic: true),
      ),
      'انتهت الاستراحة',
    );
    expect(PomodoroClock.shortBreak.inMinutes, 5);
  });
}
