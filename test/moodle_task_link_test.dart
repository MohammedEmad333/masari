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
}
