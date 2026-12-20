import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'oracle_account_client.dart';
import 'oracle_ai_session_store.dart';

class AiAssistantException implements Exception {
  const AiAssistantException(this.code);
  final String code;
  @override
  String toString() => 'AiAssistantException($code)';
}

/// Sends the submitted question and bounded chat history to the Oracle-protected
/// proxy. The client never reads task data or sends Moodle credentials.
class AiAssistantClient {
  AiAssistantClient({
    http.Client? client,
    Uri? endpoint,
    Future<OracleAiSession?> Function()? oracleSessionProvider,
  }) : _http = client ?? http.Client(),
       _ownsClient = client == null,
       _endpoint = endpoint ?? Uri.tryParse(configuredUrl),
       _oracleSessionProvider = oracleSessionProvider ?? _ensureOracleSession;

  static const configuredUrl = String.fromEnvironment('MASARI_AI_PROXY_URL');
  static bool get isConfigured => _validEndpoint(Uri.tryParse(configuredUrl));

  final http.Client _http;
  final bool _ownsClient;
  final Uri? _endpoint;
  final Future<OracleAiSession?> Function() _oracleSessionProvider;

  static bool _validEndpoint(Uri? uri) =>
      uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.path == '/v1/assistant/ask';

  static Future<OracleAiSession?> _ensureOracleSession() async {
    if (!OracleAccountClient.enabled) return OracleAiSessionStore().read();
    final account = OracleAccountClient();
    try {
      return await account.ensureValidSession();
    } finally {
      account.dispose();
    }
  }

  Future<String> ask({
    required String message,
    required String language,
    List<Map<String, String>> history = const [],
    Future<OracleAiSession?> Function()? acknowledgedAccountSession,
  }) async {
    if (!_validEndpoint(_endpoint)) {
      throw const AiAssistantException('not_configured');
    }
    final prompt = message.trim();
    if (prompt.isEmpty || prompt.runes.length > 500) {
      throw const AiAssistantException('invalid_message');
    }
    if (history.length > 12 ||
        history.any(
          (item) =>
              item.length != 2 ||
              !{'user', 'assistant'}.contains(item['role']) ||
              (item['content']?.trim().isEmpty ?? true) ||
              (item['content']?.runes.length ?? 4001) > 4000,
        )) {
      throw const AiAssistantException('invalid_history');
    }
    if (history.any(
      (item) =>
          item['role'] == 'user' &&
          RegExp(
            r'authtoken|export_execute\\.php|https?://|bearer\\s|password\\s*[:=]|AIza[0-9A-Za-z_-]{10,}',
            caseSensitive: false,
          ).hasMatch(item['content']!),
    )) {
      throw const AiAssistantException('sensitive_content');
    }
    if (!{'ar', 'en'}.contains(language)) {
      throw const AiAssistantException('invalid_language');
    }
    if (RegExp(
      r'authtoken|export_execute\.php|https?://|bearer\s|password\s*[:=]|AIza[0-9A-Za-z_-]{10,}',
      caseSensitive: false,
    ).hasMatch(prompt)) {
      throw const AiAssistantException('sensitive_content');
    }

    final OracleAiSession? session;
    try {
      session = await (acknowledgedAccountSession ?? _oracleSessionProvider)();
    } catch (_) {
      throw const AiAssistantException('network_error');
    }
    if (session == null || !session.isValid) {
      throw const AiAssistantException('sign_in_required');
    }

    http.Response response;
    try {
      response = await _http
          .post(
            _endpoint!,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
              if (acknowledgedAccountSession != null)
                'X-Masari-Provider-Notice':
                    OracleAccountClient.assistantPrivacyRevision,
            },
            body: jsonEncode({
              'message': prompt,
              'language': language,
              'consent': true,
              if (history.isNotEmpty) 'history': history,
            }),
          )
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const AiAssistantException('timeout');
    } catch (_) {
      throw const AiAssistantException('network_error');
    }

    if (response.statusCode == 401) {
      throw const AiAssistantException('oracle_session_expired');
    }
    if (response.statusCode == 403) {
      throw const AiAssistantException('oracle_access_denied');
    }
    if (response.statusCode == 429) {
      throw const AiAssistantException('quota_exceeded');
    }
    if (response.statusCode != 200) {
      throw const AiAssistantException('service_unavailable');
    }
    try {
      final payload = jsonDecode(response.body);
      if (payload is! Map<String, dynamic>) {
        throw const FormatException('Invalid response');
      }
      final answer = payload['answer'];
      if (answer is! String || answer.trim().isEmpty) {
        throw const FormatException('Empty response');
      }
      return answer;
    } catch (_) {
      throw const AiAssistantException('invalid_response');
    }
  }

  void dispose() {
    if (_ownsClient) _http.close();
  }
}
