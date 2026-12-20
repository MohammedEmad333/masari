import 'package:flutter/material.dart';

import '../theme/masari_theme.dart';

/// Privacy notice for the optional study assistant.
/// Explains external processing before the user chooses to send a question.
class MasariAssistantPrivacyNotice extends StatelessWidget {
  const MasariAssistantPrivacyNotice({super.key, required this.arabic});

  final bool arabic;

  static String title(bool arabic) =>
      arabic ? 'خصوصية المساعد' : 'Assistant privacy';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MasariSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.privacy_tip_outlined, color: scheme.primary),
                const SizedBox(width: MasariSpacing.sm),
                Expanded(
                  child: Text(
                    title(arabic),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: MasariSpacing.sm),
            Text(
              arabic
                  ? 'قد تتم مشاركة سؤالك وما يصل إلى 12 رسالة حديثة مع مزوّدي خدمات الذكاء الاصطناعي الخارجيين لتوليد ردّ.'
                  : 'Your question and up to 12 recent messages may be shared with external AI providers to generate a reply.',
            ),
            const SizedBox(height: MasariSpacing.sm),
            Text(
              arabic
                  ? 'لا تُدخل معلومات شخصية أو كلمات مرور أو رموز تقويم.'
                  : 'Do not include personal information, passwords or calendar tokens.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
