import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const res = 'android/app/src/main/res';

  // A plain bitmap icon leaves a white line on launchers that reshape it.
  test('the launcher icon is adaptive and fills its shape', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));

    final icon = File(
      '$res/mipmap-anydpi-v26/ic_launcher.xml',
    ).readAsStringSync();
    expect(icon, contains('<adaptive-icon'));
    expect(icon, contains('@drawable/ic_launcher_foreground'));
    expect(
      File('$res/drawable-nodpi/ic_launcher_foreground.webp').existsSync(),
      isTrue,
    );
    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(File('$res/mipmap-$density/ic_launcher.png').existsSync(), isTrue);
    }
  });
}
