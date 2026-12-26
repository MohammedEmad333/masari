import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/models/deadline.dart';
import 'package:moodle_reminder/services/moodle_task_link.dart';

String? resolve({String url = '', String description = ''}) =>
    MoodleTaskLink.resolve(
      Deadline(
        uid: 'test',
        title: 'Study task',
        due: DateTime.utc(2030),
        url: url,
        description: description,
      ),
    )?.toString();

void main() {
  const site = 'https://moodle.example.edu';

  test('keeps ordinary links supplied by the feed', () {
    for (final url in [
      '$site/mod/assign/view.php?id=123',
      '$site/calendar/view.php?view=day&time=1893456000#event_12',
      'http://moodle.example.edu/mod/quiz/view.php?id=4',
      'https://example.edu/news?id=1',
    ]) {
      expect(resolve(url: url), url);
    }
  });

  test('never returns a link that carries credentials', () {
    for (final url in [
      '$site/calendar/export_execute.php?userid=1&authtoken=secret',
      '$site/calendar/export_execute.php',
      '$site/mod/assign/view.php?id=45&token=secret',
      '$site/mod/assign/view.php?id=45&WSTOKEN=secret',
      '$site/webservice/pluginfile.php/1/a.pdf?token=secret',
      '$site/tokenpluginfile.php/secret/1/a.pdf',
      '$site/my/#access_token=secret',
      'https://user:pass@moodle.example.edu/mod/assign/view.php?id=1',
    ]) {
      expect(resolve(url: url), isNull, reason: url);
      expect(resolve(description: 'See $url'), isNull, reason: url);
    }
  });

  test('ignores empty activity links and values that are not web links', () {
    for (final url in [
      '$site/mod/assign/view.php?id=',
      '$site/mod/assign/view.php',
      'javascript:alert(1)',
      'https://',
      '%%%',
      '$site/a?x=%E0%A4%A',
      '',
    ]) {
      expect(resolve(url: url), isNull, reason: url);
    }
  });

  test('falls back to a Moodle page in the description', () {
    const page = '$site/mod/quiz/view.php?id=45';
    expect(resolve(description: 'Open: $page.'), page);
    expect(resolve(description: '($page)'), page);
    expect(resolve(description: 'الرابط: $page؛'), page);
    expect(
      resolve(description: 'Read https://example.edu/a?id=1 then $page'),
      page,
    );
    expect(
      resolve(url: '$site/mod/assign/view.php?id=', description: page),
      page,
    );
    expect(resolve(description: 'https://example.edu/a?id=1'), isNull);
    expect(resolve(description: '$site/mod/quiz/view.php?id='), isNull);
  });

  final due = DateTime.utc(2030, 1, 2, 21, 59);
  Deadline event(String uid, {String title = 'Assignment #4 مستحق'}) =>
      Deadline(uid: uid, title: title, due: due);

  test('builds the calendar day from a Moodle event', () {
    final time = due.millisecondsSinceEpoch ~/ 1000;
    for (final (uid, base) in [
      ('123@moodle.example.edu', site),
      ('source-1:123@moodle.example.edu', site),
      ('123@example.edu/moodle', 'https://example.edu/moodle'),
    ]) {
      expect(
        MoodleTaskLink.calendarDay(event(uid)).toString(),
        '$base/calendar/view.php?view=day&time=$time#event_123',
      );
    }
    for (final uid in ['manual-1', 'abc@moodle.example.edu', '12@x', '']) {
      expect(MoodleTaskLink.calendarDay(event(uid)), isNull, reason: uid);
    }
  });

  test('borrows the page from the same task in a connected account', () {
    Deadline api(String title, int id) => Deadline(
      uid: 'api-$id',
      title: title,
      due: due,
      url: '$site/mod/assign/view.php?id=$id',
    );
    final task = event('123@moodle.example.edu');
    Uri? find(List<Deadline> others) =>
        MoodleTaskLink.resolve(task, others: [task, ...others]);
    expect(
      find([api('Assignment #4', 9)]).toString(),
      '$site/mod/assign/view.php?id=9',
    );
    expect(find([api('Assignment #', 9)]), isNull);
    expect(find([api('Quiz 1', 9)]), isNull);
    expect(find([api('Assignment #4', 9), api('Assignment #4', 10)]), isNull);
  });

  test('joins list stars with their text', () {
    expect(
      MoodleTaskLink.tidy(
        'ملاحظات:\n\n *\nالأولى.\n\n *\nالثانية.\n\n\n\nنهاية',
      ),
      'ملاحظات:\n• الأولى.\n• الثانية.\n\nنهاية',
    );
    expect(MoodleTaskLink.tidy('2 * 3\n*bold* text'), '2 * 3\n*bold* text');
  });
}
