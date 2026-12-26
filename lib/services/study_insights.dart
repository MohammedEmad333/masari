import '../models/deadline.dart';

/// Study dashboard calculations, independent of UI and the wall clock.
class StudyInsights {
  const StudyInsights._();

  static bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static List<Deadline> forDay(Iterable<Deadline> tasks, DateTime day) =>
      tasks.where((task) => sameDay(task.due, day)).toList()
        ..sort((a, b) => a.due.compareTo(b.due));

  static Map<DateTime, List<Deadline>> week(
    Iterable<Deadline> tasks,
    DateTime anchor, {
    int firstWeekday = DateTime.monday,
  }) {
    // Calendar fields, not 24-hour steps, so clock changes cannot shift a day.
    final first = anchor.day - (anchor.weekday - firstWeekday + 7) % 7;
    final days = [
      for (var i = 0; i < 7; i++)
        DateTime(anchor.year, anchor.month, first + i),
    ];
    return {for (final day in days) day: forDay(tasks, day)};
  }

  /// Conflicts are distinct tasks with matching due dates/times.
  static List<List<Deadline>> conflicts(Iterable<Deadline> tasks) {
    final byDue = <DateTime, List<Deadline>>{};
    for (final task in tasks) {
      byDue.putIfAbsent(task.due, () => []).add(task);
    }
    return byDue.values.where((group) => group.length > 1).toList()
      ..sort((a, b) => a.first.due.compareTo(b.first.due));
  }

  /// Older tasks are kept as history: Moodle does not say whether they were
  /// submitted, so they stop counting as overdue after a week.
  static bool isHistory(Deadline task, DateTime now) =>
      task.due.isBefore(now.subtract(const Duration(days: 7)));

  static List<Deadline> overdue(Iterable<Deadline> tasks, DateTime now) => tasks
      .where((task) => task.due.isBefore(now) && !isHistory(task, now))
      .toList();

  static int overdueCount(Iterable<Deadline> tasks, DateTime now) =>
      overdue(tasks, now).length;

  static int dueSoonCount(
    Iterable<Deadline> tasks,
    DateTime now, {
    Duration window = const Duration(days: 7),
  }) => tasks
      .where(
        (task) => !task.due.isBefore(now) && task.due.isBefore(now.add(window)),
      )
      .length;

  static double completionRate(int completed, int total) =>
      total == 0 ? 0 : completed / total;
}
