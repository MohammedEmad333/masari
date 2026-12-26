import 'package:flutter/material.dart';

import 'masari_theme.dart';

/// Reusable, direction-aware UI primitives for the Masari 2.3 redesign.
class MasariSectionHeader extends StatelessWidget {
  const MasariSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.alert = false,
  });

  final String title;
  final String? count;

  /// Red is reserved for counts that need attention.
  final bool alert;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        MasariCountBadge(count: count, alert: alert),
      ],
    );
  }
}

/// Hidden when there is nothing to count.
class MasariCountBadge extends StatelessWidget {
  const MasariCountBadge({super.key, required this.count, this.alert = false});

  final String? count;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final value = count;
    if (value == null || value.isEmpty || value == '0') {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Badge(
      backgroundColor: alert ? scheme.error : scheme.secondaryContainer,
      textColor: alert ? scheme.onError : scheme.onSecondaryContainer,
      label: Text(value),
    );
  }
}

class MasariEmptyState extends StatelessWidget {
  const MasariEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.action,
  });

  final IconData icon;
  final String title;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MasariSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: theme.colorScheme.primary),
            const SizedBox(height: MasariSpacing.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: MasariSpacing.xs),
            Text(description, textAlign: TextAlign.center),
            if (action != null) ...[
              const SizedBox(height: MasariSpacing.lg),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class MasariSettingsSection extends StatelessWidget {
  const MasariSettingsSection({
    super.key,
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MasariSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: MasariSpacing.md),
            child,
          ],
        ),
      ),
    );
  }
}
