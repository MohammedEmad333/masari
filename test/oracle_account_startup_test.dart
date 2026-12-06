import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:moodle_reminder/services/oracle_account_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'opening or reopening reads the saved session without network',
    () async {
      final token = 'msr_${List.filled(64, 'a').join()}';
      FlutterSecureStorage.setMockInitialValues({
        'masari_account_oracle_session_token_v1': token,
        'masari_account_oracle_session_expiry_v1': '2999-01-01T00:00:00Z',
      });
      final http = MockClient(
        (_) => throw StateError('Unexpected network call'),
      );
      for (var opening = 0; opening < 2; opening++) {
        final account = OracleAccountClient(client: http);
        expect((await account.currentSession())?.token, token);
        account.dispose();
      }
      http.close();
    },
  );

  test(
    'an expired or absent session does not attempt renewal on lookup',
    () async {
      final http = MockClient(
        (_) => throw StateError('Unexpected network call'),
      );
      final account = OracleAccountClient(client: http);
      FlutterSecureStorage.setMockInitialValues({
        'masari_account_oracle_session_token_v1':
            'msr_${List.filled(64, 'a').join()}',
        'masari_account_oracle_session_expiry_v1': '2000-01-01T00:00:00Z',
        'masari_account_oracle_enrolled_google_uid_v1': '1234',
      });
      expect(await account.currentSession(), isNull);
      FlutterSecureStorage.setMockInitialValues({});
      expect(await account.currentSession(), isNull);
      account.dispose();
      http.close();
    },
  );

  test('only the account screen starts Google authentication', () {
    final sources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    final signInCallers = <String>[];
    for (final source in sources) {
      final content = source.readAsStringSync();
      expect(content, isNot(contains('attemptLightweightAuthentication')));
      if (content.contains('.signIn()')) signInCallers.add(source.path);
    }
    expect(signInCallers, ['lib/screens/oracle_account_screen.dart']);
  });
}
