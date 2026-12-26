import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'pomodoro_clock.dart';

/// What must survive closing the timer or the app. [endsAt] is set only while
/// the countdown is running; otherwise [left] holds the paused time.
class PomodoroState {
  const PomodoroState({
    this.onBreak = false,
    this.left = PomodoroClock.focus,
    this.endsAt,
    this.arabic = false,
  });

  final bool onBreak;
  final Duration left;
  final DateTime? endsAt;

  /// Language of the alert, which can fire while the app is closed.
  final bool arabic;

  static const _key = 'pomodoro_timer_v1';

  static Future<PomodoroState?> load() async {
    final prefs = await SharedPreferences.getInstance();
    // The background isolate keeps its own copy of the preferences.
    await prefs.reload();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final end = json['endsAt'] as int?;
      return PomodoroState(
        onBreak: json['onBreak'] as bool,
        left: Duration(milliseconds: json['left'] as int),
        endsAt: end == null ? null : DateTime.fromMillisecondsSinceEpoch(end),
        arabic: json['arabic'] as bool,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'onBreak': onBreak,
        'left': left.inMilliseconds,
        'endsAt': endsAt?.millisecondsSinceEpoch,
        'arabic': arabic,
      }),
    );
  }
}
