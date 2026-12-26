import '../models/deadline.dart';
import 'ics_parser.dart';
import 'localized_text.dart';
import 'pomodoro_state.dart';

/// User-facing notification copy; source-provided task/course names are
/// preserved exactly as entered or returned by Moodle.
class NotificationText {
  const NotificationText._();

  static String testTitle({required bool arabic}) =>
      arabic ? 'إشعارات مساري جاهزة' : 'Masari notifications are ready';

  static String testBody({required bool arabic}) => arabic
      ? 'سيُذكّرك مساري بمواعيد مهامك القادمة.'
      : 'Masari can remind you before upcoming deadlines.';

  static String pomodoroTitle(PomodoroState ended) => ended.onBreak
      ? (ended.arabic ? 'انتهت الاستراحة' : 'Break finished')
      : (ended.arabic ? 'انتهت جلسة التركيز' : 'Focus session finished');

  static String pomodoroBody(PomodoroState ended) => ended.onBreak
      ? (ended.arabic ? 'حان وقت العودة للتركيز.' : 'Time to focus again.')
      : (ended.arabic
            ? 'حان وقت استراحة 5 دقائق.'
            : 'Time for a 5-minute break.');

  static String dueSoon(Deadline deadline, {required bool arabic}) => arabic
      ? 'اقترب موعد: ${ownText(deadline.title, arabic: arabic)}'
      : 'Due soon: ${ownText(deadline.title, arabic: arabic)}';

  static String dueNow(Deadline deadline, {required bool arabic}) => arabic
      ? 'حان موعد: ${ownText(deadline.title, arabic: arabic)}'
      : 'Deadline now: ${ownText(deadline.title, arabic: arabic)}';

  static String remainingHours(int hours, {required bool arabic}) {
    if (hours % 24 == 0) {
      final days = hours ~/ 24;
      return arabic
          ? (days == 1
                ? 'تبقّى يوم واحد'
                : days == 2
                ? 'تبقّى يومان'
                : days <= 10
                ? 'تبقّى $days أيام'
                : 'تبقّى $days يومًا')
          : '$days ${days == 1 ? 'day' : 'days'} remaining';
    }
    return arabic
        ? (hours == 1
              ? 'تبقّت ساعة واحدة'
              : hours == 2
              ? 'تبقّت ساعتان'
              : hours <= 10
              ? 'تبقّى $hours ساعات'
              : 'تبقّى $hours ساعة')
        : '$hours ${hours == 1 ? 'hour' : 'hours'} remaining';
  }

  static String remainingMinutes(int minutes, {required bool arabic}) {
    if (minutes % 60 == 0) {
      return remainingHours(minutes ~/ 60, arabic: arabic);
    }
    return arabic
        ? (minutes == 1
              ? 'تبقّت دقيقة واحدة'
              : minutes == 2
              ? 'تبقّت دقيقتان'
              : minutes <= 10
              ? 'تبقّى $minutes دقائق'
              : 'تبقّى $minutes دقيقة')
        : '$minutes ${minutes == 1 ? 'minute' : 'minutes'} remaining';
  }

  static String body(Deadline deadline, String prefix, {required bool arabic}) {
    final course = deadline.course.isEmpty
        ? ''
        : '${ownText(deadline.course, arabic: arabic)} • ';
    return '$prefix • $course${formatDue(deadline.due, arabic: arabic)}';
  }
}
