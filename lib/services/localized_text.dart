import 'dart:ui' show TextDirection;

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' hide TextDirection;

/// Loads date names and keeps Arabic dates on the same digits (0-9) as every
/// other number in the app. Each isolate must call this before formatting.
Future<void> prepareDateFormatting() async {
  await initializeDateFormatting();
  DateFormat.useNativeDigitsByDefaultFor('ar', false);
}

/// Counted nouns with correct English and Arabic number agreement.
enum CountNoun {
  day('day', 'يوم', 'يوم واحد', 'يومان', 'أيام', 'يومًا'),
  hour('hour', 'ساعة', 'ساعة واحدة', 'ساعتان', 'ساعات', 'ساعة'),
  minute('minute', 'دقيقة', 'دقيقة واحدة', 'دقيقتان', 'دقائق', 'دقيقة'),
  deadline('deadline', 'موعد', 'موعد واحد', 'موعدان', 'مواعيد', 'موعدًا'),
  chapter('chapter', 'فصل', 'فصل واحد', 'فصلان', 'فصول', 'فصلًا'),
  material('material', 'مادة', 'مادة واحدة', 'مادتان', 'مواد', 'مادة'),
  file('file', 'ملف', 'ملف واحد', 'ملفان', 'ملفات', 'ملفًا'),
  link('link', 'رابط', 'رابط واحد', 'رابطان', 'روابط', 'رابطًا');

  const CountNoun(
    this._english,
    this._arabic,
    this._arabicOne,
    this._arabicTwo,
    this._arabicFew,
    this._arabicMany,
  );

  final String _english;
  final String _arabic;
  final String _arabicOne;
  final String _arabicTwo;
  final String _arabicFew;
  final String _arabicMany;

  /// Set [afterPreposition] for phrases such as "قبل يومين".
  String text(
    int count, {
    required bool arabic,
    bool afterPreposition = false,
  }) {
    if (!arabic) return '$count $_english${count == 1 ? '' : 's'}';
    if (count == 1) return _arabicOne;
    if (count == 2) {
      return afterPreposition
          ? '${_arabicTwo.substring(0, _arabicTwo.length - 2)}ين'
          : _arabicTwo;
    }
    final rest = count % 100;
    if (count == 0 || (rest >= 3 && rest <= 10)) return '$count $_arabicFew';
    return '$count ${rest >= 11 ? _arabicMany : _arabic}';
  }
}

/// The direction a piece of text reads in, whatever language the app uses.
/// Text without letters, such as a number, follows [fallback].
TextDirection textDirectionOf(String text, TextDirection fallback) {
  final words = RegExp(r'\p{L}+', unicode: true).allMatches(text);
  if (words.isEmpty) return fallback;
  final arabic = words
      .where(
        (word) =>
            RegExp(r'\p{Script=Arabic}', unicode: true).hasMatch(word[0]!),
      )
      .length;
  // Arabic answers often quote English terms, so a minority still counts.
  return arabic / words.length >= .4 ? TextDirection.rtl : TextDirection.ltr;
}

/// Prepares text the student or Moodle wrote for display in the app language.
/// A line in the other language keeps its brackets and punctuation in place
/// while staying aligned with the page. Use for display only, never to save,
/// compare or search.
String ownText(String text, {required bool arabic}) {
  final page = arabic ? TextDirection.rtl : TextDirection.ltr;
  return text
      .split('\n')
      .map((line) {
        final own = textDirectionOf(line, page);
        if (own == page) return line;
        return '${own == TextDirection.ltr ? '\u2066' : '\u2067'}$line\u2069';
      })
      .join('\n');
}
