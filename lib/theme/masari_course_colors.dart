import 'package:flutter/material.dart';

/// Gives each course one colour everywhere in the app. Courses stay distinct
/// until there are more of them than colours. The course name is always shown
/// too, so colour is never the only cue. Red and orange mean urgency and are
/// left out.
class MasariCourseColors {
  MasariCourseColors(Iterable<String> courses) {
    final names = courses.where((name) => name.isNotEmpty).toSet().toList()
      ..sort();
    final taken = <int>{};
    for (final name in names) {
      // Starting from the name keeps most colours when courses come and go.
      var slot =
          name.codeUnits.fold<int>(
            0,
            (value, code) => (value * 31 + code) & 0x7fffffff,
          ) %
          light.length;
      if (taken.length < light.length) {
        while (!taken.add(slot)) {
          slot = (slot + 1) % light.length;
        }
      }
      _slots[name] = slot;
    }
  }

  final _slots = <String, int>{};

  static const light = [
    Color(0xFF1F5FBF),
    Color(0xFF00796B),
    Color(0xFF7B3FB5),
    Color(0xFFB0307E),
    Color(0xFF4B7A1B),
    Color(0xFF8A5A2B),
    Color(0xFF0B7592),
    Color(0xFF3F3D9E),
  ];
  static const dark = [
    Color(0xFF8DB8FF),
    Color(0xFF5FD0C0),
    Color(0xFFCBA2F5),
    Color(0xFFF59BCB),
    Color(0xFFA9D66B),
    Color(0xFFDDB48A),
    Color(0xFF6CCBE8),
    Color(0xFFA5A8FF),
  ];

  /// Tasks without a course use a neutral colour.
  Color of(BuildContext context, String course) {
    final theme = Theme.of(context);
    final slot = _slots[course];
    if (slot == null) return theme.colorScheme.outline;
    return theme.brightness == Brightness.dark ? dark[slot] : light[slot];
  }
}

class MasariCourseDot extends StatelessWidget {
  const MasariCourseDot({super.key, required this.color, this.size = 10});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}
