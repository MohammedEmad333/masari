import 'package:flutter/services.dart';

/// Android's on-device recognizer is the only implementation. Unsupported
/// devices and missing local language models fall back to typing, not cloud.
class AssistantDictation {
  const AssistantDictation();

  static const _channel = MethodChannel('moodle_reminder/assistant_dictation');

  Future<({String status, String? text})> start({required bool arabic}) async {
    try {
      final value = await _channel.invokeMapMethod<String, Object?>('start', {
        'language': arabic ? 'ar' : 'en',
      });
      final status = value?['status'];
      final text = value?['text'];
      return (
        status: status is String ? status : 'bridge_unavailable',
        text: text is String ? text : null,
      );
    } on MissingPluginException {
      return (status: 'bridge_unavailable', text: null);
    } on PlatformException {
      return (status: 'bridge_unavailable', text: null);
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
