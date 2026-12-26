import 'package:flutter/material.dart';

/// Renders the small part of Markdown that assistant answers use: headings,
/// emphasis, bullets, code and tables. Anything else stays as written.
class MasariMessageContent extends StatelessWidget {
  const MasariMessageContent({
    super.key,
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle style;

  static final _fence = RegExp(r'^\s*(```+|~~~+)');
  static final _divider = RegExp(
    r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$',
  );

  @override
  Widget build(BuildContext context) {
    final lines = text.split('\n');
    final blocks = <Widget>[];
    final plain = <String>[];

    void flush() {
      final value = plain.join('\n').trim();
      plain.clear();
      if (value.isEmpty) return;
      blocks.add(
        SelectableText.rich(
          TextSpan(style: style, children: _lines(value)),
          textAlign: TextAlign.start,
        ),
      );
    }

    for (var i = 0; i < lines.length; i++) {
      final fence = _fence.firstMatch(lines[i])?.group(1);
      if (fence != null) {
        flush();
        final code = <String>[];
        // An unfinished block still shows as code up to the end.
        while (++i < lines.length && !lines[i].trimLeft().startsWith(fence)) {
          code.add(lines[i]);
        }
        blocks.add(_code(context, code.join('\n')));
      } else if (lines[i].contains('|') &&
          i + 1 < lines.length &&
          lines[i + 1].contains('|') &&
          _divider.hasMatch(lines[i + 1])) {
        flush();
        final rows = [_cells(lines[i])];
        i++;
        while (i + 1 < lines.length && lines[i + 1].contains('|')) {
          rows.add(_cells(lines[++i]));
        }
        blocks.add(_table(context, rows));
      } else {
        plain.add(lines[i]);
      }
    }
    flush();
    if (blocks.length == 1) return blocks.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, block) in blocks.indexed)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : 10),
            child: block,
          ),
      ],
    );
  }

  TextStyle get _mono =>
      style.copyWith(fontFamily: 'monospace', fontSize: 14, height: 1.45);

  Widget _code(BuildContext context, String code) => Directionality(
    textDirection: TextDirection.ltr,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText(code, style: _mono),
      ),
    ),
  );

  static List<String> _cells(String line) {
    var row = line.trim();
    if (row.startsWith('|')) row = row.substring(1);
    if (row.endsWith('|') && !row.endsWith(r'\|')) {
      row = row.substring(0, row.length - 1);
    }
    return [
      for (final cell in row.split(RegExp(r'(?<!\\)\|')))
        cell.trim().replaceAll(r'\|', '|'),
    ];
  }

  Widget _table(BuildContext context, List<List<String>> rows) {
    final columns = rows.first.length;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        children: [
          for (final (index, row) in rows.indexed)
            TableRow(
              children: [
                for (var column = 0; column < columns; column++)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Text.rich(
                        TextSpan(
                          children: _inline(
                            column < row.length ? row[column] : '',
                            index == 0
                                ? style.copyWith(fontWeight: FontWeight.w700)
                                : style,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  List<InlineSpan> _lines(String value) {
    final spans = <InlineSpan>[];
    for (final (index, line) in value.split('\n').indexed) {
      if (index > 0) spans.add(const TextSpan(text: '\n'));
      final heading = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(line);
      if (heading != null) {
        spans.addAll(
          _inline(
            heading.group(1)!,
            style.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else {
        spans.addAll(
          _inline(
            line.replaceFirstMapped(
              RegExp(r'^(\s*)[*-]\s+'),
              (match) => '${match.group(1)}• ',
            ),
            style,
          ),
        );
      }
    }
    return spans;
  }

  // Emphasis needs its stars against the words and not between digits or
  // Latin letters, so 2*3*4 and 2 * 3 * 4 keep theirs. Arabic prefixes such
  // as "و*كلمة*" still count as emphasis.
  static final _inlinePattern = RegExp(
    r'`([^`\n]+)`'
    r'|(?<![\d*])\*\*(?=\S)(.+?)(?<=\S)\*\*(?![\d*])'
    r'|(?<![A-Za-z0-9*)\]])\*(?=[^\s*])([^*\n]*?[^\s*])\*(?![A-Za-z0-9*(\[])',
  );

  List<InlineSpan> _inline(String value, TextStyle base) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _inlinePattern.allMatches(value)) {
      if (match.start > cursor) {
        spans.add(
          TextSpan(text: value.substring(cursor, match.start), style: base),
        );
      }
      if (match.group(1) case final code?) {
        spans.add(
          TextSpan(
            text: code,
            style: base.copyWith(fontFamily: 'monospace', fontSize: 14),
          ),
        );
      } else if (match.group(2) case final bold?) {
        spans.addAll(_inline(bold, base.copyWith(fontWeight: FontWeight.w700)));
      } else {
        spans.addAll(
          _inline(match.group(3)!, base.copyWith(fontStyle: FontStyle.italic)),
        );
      }
      cursor = match.end;
    }
    if (cursor < value.length) {
      spans.add(TextSpan(text: value.substring(cursor), style: base));
    }
    return spans;
  }
}
