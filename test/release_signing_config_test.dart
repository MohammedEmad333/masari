import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('official releases use the registered Masari ID and stable key', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final publish = File(
      '.github/workflows/publish-release.yml',
    ).readAsStringSync();
    final manual = File('.github/workflows/release.yml').readAsStringSync();

    expect(gradle, contains('"com.mohammedemad333.masari"'));
    for (final workflow in [publish, manual]) {
      expect(workflow, contains("PLAY_STORE_BUILD: 'true'"));
      expect(workflow, contains('secrets.PLAY_UPLOAD_KEYSTORE_BASE64'));
      expect(workflow, contains('secrets.PLAY_KEY_PASSWORD'));
      expect(workflow, contains('apksigner'));
      expect(workflow, contains("package: name='com.mohammedemad333.masari'"));
    }
  });

  test('CI smoke APK cannot be mistaken for a distributable release', () {
    final ci = File('.github/workflows/flutter-ci.yml').readAsStringSync();
    final publish = File(
      '.github/workflows/publish-release.yml',
    ).readAsStringSync();

    expect(ci, isNot(contains('actions/upload-artifact@')));
    expect(ci, contains("MASARI_CI_SMOKE_BUILD: 'true'"));
    expect(ci, contains('Smoke-build Masari APK (not for distribution)'));
    expect(publish, isNot(contains('moodle-reminder-release-apk')));
    expect(publish, isNot(contains('--clobber')));
  });

  test('Firebase-free release advances version and uses Oracle endpoints', () {
    final yaml = File('pubspec.yaml').readAsStringSync();
    expect(yaml, isNot(contains('firebase_core:')));
    expect(yaml, isNot(contains('firebase_auth:')));
    expect(yaml, isNot(contains('firebase_app_check:')));
    expect(yaml, isNot(contains('cloud_firestore:')));
    expect(File('android/app/google-services.json').existsSync(), false);
    for (final path in [
      '.github/workflows/publish-release.yml',
      '.github/workflows/release.yml',
      '.github/workflows/google-play-aab.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      expect(workflow, contains('MASARI_ACCOUNTS_API_URL'));
      expect(workflow, contains('MASARI_AI_PROXY_URL'));
    }
  });

  test('Masari 2.4 release advances the Android version code', () {
    final yaml = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version: (\\d+\\.\\d+\\.\\d+)\\+(\\d+)$',
      multiLine: true,
    ).firstMatch(yaml);

    expect(match, isNotNull);
    expect(match!.group(1), '2.4.4');
    expect(int.parse(match.group(2)!), greaterThan(28));
  });

  test('every official signed build uses Oracle account and AI endpoints', () {
    for (final path in [
      '.github/workflows/publish-release.yml',
      '.github/workflows/release.yml',
      '.github/workflows/google-play-aab.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_ACCOUNTS_API_URL=https://masari-accounts.edubridge.win',
        ),
        reason: '$path must enable Oracle accounts in production',
      );
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_AI_PROXY_URL=https://ai.edubridge.win/v1/assistant/ask',
        ),
        reason: '$path must enable the same AI proxy as the QA build',
      );
    }
  });

  test('Google authentication cannot run from startup or background sync', () {
    final client = File(
      'lib/services/oracle_account_client.dart',
    ).readAsStringSync();
    final automaticSync = File(
      'lib/services/oracle_automatic_sync.dart',
    ).readAsStringSync();
    final startup = client.substring(
      client.indexOf('Future<OracleAiSession?> currentSession()'),
      client.indexOf('Future<void> signIn()'),
    );

    expect(
      startup,
      contains('Future<OracleAiSession?> currentSession() => _sessions.read();'),
    );
    expect(startup, isNot(contains('GoogleSignIn')));
    expect(startup, isNot(contains('initialize()')));
    expect(startup, isNot(contains('_client')));
    expect(client, isNot(contains('attemptLightweightAuthentication')));
    expect(
      automaticSync,
      contains('final session = await _account.currentSession();'),
    );
    expect(automaticSync, isNot(contains('GoogleSignIn')));
  });
}
,
      multiLine: true,
    ).firstMatch(yaml);

    expect(match, isNotNull);
    expect(match!.group(1), '2.4.4');
    expect(int.parse(match.group(2)!), greaterThan(28));
  });

  test('every official signed build uses Oracle account and AI endpoints', () {
    for (final path in [
      '.github/workflows/publish-release.yml',
      '.github/workflows/release.yml',
      '.github/workflows/google-play-aab.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_ACCOUNTS_API_URL=https://masari-accounts.edubridge.win',
        ),
        reason: '$path must enable Oracle accounts in production',
      );
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_AI_PROXY_URL=https://ai.edubridge.win/v1/assistant/ask',
        ),
        reason: '$path must enable the same AI proxy as the QA build',
      );
    }
  });

  test('Google authentication cannot run from startup or background sync', () {
    final client = File(
      'lib/services/oracle_account_client.dart',
    ).readAsStringSync();
    final automaticSync = File(
      'lib/services/oracle_automatic_sync.dart',
    ).readAsStringSync();
    final startup = client.substring(
      client.indexOf('Future<OracleAiSession?> currentSession()'),
      client.indexOf('Future<void> signIn()'),
    );

    expect(startup, contains('Future<OracleAiSession?> currentSession() => _sessions.read();'));
    expect(startup, isNot(contains('GoogleSignIn')));
    expect(startup, isNot(contains('initialize()')));
    expect(startup, isNot(contains('_client')));
    expect(client, isNot(contains('attemptLightweightAuthentication')));
    expect(automaticSync, contains('final session = await _account.currentSession();'));
    expect(automaticSync, isNot(contains('GoogleSignIn')));
  });
}
,
      multiLine: true,
    ).firstMatch(yaml);

    expect(match, isNotNull);
    expect(match!.group(1), '2.4.4');
    expect(int.parse(match.group(2)!), greaterThan(28));
  });

  test('every official signed build uses Oracle account and AI endpoints', () {
    for (final path in [
      '.github/workflows/publish-release.yml',
      '.github/workflows/release.yml',
      '.github/workflows/google-play-aab.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_ACCOUNTS_API_URL=https://masari-accounts.edubridge.win',
        ),
        reason: '$path must enable Oracle accounts in production',
      );
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_AI_PROXY_URL=https://ai.edubridge.win/v1/assistant/ask',
        ),
        reason: '$path must enable the same AI proxy as the QA build',
      );
    }
  });

  test('Google authentication cannot run from startup or background sync', () {
    final client = File(
      'lib/services/oracle_account_client.dart',
    ).readAsStringSync();
    final automaticSync = File(
      'lib/services/oracle_automatic_sync.dart',
    ).readAsStringSync();
    final startup = client.substring(
      client.indexOf('Future<OracleAiSession?> currentSession()'),
      client.indexOf('Future<void> signIn()'),
    );

    expect(
      startup,
      contains('Future<OracleAiSession?> currentSession() => _sessions.read();'),
    );
    expect(startup, isNot(contains('GoogleSignIn')));
    expect(startup, isNot(contains('initialize()')));
    expect(startup, isNot(contains('_client')));
    expect(client, isNot(contains('attemptLightweightAuthentication')));
    expect(
      automaticSync,
      contains('final session = await _account.currentSession();'),
    );
    expect(automaticSync, isNot(contains('GoogleSignIn')));
  });
}
,
      multiLine: true,
    ).firstMatch(yaml);

    expect(match, isNotNull);
    expect(match!.group(1), '2.4.4');
    expect(int.parse(match.group(2)!), greaterThan(28));
  });

  test('every official signed build uses Oracle account and AI endpoints', () {
    for (final path in [
      '.github/workflows/publish-release.yml',
      '.github/workflows/release.yml',
      '.github/workflows/google-play-aab.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_ACCOUNTS_API_URL=https://masari-accounts.edubridge.win',
        ),
        reason: '$path must enable Oracle accounts in production',
      );
      expect(
        workflow,
        contains(
          '--dart-define=MASARI_AI_PROXY_URL=https://ai.edubridge.win/v1/assistant/ask',
        ),
        reason: '$path must enable the same AI proxy as the QA build',
      );
    }
  });

  test('Google authentication cannot run from startup or background sync', () {
    final client = File(
      'lib/services/oracle_account_client.dart',
    ).readAsStringSync();
    final automaticSync = File(
      'lib/services/oracle_automatic_sync.dart',
    ).readAsStringSync();
    final startup = client.substring(
      client.indexOf('Future<OracleAiSession?> currentSession()'),
      client.indexOf('Future<void> signIn()'),
    );

    expect(startup, contains('Future<OracleAiSession?> currentSession() => _sessions.read();'));
    expect(startup, isNot(contains('GoogleSignIn')));
    expect(startup, isNot(contains('initialize()')));
    expect(startup, isNot(contains('_client')));
    expect(client, isNot(contains('attemptLightweightAuthentication')));
    expect(automaticSync, contains('final session = await _account.currentSession();'));
    expect(automaticSync, isNot(contains('GoogleSignIn')));
  });
}
