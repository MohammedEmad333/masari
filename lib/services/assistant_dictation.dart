import 'package:flutter/services.dart';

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
  const AssistantDictation();

  static const _channel = MethodChannel('moodle_reminder/assistant_dictation');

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
  }) async {
    try {
      final value = await _channel.invokeMapMethod<String, Object?>('start', {
        'language': arabic ? 'ar' : 'en',
        'installedAlternative': ?installedAlternative,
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
    }
  }

  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // No Android recognizer on this platform.
    } on PlatformException {
      // The screen also invalidates pending results independently.
    }
  }
}
