import 'package:flutter/material.dart' show StringCharacters;
import 'package:flutter/services.dart';

/// Build live and final text identically without changing the existing draft.
abstract final class AssistantDraft {
  static const maxLength = 500;

  static String _dictationPrefix(String draft) =>
      draft.isNotEmpty && draft.trimRight() == draft ? '$draft ' : draft;

  static bool canAppendDictation(String draft) =>
      _dictationPrefix(draft).characters.length < maxLength;

  static String? appendDictation(String draft, String spoken) {
    final prefix = _dictationPrefix(draft);
    final room = maxLength - prefix.characters.length;
    final transcript = spoken.trim();
    if (room <= 0 || transcript.isEmpty) return null;
    return '$prefix${transcript.characters.take(room)}';
  }
}

typedef DictationResult = ({
  String status,
  String? text,
  String? requestedLanguage,
  String? alternativeTag,
  String? alternativeLanguage,
  ({String languageTag, bool began, bool ended})? noTextDetails,
});

/// Android's on-device recognizer is the only implementation. Unsupported
/// devices and missing local language models fall back to typing, not cloud.
class AssistantDictation {
  AssistantDictation();

  static const _channel = MethodChannel('moodle_reminder/assistant_dictation');
  static final _previewCallbacks = <int, Future<void> Function(String)>{};
  static int _nextPreviewSession = 0;
  int? _previewSession;

  static Future<void> _receivePreview(MethodCall call) async {
    if (call.method != 'partial') return;
    final args = call.arguments;
    if (args is! Map) return;
    final session = args['previewSession'];
    final text = args['text'];
    if (session is int && text is String) {
      await _previewCallbacks[session]?.call(text);
    }
  }

  void _forgetPreview(int? session) {
    if (session == null) return;
    _previewCallbacks.remove(session);
    if (_previewSession == session) _previewSession = null;
  }

  static const DictationResult _unavailable = (
    status: 'bridge_unavailable',
    text: null,
    requestedLanguage: null,
    alternativeTag: null,
    alternativeLanguage: null,
    noTextDetails: null,
  );

  Future<DictationResult> start({
    required bool arabic,
    String? installedAlternative,
    Future<void> Function(String)? onPartial,
  }) async {
    final int? session;
    if (onPartial != null) {
      session = ++_nextPreviewSession;
      _previewSession = session;
      _previewCallbacks[session] = onPartial;
      _channel.setMethodCallHandler(_receivePreview);
    } else {
      session = null;
    }
    try {
      final value = await _channel.invokeMapMethod<String, Object?>('start', {
        'language': arabic ? 'ar' : 'en',
        'installedAlternative': ?installedAlternative,
        'previewSession': ?session,
      });
      String? field(String key) {
        final item = value?[key];
        return item is String && item.isNotEmpty ? item : null;
      }

      final tag = field('selectedLanguageTag');
      final began = value?['speechBegan'];
      final ended = value?['speechEnded'];
      return (
        status: field('status') ?? 'bridge_unavailable',
        text: field('text'),
        requestedLanguage: field('requestedLanguage'),
        alternativeTag: field('alternativeTag'),
        alternativeLanguage: field('alternativeLanguage'),
        noTextDetails: tag != null && began is bool && ended is bool
            ? (languageTag: tag, began: began, ended: ended)
            : null,
      );
    } on MissingPluginException {
      return _unavailable;
    } on PlatformException {
      return _unavailable;
    } finally {
      _forgetPreview(session);
    }
  }

  Future<void> cancel() async {
    _forgetPreview(_previewSession);
    try {
      await _channel.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // No Android recognizer on this platform.
    } on PlatformException {
      // The screen also invalidates pending results independently.
    }
  }
}
