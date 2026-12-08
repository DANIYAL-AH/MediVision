import 'package:flutter/material.dart';

/// Displays an exact backend medicine status (`Unreviewed` or `Confirmed`).
class MedicineStatusBadge extends StatelessWidget {
  const MedicineStatusBadge({
    required this.status,
    this.badgeKey,
    super.key,
  });

  final String status;
  final Key? badgeKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isConfirmed = status == 'Confirmed';
    final accentColor = isConfirmed ? colorScheme.secondary : colorScheme.tertiary;

    return Container(
      key: badgeKey,
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accentColor),
      ),
      child: Text(
        status,
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
