import 'package:flutter/material.dart';

import '../services/localized_text.dart';
import '../services/assistant_dictation.dart';

/// Drafts can be sent or continued with the mic. While listening only Cancel
/// is active; provisional words never become a sendable draft.
class MasariAssistantComposer extends StatelessWidget {
  static const _maxLines = 4;
  static const _inputPadding = EdgeInsetsDirectional.fromSTEB(16, 14, 4, 14);

  const MasariAssistantComposer({
    super.key,
    required this.controller,
    required this.arabic,
    required this.loading,
    required this.onSend,
    required this.onDictate,
    this.dictating = false,
    this.dictationPreview,
    this.enabled = true,
  });

  final TextEditingController controller;
  final bool arabic;
  final bool loading;
  final bool dictating;
  final String? dictationPreview;
  final bool enabled;
  final VoidCallback onSend;
  final VoidCallback onDictate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final editable = enabled && !loading;
    final preview = dictating ? dictationPreview : null;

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
                      child: Stack(
                        alignment: AlignmentDirectional.centerStart,
                        children: [
                          Opacity(
                            opacity: preview == null ? 1 : 0,
                            alwaysIncludeSemantics: true,
                            child: TextField(
                              controller: controller,
                              textDirection: textDirectionOf(
                                value.text,
                                Directionality.of(context),
                              ),
                              minLines: 1,
                              maxLines: _maxLines,
                              maxLength: AssistantDraft.maxLength,
                              enabled: editable,
                              keyboardType: TextInputType.multiline,
                              textInputAction: TextInputAction.send,
                              onSubmitted: (text) {
                                if (editable &&
                                    !dictating &&
                                    text.trim().isNotEmpty) {
                                  onSend();
                                }
                              },
                              decoration: InputDecoration(
                                hintText: preview != null
                                    ? null
                                    : (arabic
                                          ? 'اكتب سؤالك هنا...'
                                          : 'Message…'),
                                counterText: '',
                                filled: false,
                                contentPadding: _inputPadding,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                              ),
                            ),
                          ),
                          // Keep partials out of the editable controller so
                          // typing takes over and nothing provisional can send.
                          if (preview != null)
                            _InlineDictationPreview(text: preview),
                        ],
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
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: dictating
                                      ? (arabic
                                            ? 'إلغاء الإملاء'
                                            : 'Cancel dictation')
                                      : (arabic
                                            ? 'إملاء الرسالة'
                                            : 'Dictate message'),
                                  onPressed:
                                      editable &&
                                          (dictating ||
                                              AssistantDraft.canAppendDictation(
                                                value.text,
                                              ))
                                      ? onDictate
                                      : null,
                                  icon: Icon(
                                    dictating
                                        ? Icons.stop_circle_outlined
                                        : Icons.mic_none_rounded,
                                    color: dictating ? scheme.error : null,
                                  ),
                                ),
                                if (hasText)
                                  IconButton.filled(
                                    tooltip: arabic
                                        ? 'إرسال الرسالة'
                                        : 'Send message',
                                    onPressed: editable && !dictating
                                        ? onSend
                                        : null,
                                    icon: const Icon(Icons.send_rounded),
                                  ),
                              ],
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

// Keep the latest words visible when the hypothesis grows beyond four lines.
class _InlineDictationPreview extends StatelessWidget {
  const _InlineDictationPreview({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.useMaterial3
        ? theme.textTheme.bodyLarge
        : theme.textTheme.titleMedium;
    final painter = TextPainter(
      text: TextSpan(style: DefaultTextStyle.of(context).style.merge(style)),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    );
    final maxHeight =
        painter.preferredLineHeight * MasariAssistantComposer._maxLines;
    painter.dispose();
    return IgnorePointer(
      child: Padding(
        padding: MasariAssistantComposer._inputPadding,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            primary: false,
            reverse: true,
            physics: const NeverScrollableScrollPhysics(),
            child: Text(
              text,
              style: style,
              textDirection: textDirectionOf(text, Directionality.of(context)),
            ),
          ),
        ),
      ),
    );
  }
}
