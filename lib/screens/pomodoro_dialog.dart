import 'package:flutter/material.dart';

import '../services/pomodoro_clock.dart';
import '../services/pomodoro_session.dart';

/// Shows the shared countdown, which keeps running after this is closed.
class PomodoroDialog extends StatelessWidget {
  const PomodoroDialog({super.key, required this.arabic, this.session});

  final bool arabic;
  final PomodoroSession? session;

  String _label(String english, String arabicText) =>
      arabic ? arabicText : english;

  @override
  Widget build(BuildContext context) {
    final timer = session ?? PomodoroSession.instance;
    return ListenableBuilder(
      listenable: timer,
      builder: (context, _) => AlertDialog(
        scrollable: true,
        title: Text(_label('Pomodoro timer', 'مؤقت بومودورو')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(_label('Focus', 'تركيز')),
                ),
                ButtonSegment(
                  value: true,
                  label: Text(_label('Break', 'استراحة')),
                ),
              ],
              selected: {timer.onBreak},
              onSelectionChanged: (value) =>
                  timer.reset(breakMode: value.first),
            ),
            const SizedBox(height: 20),
            Text(
              PomodoroClock.display(timer.left),
              style: Theme.of(context).textTheme.displayLarge,
            ),
            const SizedBox(height: 8),
            Text(
              timer.finished
                  ? _label("Time's up!", 'انتهى الوقت!')
                  : _label(
                      'You can close this. We will notify you when time is up.',
                      'يمكنك إغلاق هذه النافذة، وسنرسل إشعارًا عند انتهاء الوقت.',
                    ),
              textAlign: TextAlign.center,
              style: timer.finished
                  ? Theme.of(context).textTheme.titleMedium
                  : Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton(
                  onPressed: () {
                    if (timer.running) return timer.pause();
                    if (timer.finished) {
                      timer.reset(breakMode: !timer.onBreak);
                    }
                    timer.start(arabic: arabic);
                  },
                  child: Text(
                    timer.running
                        ? _label('Pause', 'إيقاف مؤقت')
                        : !timer.finished
                        ? _label('Start', 'ابدأ')
                        : timer.onBreak
                        ? _label('Start focus', 'ابدأ التركيز')
                        : _label('Start break', 'ابدأ الاستراحة'),
                  ),
                ),
                OutlinedButton(
                  onPressed: timer.reset,
                  child: Text(_label('Reset', 'إعادة ضبط')),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_label('Close', 'إغلاق')),
          ),
        ],
      ),
    );
  }
}
