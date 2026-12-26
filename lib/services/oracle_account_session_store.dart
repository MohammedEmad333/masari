import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'oracle_ai_session_store.dart' show OracleAiSession;

class OracleAccountSession extends OracleAiSession {
  const OracleAccountSession(
    super.token,
    super.expiresAt, {
    this.refreshToken,
    this.refreshExpiresAt,
    this.absoluteExpiresAt,
    this.accountId,
  });

  factory OracleAccountSession.fromJson(
    Map<String, dynamic> json, {
    bool requireRefresh = false,
  }) {
    final token = json['token'];
    final expiresAt = _parseTime(json['expiresAt']);
    final refreshToken = json['refreshToken'];
    final refreshExpiresAt = _parseTime(json['refreshExpiresAt']);
    final absoluteExpiresAt = _parseTime(json['absoluteExpiresAt']);
    final accountId = json['accountId'];
    if (token is! String ||
        !RegExp(r'^msr_[0-9a-f]{64}$').hasMatch(token) ||
        expiresAt == null) {
      throw const FormatException('Invalid Oracle access token response.');
    }
    if (requireRefresh || refreshToken != null) {
      if (refreshToken is! String ||
          !RegExp(r'^msrr_[0-9a-f]{64}$').hasMatch(refreshToken) ||
          refreshExpiresAt == null ||
          absoluteExpiresAt == null ||
          accountId is! String ||
          !RegExp(r'^[0-9a-f-]{36}$').hasMatch(accountId) ||
          expiresAt.isAfter(refreshExpiresAt) ||
          refreshExpiresAt.isAfter(absoluteExpiresAt)) {
        throw const FormatException('Invalid Oracle refresh token response.');
      }
      return OracleAccountSession(
        token,
        expiresAt,
        refreshToken: refreshToken,
        refreshExpiresAt: refreshExpiresAt,
        absoluteExpiresAt: absoluteExpiresAt,
        accountId: accountId,
      );
    }
    return OracleAccountSession(token, expiresAt);
  }

  final String? refreshToken;
  final DateTime? refreshExpiresAt;
  final DateTime? absoluteExpiresAt;
  final String? accountId;

  bool get canRefresh =>
      refreshToken != null &&
      refreshExpiresAt!.isAfter(DateTime.now().toUtc()) &&
      absoluteExpiresAt!.isAfter(DateTime.now().toUtc());

  Map<String, dynamic> toJson() => {
    'token': token,
    'expiresAt': expiresAt.toIso8601String(),
    if (refreshToken != null) ...{
      'refreshToken': refreshToken,
      'refreshExpiresAt': refreshExpiresAt!.toIso8601String(),
      'absoluteExpiresAt': absoluteExpiresAt!.toIso8601String(),
      'accountId': accountId,
    },
  };
}

DateTime? _parseTime(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

/// Google's name, email and photo from the last explicit sign-in. For display
/// only: kept on this device, never used for authentication or synced.
class GoogleProfile {
  const GoogleProfile({this.name, this.email, this.photoUrl});

  /// Reads the claims without verifying them; the server verifies the token.
  factory GoogleProfile.fromIdToken(String token) {
    try {
      final payload = base64Url.normalize(token.split('.')[1]);
      final claims = jsonDecode(utf8.decode(base64Url.decode(payload)));
      return GoogleProfile.fromJson({
        'name': claims['name'],
        'email': claims['email'],
        'photoUrl': claims['picture'],
      });
    } catch (_) {
      return const GoogleProfile();
    }
  }

  factory GoogleProfile.fromJson(Map<String, dynamic> json) {
    String? text(String key) {
      final value = json[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    final photo = Uri.tryParse(text('photoUrl') ?? '');
    final trusted =
        photo != null &&
        photo.scheme == 'https' &&
        photo.host.endsWith('.googleusercontent.com');
    return GoogleProfile(
      name: text('name'),
      email: text('email'),
      photoUrl: trusted ? photo.toString() : null,
    );
  }

  final String? name;
  final String? email;
  final String? photoUrl;

  Map<String, dynamic> toJson() => {
    'name': name,
    'email': email,
    'photoUrl': photoUrl,
  };
}

/// Revocation work retained in secure storage after local sign-out. A spent
/// refresh token can identify its old family for revocation only.
typedef OracleLogout = ({String token, DateTime expiresAt});

class OracleAccountState {
  const OracleAccountState({
    this.deviceKey,
    this.session,
    this.retryKey,
    this.logouts = const [],
    this.googleProfile,
  });

  factory OracleAccountState.fromJson(Map<String, dynamic> json) {
    final session = json['session'] as Map<String, dynamic>?;
    final profile = json['googleProfile'];
    return OracleAccountState(
      deviceKey: json['deviceKey'] as String?,
      session: session == null ? null : OracleAccountSession.fromJson(session),
      retryKey: json['retryKey'] as String?,
      logouts: [
        for (final item in json['logouts'] as List<dynamic>)
          (
            token: item['token'] as String,
            expiresAt: DateTime.parse(item['expiresAt'] as String),
          ),
      ],
      googleProfile: profile is Map<String, dynamic>
          ? GoogleProfile.fromJson(profile)
          : null,
    );
  }

  final String? deviceKey;
  final OracleAccountSession? session;
  final String? retryKey;
  final List<OracleLogout> logouts;
  final GoogleProfile? googleProfile;

  OracleAccountState withSession(
    OracleAccountSession? session, {
    String? retryKey,
    GoogleProfile? googleProfile,
  }) => OracleAccountState(
    deviceKey: deviceKey,
    session: session,
    retryKey: retryKey,
    logouts: logouts,
    googleProfile: session == null ? null : googleProfile ?? this.googleProfile,
  );

  Map<String, dynamic> toJson() => {
    'deviceKey': deviceKey,
    'session': session?.toJson(),
    'retryKey': retryKey,
    'logouts': [
      for (final item in logouts)
        {'token': item.token, 'expiresAt': item.expiresAt.toIso8601String()},
    ],
    'googleProfile': googleProfile?.toJson(),
  };
}

/// One Android Secure Storage entry holds the credential pair and retry proof.
/// Older installations can still read their legacy bearer until it expires.
class OracleAccountSessionStore {
  OracleAccountSessionStore({FlutterSecureStorage? storage})
    : _storage =
          storage ?? const FlutterSecureStorage(aOptions: AndroidOptions());

  static final shared = OracleAccountSessionStore();
  static const _storageChannel = MethodChannel(
    'moodle_reminder/oracle_session_storage',
  );
  static const _stateKey = 'masari_account_oracle_state_v2';
  static const _tokenKey = 'masari_account_oracle_session_token_v1';
  static const _expiryKey = 'masari_account_oracle_session_expiry_v1';
  static const _googleUidKey = 'masari_account_oracle_google_uid_v1';
  static const _enrolledGoogleUidKey =
      'masari_account_oracle_enrolled_google_uid_v1';

  final FlutterSecureStorage _storage;
  Future<void> _writes = Future.value();
  Future<OracleAccountSession?>? _refreshing;
  Future<void>? _revoking;

  static String randomKey() {
    final generator = Random.secure();
    return List.generate(
      32,
      (_) => generator.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<OracleAccountState> read() async {
    final json = await _storage.read(key: _stateKey);
    if (json != null) {
      return OracleAccountState.fromJson(
        jsonDecode(json) as Map<String, dynamic>,
      );
    }
    final token = await _storage.read(key: _tokenKey);
    final expiry = await _storage.read(key: _expiryKey);
    if (token == null || expiry == null) return const OracleAccountState();
    return OracleAccountState(
      session: OracleAccountSession.fromJson({
        'token': token,
        'expiresAt': expiry,
      }),
    );
  }

  Future<void> write(OracleAccountState value) async {
    await _storage.write(key: _stateKey, value: jsonEncode(value.toJson()));
    if (Platform.isAndroid) await _storageChannel.invokeMethod<void>('flush');
  }

  Future<void> removeLegacy() async {
    // The new record already supersedes these values. Cleanup failures must
    // never invalidate a successful credential write.
    for (final key in [
      _tokenKey,
      _expiryKey,
      _googleUidKey,
      _enrolledGoogleUidKey,
    ]) {
      try {
        await _storage.delete(key: key);
      } catch (_) {
        // A later interactive sign-in or sign-out can try cleanup again.
      }
    }
  }

  Future<T> update<T>(Future<T> Function() operation) {
    final result = _writes.then((_) => operation());
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<OracleAccountSession?> singleRefresh(
    Future<OracleAccountSession?> Function() operation,
  ) => _refreshing ??= operation().whenComplete(() {
    _refreshing = null;
  });

  Future<void> singleRevocation(Future<void> Function() operation) =>
      _revoking ??= operation().whenComplete(() {
        _revoking = null;
      });
}
