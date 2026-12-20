import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moodle_reminder/services/oracle_account_client.dart';
import 'package:moodle_reminder/services/oracle_account_session_store.dart';

const accountId = 'b60cfadd-a659-48d3-a238-8b8ccf796632';
final oldAccess = 'msr_${'a' * 64}';
final oldRefresh = 'msrr_${'b' * 64}';
final newAccess = 'msr_${'c' * 64}';
final newRefresh = 'msrr_${'d' * 64}';
final deviceKey = 'e' * 64;
final absolute = DateTime.now().toUtc().add(const Duration(days: 60));

OracleAccountSession session({
  bool expired = true,
  bool refreshExpired = false,
  bool rotated = false,
}) {
  final now = DateTime.now().toUtc();
  return OracleAccountSession(
    rotated ? newAccess : oldAccess,
    now.add(Duration(minutes: refreshExpired ? -2880 : (expired ? -15 : 15))),
    refreshToken: rotated ? newRefresh : oldRefresh,
    refreshExpiresAt: now.add(Duration(days: refreshExpired ? -1 : 30)),
    absoluteExpiresAt: absolute,
    accountId: accountId,
  );
}

class FailingStore extends OracleAccountSessionStore {
  bool failResult = true;

  @override
  Future<void> write(OracleAccountState value) {
    if (failResult && value.session?.token == newAccess) {
      throw StateError('storage write failed');
    }
    return super.write(value);
  }
}

class FailingLogoutCleanupStore extends OracleAccountSessionStore {
  @override
  Future<void> write(OracleAccountState value) {
    if (value.session == null && value.logouts.isEmpty) {
      throw StateError('could not remove completed revocation');
    }
    return super.write(value);
  }
}

class MemoryPrivacySessionStore extends OracleAccountSessionStore {
  MemoryPrivacySessionStore(OracleAccountSession session)
    : state = OracleAccountState(session: session);

  OracleAccountState state;

  @override
  Future<OracleAccountState> read() async => state;

  @override
  Future<void> write(OracleAccountState value) async {
    state = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  OracleAccountClient createClient(
    OracleAccountSessionStore store,
    Future<http.Response> Function(http.Request) handler, {
    Future<String?> Function()? google,
  }) {
    final httpClient = MockClient(handler);
    addTearDown(httpClient.close);
    return OracleAccountClient(
      sessions: store,
      client: httpClient,
      endpoint: Uri.https('accounts.example.com'),
      googleIdentityToken: google ?? () async => fail('Google was invoked'),
    );
  }

  test(
    'assistant privacy acknowledgement is backed by the account, not the device',
    () async {
      final storeA = MemoryPrivacySessionStore(session(expired: false));
      final storeA2 = MemoryPrivacySessionStore(
        session(expired: false, rotated: true),
      );
      final storeB = MemoryPrivacySessionStore(
        OracleAccountSession(
          'msr_${'f' * 64}',
          DateTime.now().toUtc().add(const Duration(minutes: 30)),
        ),
      );
      final serverAccepted = <String>{};
      var writes = 0;
      Future<http.Response> fakeAccounts(http.Request request) async {
        expect(request.url.path, '/v1/account/assistant-privacy');
        final authorization = request.headers['authorization'];
        final user =
            authorization == 'Bearer $oldAccess' ||
                authorization == 'Bearer $newAccess'
            ? 'A'
            : 'B';
        if (request.method == 'PUT') {
          expect(jsonDecode(request.body), {
            'revision': 'assistant-privacy-v1',
          });
          writes++;
          serverAccepted.add(user);
        }
        return http.Response(
          jsonEncode({
            'revision': 'assistant-privacy-v1',
            'accepted': serverAccepted.contains(user),
          }),
          200,
        );
      }

      final a = createClient(storeA, fakeAccounts);
      final otherDevice = createClient(storeA2, fakeAccounts);
      final b = createClient(storeB, fakeAccounts);
      final first = (await a.ensureValidSession())!;
      final second = (await otherDevice.ensureValidSession())!;
      final otherAccount = (await b.ensureValidSession())!;
      expect(await a.assistantPrivacyAccepted(first), isFalse);
      expect(writes, 0);
      await a.acceptAssistantPrivacy(first);
      expect(await otherDevice.assistantPrivacyAccepted(second), isTrue);
      expect(await b.assistantPrivacyAccepted(otherAccount), isFalse);
      expect(writes, 1);
      await storeA.write(OracleAccountState(session: otherAccount));
      await expectLater(
        a.acceptAssistantPrivacy(first),
        throwsA(isA<OracleAccountSessionUnavailable>()),
      );
      expect(writes, 1);
    },
  );

  test(
    'preserves cursor query parameters on authenticated API requests',
    () async {
      final store = OracleAccountSessionStore();
      await store.write(
        OracleAccountState(
          deviceKey: deviceKey,
          session: session(expired: false),
        ),
      );
      final client = createClient(store, (request) async {
        expect(request.url.path, '/v1/assistant/conversations');
        expect(request.url.queryParameters['after'], accountId);
        expect(request.headers['authorization'], 'Bearer $oldAccess');
        return http.Response('{"items":[],"nextCursor":null}', 200);
      });

      final response = await client.request(
        'GET',
        '/v1/assistant/conversations?after=$accountId',
      );
      expect(response.statusCode, 200);
    },
  );

  test(
    'local startup never refreshes guest, expired, or valid credentials',
    () async {
      final store = OracleAccountSessionStore();
      final client = createClient(
        store,
        (_) async => fail('unexpected network'),
      );
      expect(await client.currentSession(), isNull);
      for (final expired in [true, false]) {
        await store.write(
          OracleAccountState(
            deviceKey: deviceKey,
            session: session(expired: expired),
          ),
        );
        expect(
          (await client.currentSession())?.token,
          expired ? null : oldAccess,
        );
        expect(await client.hasStoredSession(), isTrue);
      }
    },
  );

  test(
    'manual sign-in requests a device session and retains it on reopen',
    () async {
      final store = OracleAccountSessionStore();
      var calls = 0;
      final client = createClient(
        store,
        (request) async {
          expect(request.url.path, '/v1/auth/google-oidc');
          expect(
            request.headers['authorization'],
            'Bearer synthetic-google-id',
          );
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['enroll'], true);
          expect(body['deviceKey'], matches(r'^[0-9a-f]{64}$'));
          expect((await store.read()).deviceKey, body['deviceKey']);
          return http.Response(
            jsonEncode(session(expired: false).toJson()),
            200,
          );
        },
        google: () async {
          calls++;
          return 'synthetic-google-id';
        },
      );
      expect(await client.currentSession(), isNull);
      expect(calls, 0);
      await client.signIn();
      final reopened = createClient(
        OracleAccountSessionStore(),
        (_) async => fail('unexpected network'),
      );
      expect((await reopened.currentSession())?.token, oldAccess);
      expect(calls, 1);
    },
  );

  test(
    'simultaneous cloud work shares one refresh and one atomic result',
    () async {
      final store = OracleAccountSessionStore();
      await store.write(
        OracleAccountState(deviceKey: deviceKey, session: session()),
      );
      final arrived = Completer<void>();
      final release = Completer<void>();
      var calls = 0;
      Future<http.Response> refresh(http.Request request) async {
        calls++;
        expect(request.url.path, '/v1/auth/refresh');
        expect(request.headers['authorization'], 'Bearer $oldRefresh');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['deviceKey'], deviceKey);
        expect(body['retryKey'], (await store.read()).retryKey);
        arrived.complete();
        await release.future;
        return http.Response(
          jsonEncode(session(expired: false, rotated: true).toJson()),
          200,
        );
      }

      final first = createClient(store, refresh).ensureValidSession();
      final second = createClient(store, refresh).ensureValidSession();
      await arrived.future;
      release.complete();
      expect((await first)?.token, newAccess);
      expect((await second)?.token, newAccess);
      expect(calls, 1);
      final saved = await store.read();
      expect(saved.session?.refreshToken, newRefresh);
      expect(saved.retryKey, isNull);
    },
  );

  test(
    'lost response across restart and write failure keep identical retry proof',
    () async {
      final store = FailingStore();
      await store.write(
        OracleAccountState(deviceKey: deviceKey, session: session()),
      );
      final retries = <String>[];
      Future<http.Response> refresh(http.Request request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        retries.add(body['retryKey'] as String);
        if (retries.length == 1) {
          throw http.ClientException('offline after commit');
        }
        return http.Response(
          jsonEncode(session(expired: false, rotated: true).toJson()),
          200,
        );
      }

      await expectLater(
        createClient(store, refresh).ensureValidSession(),
        throwsA(isA<http.ClientException>()),
      );
      expect((await store.read()).session?.refreshToken, oldRefresh);
      final reopened = FailingStore();
      await expectLater(
        createClient(reopened, refresh).ensureValidSession(),
        throwsStateError,
      );
      expect((await reopened.read()).session?.refreshToken, oldRefresh);
      reopened.failResult = false;
      final recovered = await createClient(
        reopened,
        refresh,
      ).ensureValidSession();
      expect(recovered?.refreshToken, newRefresh);
      expect(retries.toSet(), hasLength(1));
      expect((await reopened.read()).retryKey, isNull);
    },
  );

  test(
    'expired refresh waits for manual sign-in with no network call',
    () async {
      final store = OracleAccountSessionStore();
      await store.write(
        OracleAccountState(
          deviceKey: deviceKey,
          session: session(refreshExpired: true),
        ),
      );
      final client = createClient(
        store,
        (_) async => fail('unexpected network'),
      );
      expect(await client.hasStoredSession(), isFalse);
      expect(await client.ensureValidSession(), isNull);
    },
  );

  test(
    'only a definitive rejection clears the cached refresh credential',
    () async {
      final store = OracleAccountSessionStore();
      await store.write(
        OracleAccountState(deviceKey: deviceKey, session: session()),
      );
      final temporary = createClient(
        store,
        (_) async => http.Response('unavailable', 429),
      );
      await expectLater(temporary.ensureValidSession(), throwsStateError);
      expect((await store.read()).session?.refreshToken, oldRefresh);
      final revoked = createClient(
        store,
        (_) async => http.Response('{"error":"invalid_authentication"}', 401),
      );
      expect(await revoked.ensureValidSession(), isNull);
      expect(await revoked.hasStoredSession(), isFalse);
    },
  );

  test(
    'offline logout is durable and a late refresh cannot sign the user back in',
    () async {
      final store = OracleAccountSessionStore();
      await store.write(
        OracleAccountState(deviceKey: deviceKey, session: session()),
      );
      final arrived = Completer<void>();
      final late = Completer<http.Response>();
      final client = createClient(store, (request) async {
        if (request.url.path == '/v1/auth/refresh') {
          arrived.complete();
          return late.future;
        }
        throw http.ClientException('offline');
      });
      final refreshing = client.ensureValidSession();
      await arrived.future;
      await client.signOut();
      expect(await client.hasStoredSession(), isFalse);
      expect((await store.read()).logouts.single.token, oldRefresh);
      late.complete(
        http.Response(
          jsonEncode(session(expired: false, rotated: true).toJson()),
          200,
        ),
      );
      expect(await refreshing, isNull);

      final reopened = OracleAccountSessionStore();
      final reconnected = createClient(reopened, (request) async {
        expect(request.url.path, '/v1/auth/logout');
        expect(request.headers['authorization'], 'Bearer $oldRefresh');
        expect(jsonDecode(request.body), {'deviceKey': deviceKey});
        return http.Response('{"status":"signed_out"}', 200);
      });
      await reconnected.flushPendingLogouts();
      expect((await reopened.read()).logouts, isEmpty);
      expect(await reconnected.currentSession(), isNull);
    },
  );

  test('remote logout cleanup failure cannot undo local sign-out', () async {
    final store = FailingLogoutCleanupStore();
    await store.write(
      OracleAccountState(
        deviceKey: deviceKey,
        session: session(expired: false),
      ),
    );
    final client = createClient(store, (request) async {
      expect(request.url.path, '/v1/auth/logout');
      return http.Response('{"status":"signed_out"}', 200);
    });
    await client.signOut();
    expect(await client.currentSession(), isNull);
    expect((await store.read()).logouts.single.token, oldRefresh);
  });
}
