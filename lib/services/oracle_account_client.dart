import 'dart:convert';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'oracle_account_session_store.dart';

class OracleAccountSessionUnavailable extends StateError {
  OracleAccountSessionUnavailable() : super('Sign in to Oracle first.');
}

/// Oracle is the account authority. Google supplies verified identity only
/// during an explicit sign-in.
class OracleAccountClient {
  OracleAccountClient({
    http.Client? client,
    OracleAccountSessionStore? sessions,
    Uri? endpoint,
    Future<String?> Function()? googleIdentityToken,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _sessions = sessions ?? OracleAccountSessionStore.shared,
       _endpoint = endpoint ?? Uri.tryParse(configuredUrl),
       _googleIdentityToken = googleIdentityToken;

  static const configuredUrl = String.fromEnvironment(
    'MASARI_ACCOUNTS_API_URL',
  );
  static const _googleWebClientId =
      '657266784006-ai622s0cibo6t9kpld590pruvgccib48.apps.googleusercontent.com';

  static bool get enabled {
    final uri = Uri.tryParse(configuredUrl);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        (uri.path.isEmpty || uri.path == '/');
  }

  final http.Client _client;
  final bool _ownsClient;
  final OracleAccountSessionStore _sessions;
  final Uri? _endpoint;
  final Future<String?> Function()? _googleIdentityToken;

  bool _initialized = false;

  Future<void> _initializeGoogle() async {
    if (_initialized) return;
    await GoogleSignIn.instance.initialize(serverClientId: _googleWebClientId);
    _initialized = true;
  }

  Uri _url(String path) {
    final uri = _endpoint;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw StateError('Oracle account API is not configured.');
    }
    final target = Uri.parse(path);
    if (target.hasScheme ||
        target.hasAuthority ||
        target.hasFragment ||
        !target.path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'Expected an API path.');
    }
    return uri.replace(
      path: target.path,
      queryParameters: target.hasQuery ? target.queryParameters : null,
    );
  }

  /// Pure secure-storage lookup for startup, resume and screen status.
  Future<OracleAccountSession?> currentSession() async {
    try {
      final session = (await _sessions.read()).session;
      return session?.isValid == true ? session : null;
    } catch (_) {
      return null;
    }
  }

  /// Local state for controls that must work when the access token expires
  /// offline. Showing a connected account does not initiate a refresh.
  /// Account identity for opening the device's encrypted offline archive.
  /// This reads secure storage only; it never triggers Google or network work.
  Future<String?> storedAccountId() async {
    try {
      final session = (await _sessions.read()).session;
      return session?.accountId;
    } catch (_) {
      return null;
    }
  }

  /// Google details saved at sign-in. Never triggers Google or network work.
  Future<GoogleProfile?> storedGoogleProfile() async {
    try {
      return (await _sessions.read()).googleProfile;
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasStoredSession() async {
    try {
      final session = (await _sessions.read()).session;
      return session != null && (session.isValid || session.canRefresh);
    } catch (_) {
      return false;
    }
  }

  Future<bool> isCurrent(OracleAccountSession session) async =>
      (await _sessions.read()).session?.token == session.token;

  Future<String?> _authenticateGoogle() async {
    await _initializeGoogle();
    final account = await GoogleSignIn.instance.authenticate();
    return account.authentication.idToken;
  }

  Future<void> signIn() async {
    final idToken = await (_googleIdentityToken ?? _authenticateGoogle)();
    if (idToken == null || idToken.isEmpty) {
      throw StateError('Google identity token unavailable.');
    }
    final deviceKey = await _sessions.update(() async {
      final state = await _sessions.read();
      if (state.deviceKey != null) return state.deviceKey!;
      final key = OracleAccountSessionStore.randomKey();
      await _sessions.write(
        OracleAccountState(
          deviceKey: key,
          session: state.session,
          logouts: state.logouts,
          googleProfile: state.googleProfile,
        ),
      );
      return key;
    });
    const path = '/v1/auth/google-oidc';
    var response = await _send(
      'POST',
      path,
      idToken,
      data: {'enroll': true, 'deviceKey': deviceKey},
    );
    // A rollback to the previous Accounts API rejects the larger body before
    // verifying it. Legacy sign-in remains explicitly user initiated.
    final legacy =
        response.statusCode == 413 &&
        _errorCode(response) == 'request_too_large';
    if (legacy) {
      response = await _send('POST', path, idToken, data: {'enroll': true});
    }
    if (response.statusCode != 200) {
      throw StateError('Oracle account sign-in failed.');
    }
    final session = _decodeSession(response, requireRefresh: !legacy);
    if (!session.isValid) {
      throw const FormatException('Expired sign-in result.');
    }
    await _sessions.update(() async {
      final state = await _sessions.read();
      await _sessions.write(
        state.withSession(
          session,
          googleProfile: GoogleProfile.fromIdToken(idToken),
        ),
      );
      await _sessions.removeLegacy();
    });
  }

  /// Acquire a session only for cloud work. The retry proof is committed
  /// before sending so network errors, app restarts, and failed writes reuse it.
  Future<OracleAccountSession?> ensureValidSession({
    String? rejectedAccessToken,
  }) => _sessions.singleRefresh(() async {
    final previous = await _sessions.update(() async {
      final state = await _sessions.read();
      final session = state.session;
      if (session == null) return state;
      if (session.isValid &&
          session.token != rejectedAccessToken &&
          state.retryKey == null) {
        return state;
      }
      if (!session.canRefresh || state.deviceKey == null) return state;
      final prepared = state.withSession(
        session,
        retryKey: state.retryKey ?? OracleAccountSessionStore.randomKey(),
      );
      await _sessions.write(prepared);
      return prepared;
    });
    final session = previous.session;
    if (session == null) return null;
    if (previous.retryKey == null) {
      return session.isValid && session.token != rejectedAccessToken
          ? session
          : null;
    }
    if (!session.canRefresh) return null;

    final response = await _send(
      'POST',
      '/v1/auth/refresh',
      session.refreshToken!,
      data: {'deviceKey': previous.deviceKey, 'retryKey': previous.retryKey},
    );
    final rejected =
        response.statusCode == 401 &&
        _errorCode(response) == 'invalid_authentication';
    if (response.statusCode != 200 && !rejected) {
      throw StateError('Oracle session temporarily unavailable.');
    }
    final next = response.statusCode == 200
        ? _decodeSession(response, requireRefresh: true)
        : null;
    if (next != null &&
        (next.accountId != session.accountId ||
            next.refreshToken == session.refreshToken ||
            next.absoluteExpiresAt != session.absoluteExpiresAt)) {
      throw const FormatException('Inconsistent Oracle session response.');
    }
    return _sessions.update(() async {
      final current = await _sessions.read();
      if (current.session?.refreshToken != session.refreshToken ||
          current.retryKey != previous.retryKey) {
        // A sign-out or an explicit sign-in superseded this response.
        return null;
      }
      await _sessions.write(current.withSession(next));
      return next?.isValid == true ? next : null;
    });
  });

  Object? _errorCode(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      return body is Map ? body['error'] : null;
    } on FormatException {
      return null;
    }
  }

  OracleAccountSession _decodeSession(
    http.Response response, {
    required bool requireRefresh,
  }) => OracleAccountSession.fromJson(
    jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
    requireRefresh: requireRefresh,
  );

  Future<http.Response> _send(
    String method,
    String path,
    String token, {
    Map<String, dynamic>? data,
    Map<String, String> headers = const {},
  }) async {
    final request = http.Request(method, _url(path));
    request.followRedirects = false;
    request.headers.addAll({
      ...headers,
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    });
    if (data != null) request.body = jsonEncode(data);
    return _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
  }

  Future<http.Response> request(
    String method,
    String path, {
    Map<String, dynamic>? data,
    Map<String, String> headers = const {},
    OracleAccountSession? boundSession,
  }) async {
    final session = boundSession ?? await ensureValidSession();
    if (session == null || !session.isValid || !await isCurrent(session)) {
      throw OracleAccountSessionUnavailable();
    }
    var response = await _send(
      method,
      path,
      session.token,
      data: data,
      headers: headers,
    );
    if (response.statusCode == 401 &&
        boundSession == null &&
        session.accountId != null) {
      final renewed = await ensureValidSession(
        rejectedAccessToken: session.token,
      );
      if (renewed == null ||
          renewed.accountId != session.accountId ||
          !await isCurrent(renewed)) {
        throw OracleAccountSessionUnavailable();
      }
      response = await _send(
        method,
        path,
        renewed.token,
        data: data,
        headers: headers,
      );
    }
    if (response.statusCode == 401) {
      if (boundSession == null && session.accountId == null) {
        // Legacy bearers cannot be renewed. Clear only the bearer rejected
        // by this request, since an explicit sign-in may have replaced it.
        await _sessions.update(() async {
          final current = await _sessions.read();
          if (current.session?.token == session.token) {
            await _sessions.write(current.withSession(null));
          }
        });
      }
      throw OracleAccountSessionUnavailable();
    }
    if (response.statusCode >= 500) {
      throw StateError('Oracle account server unavailable.');
    }
    return response;
  }

  static const assistantPrivacyRevision = 'assistant-privacy-v1';

  Future<bool> assistantPrivacyAccepted(OracleAccountSession session) =>
      _assistantPrivacy('GET', session);

  Future<void> acceptAssistantPrivacy(OracleAccountSession session) async {
    if (!await _assistantPrivacy('PUT', session)) {
      throw StateError('Privacy acknowledgment was not saved.');
    }
  }

  Future<bool> _assistantPrivacy(
    String method,
    OracleAccountSession session,
  ) async {
    final response = await request(
      method,
      '/v1/account/assistant-privacy',
      data: method == 'PUT' ? {'revision': assistantPrivacyRevision} : null,
      boundSession: session,
    );
    if (response.statusCode != 200 || !await isCurrent(session)) {
      throw StateError('Privacy acknowledgment is unavailable.');
    }
    final body = jsonDecode(response.body);
    if (body is! Map ||
        body['revision'] != assistantPrivacyRevision ||
        body['accepted'] is! bool) {
      throw const FormatException('Privacy acknowledgment is invalid.');
    }
    return body['accepted'] as bool;
  }

  Future<Map<String, dynamic>> profile({
    OracleAccountSession? boundSession,
  }) async {
    final response = await request(
      'GET',
      '/v1/account/me',
      boundSession: boundSession,
    );
    if (response.statusCode != 200) throw StateError('Account unavailable.');
    return Map<String, dynamic>.from(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map,
    );
  }

  Future<Map<String, dynamic>> updateName(String name) async {
    final response = await request(
      'PATCH',
      '/v1/account/me',
      data: {'displayName': name.trim()},
    );
    if (response.statusCode != 200) {
      throw StateError('Could not update profile.');
    }
    return Map<String, dynamic>.from(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map,
    );
  }

  Future<void> upload(String kind, Map<String, dynamic> payload) async {
    final response = await request(
      'PUT',
      _backupPath(kind),
      data: {'data': payload},
    );
    if (response.statusCode != 200) throw StateError('Backup failed.');
  }

  /// The snapshot revision is checked atomically by PostgreSQL on upload.
  /// A missing document has revision zero. [baseWriteId] is this device's last
  /// acknowledged write; baseKnown is false if the server no longer has it.
  Future<
    ({
      Map<String, dynamic>? data,
      int revision,
      String? writeId,
      bool? baseKnown,
    })
  >
  downloadSnapshot(
    String kind, {
    String? baseWriteId,
    OracleAccountSession? boundSession,
  }) async {
    final response = await request(
      'GET',
      _backupPath(kind),
      headers: {'X-Backup-Base': ?baseWriteId},
      boundSession: boundSession,
    );
    if (response.statusCode == 404) {
      // An older server has no unified endpoint. That is not a missing backup.
      if (kind == 'unified' && !response.body.contains('backup_not_found')) {
        throw StateError('Unified backup unavailable.');
      }
      return (data: null, revision: 0, writeId: null, baseKnown: null);
    }
    if (response.statusCode != 200) throw StateError('Restore failed.');
    final body = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map,
    );
    final revision = body['revision'];
    if (revision is! int || revision < 1) {
      throw const FormatException('Invalid backup revision.');
    }
    return (
      data:
          kind == 'unified' && body.containsKey('data') && body['data'] == null
          ? null
          : Map<String, dynamic>.from(body['data'] as Map),
      revision: revision,
      writeId: body['writeId'] as String?,
      baseKnown: body['baseKnown'] as bool?,
    );
  }

  Future<Map<String, dynamic>?> download(String kind) async {
    final snapshot = await downloadSnapshot(kind);
    return snapshot.data;
  }

  /// Returns null on an HTTP 409 conflict; caller must re-read and re-merge.
  /// Older servers do not return a write ID.
  Future<({String? writeId})?> uploadIfCurrent(
    String kind,
    Map<String, dynamic> payload, {
    required int revision,
    OracleAccountSession? boundSession,
  }) async {
    if (revision < 0) throw ArgumentError.value(revision, 'revision');
    final response = await request(
      'PUT',
      _backupPath(kind),
      data: {'data': payload},
      headers: {'X-Backup-Revision': '$revision'},
      boundSession: boundSession,
    );
    if (response.statusCode == 409) return null;
    if (response.statusCode != 200) throw StateError('Backup failed.');
    final body = jsonDecode(response.body) as Map;
    return (writeId: body['writeId'] as String?);
  }

  Future<void> deleteBackup(String kind) async {
    final response = await request('DELETE', _backupPath(kind));
    if (response.statusCode != 200) throw StateError('Delete failed.');
  }

  String _backupPath(String kind) {
    if (kind != 'personal' && kind != 'calendar' && kind != 'unified') {
      throw ArgumentError.value(kind, 'kind', 'Unknown backup type');
    }
    return '/v1/backups/$kind';
  }

  Future<void> deleteAccount() async {
    final response = await request(
      'DELETE',
      '/v1/account/me',
      headers: {'X-Confirm-Account-Deletion': 'delete-my-account'},
    );
    if (response.statusCode != 200) {
      throw StateError('Could not delete Oracle account.');
    }
    await _sessions.update(() async {
      final state = await _sessions.read();
      await _sessions.write(state.withSession(null));
      await _sessions.removeLegacy();
    });
    await _endGoogleSession();
  }

  Future<void> signOut() async {
    await _sessions.update(() async {
      final state = await _sessions.read();
      final session = state.session;
      final logout = session == null
          ? null
          : (
              token: session.refreshToken ?? session.token,
              expiresAt: session.absoluteExpiresAt ?? session.expiresAt,
            );
      await _sessions.write(
        OracleAccountState(
          deviceKey: state.deviceKey,
          logouts: [...state.logouts, ?logout],
        ),
      );
      await _sessions.removeLegacy();
    });
    await _endGoogleSession();
    try {
      await flushPendingLogouts();
    } catch (_) {
      // Local sign-out was saved. The durable logout queue can retry without
      // restoring the credentials to the active session.
    }
  }

  Future<void> _endGoogleSession() async {
    if (!_initialized) return;
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {
      // Ending Google's local provider state is separate from Oracle logout.
    }
  }

  Future<void> flushPendingLogouts() => _sessions.singleRevocation(() async {
    final state = await _sessions.read();
    final completed = <String>{};
    for (final logout in state.logouts) {
      if (!logout.expiresAt.isAfter(DateTime.now().toUtc())) {
        completed.add(logout.token);
        continue;
      }
      final isRefresh = logout.token.startsWith('msrr_');
      try {
        final response = await _send(
          'POST',
          '/v1/auth/logout',
          logout.token,
          data: isRefresh ? {'deviceKey': state.deviceKey} : null,
        );
        if (response.statusCode == 200 ||
            (!isRefresh && response.statusCode == 401)) {
          completed.add(logout.token);
        }
      } catch (_) {
        // Local sign-out is already committed. Retry on a later foreground tick.
        break;
      }
    }
    if (completed.isEmpty) return;
    await _sessions.update(() async {
      final current = await _sessions.read();
      await _sessions.write(
        OracleAccountState(
          deviceKey: current.deviceKey,
          session: current.session,
          retryKey: current.retryKey,
          logouts: current.logouts
              .where((item) => !completed.contains(item.token))
              .toList(),
          googleProfile: current.googleProfile,
        ),
      );
    });
  });

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
