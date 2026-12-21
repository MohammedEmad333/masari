import 'package:flutter/material.dart';

/// The trailing action is dictation for an empty draft and Send for text.
class MasariAssistantComposer extends StatelessWidget {
  const MasariAssistantComposer({
    super.key,
    required this.controller,
    required this.arabic,
    required this.loading,
    required this.onSend,
    required this.onDictate,
    this.dictating = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final bool arabic;
  final bool loading;
  final bool dictating;
  final bool enabled;
  final VoidCallback onSend;
  final VoidCallback onDictate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final editable = enabled && !loading;
    return SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(
            top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .7)),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: DecoratedBox(
            key: const ValueKey('assistant-message-bar'),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(26),
            ),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final hasText = value.text.trim().isNotEmpty;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 500,
                        enabled: editable,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (text) {
                          if (editable && text.trim().isNotEmpty) onSend();
                        },
                        decoration: InputDecoration(
                          hintText: arabic ? 'اكتب سؤالك هنا...' : 'Message…',
                          counterText: '',
                          filled: false,
                          contentPadding: const EdgeInsetsDirectional.fromSTEB(
                            16,
                            14,
                            4,
                            14,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: 3,
                        bottom: 2,
                      ),
                      child: loading
                          ? SizedBox.square(
                              dimension: 48,
                              child: Center(
                                child: SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    semanticsLabel: arabic
                                        ? 'جارٍ الإرسال'
                                        : 'Sending message',
                                  ),
                                ),
                              ),
                            )
                          : hasText
                          ? IconButton.filled(
                              tooltip: arabic
                                  ? 'إرسال الرسالة'
                                  : 'Send message',
                              onPressed: editable ? onSend : null,
                              icon: const Icon(Icons.send_rounded),
                            )
                          : IconButton(
                              tooltip: dictating
                                  ? (arabic
                                        ? 'إلغاء الإملاء'
                                        : 'Cancel dictation')
                                  : (arabic
                                        ? 'إملاء الرسالة'
                                        : 'Dictate message'),
                              onPressed: editable ? onDictate : null,
                              icon: Icon(
                                dictating
                                    ? Icons.stop_circle_outlined
                                    : Icons.mic_none_rounded,
                                color: dictating ? scheme.error : null,
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
