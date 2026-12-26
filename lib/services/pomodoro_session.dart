import 'dart:async';

import 'package:flutter/foundation.dart';

import 'notification_service.dart';
import 'pomodoro_clock.dart';
import 'pomodoro_state.dart';

/// Alerts for the end of a session. Replaceable so tests need no platform.
class PomodoroAlerts {
  const PomodoroAlerts();

  Future<void> schedule(PomodoroState state) =>
      NotificationService.schedulePomodoro(state);
  Future<void> cancel() => NotificationService.cancelPomodoro();
  Future<void> finish(PomodoroState state) =>
      NotificationService.finishPomodoro(state);
}

/// The one Pomodoro countdown. It outlives the dialog that shows it.
class PomodoroSession extends ChangeNotifier {
  PomodoroSession({
    this.alerts = const PomodoroAlerts(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static final instance = PomodoroSession();

  final PomodoroAlerts alerts;
  final DateTime Function() _now;
  PomodoroState _state = const PomodoroState();
  Timer? _timer;
  bool _touched = false;
  Future<void> _work = Future.value();

  bool get onBreak => _state.onBreak;
  bool get running => _state.endsAt != null;
  bool get finished => !running && _state.left == Duration.zero;
  Duration get left {
    final end = _state.endsAt;
    if (end == null) return _state.left;
    return PomodoroClock.remaining(
      session: end.difference(_now()),
      elapsed: Duration.zero,
    );
  }

  /// Picks up a countdown from before the app was closed.
  Future<void> restore() async {
    final PomodoroState? saved;
    try {
      saved = await PomodoroState.load();
    } catch (_) {
      return;
    }
    if (saved == null || _touched) return;
    _state = saved;
    if (running) {
      // The scheduled alert already covers a session that ended meanwhile.
      left == Duration.zero ? _stopAt(Duration.zero) : _startTicking();
    }
    notifyListeners();
  }

  void start({required bool arabic}) {
    if (running || _state.left == Duration.zero) return;
    _set(
      PomodoroState(
        onBreak: onBreak,
        left: _state.left,
        endsAt: _now().add(_state.left),
        arabic: arabic,
      ),
    );
    final started = _state;
    _startTicking();
    _run(() => alerts.schedule(started));
  }

  void pause() {
    if (!running) return;
    _stopAt(left);
    _run(alerts.cancel);
  }

  void reset({bool? breakMode}) {
    final next = breakMode ?? onBreak;
    _timer?.cancel();
    _set(
      PomodoroState(
        onBreak: next,
        left: next ? PomodoroClock.shortBreak : PomodoroClock.focus,
        arabic: _state.arabic,
      ),
    );
    _run(alerts.cancel);
  }

  void _startTicking() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (left > Duration.zero) return notifyListeners();
      _stopAt(Duration.zero);
      final ended = _state;
      _run(() => alerts.finish(ended));
    });
  }

  void _stopAt(Duration value) {
    _timer?.cancel();
    _set(PomodoroState(onBreak: onBreak, left: value, arabic: _state.arabic));
  }

  void _set(PomodoroState value) {
    _touched = true;
    _state = value;
    notifyListeners();
    _run(value.save);
  }

  /// Runs in order, so a quick start and pause cannot leave an alert behind.
  /// The countdown itself must keep working when alerts are unavailable.
  void _run(Future<void> Function() action) {
    _work = _work.then((_) => action()).catchError((Object error) {
      debugPrint('Pomodoro update failed: ${error.runtimeType}');
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
