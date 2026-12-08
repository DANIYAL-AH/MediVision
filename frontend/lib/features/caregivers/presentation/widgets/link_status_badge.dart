import 'package:flutter/material.dart';

import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// Accessible status pill for `Pending`, `Active`, and `Expired` caregiver links.
class LinkStatusBadge extends StatelessWidget {
  const LinkStatusBadge({
    required this.status,
    super.key,
  });

  final LinkStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final Color accent;
    switch (status) {
      case LinkStatus.active:
        accent = colorScheme.secondary;
      case LinkStatus.pending:
        accent = colorScheme.primary;
      case LinkStatus.expired:
      case LinkStatus.declined:
      case LinkStatus.cancelled:
      case LinkStatus.revoked:
      case LinkStatus.removed:
        accent = colorScheme.error;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent, width: 1.5),
      ),
      child: Text(
        status.label,
        style: theme.textTheme.labelLarge?.copyWith(
          color: colorScheme.onSurface,
        ),
      ),
    );
  }
}

/// Formats a UTC ISO-8601 timestamp into the user's timezone (`Asia/Karachi` default).
String formatTimestampInTimezone(String? isoUtc, String timezone) {
  if (isoUtc == null || isoUtc.isEmpty) {
    return '';
  }
  final parsed = DateTime.tryParse(isoUtc);
  if (parsed == null) {
    return isoUtc;
  }

  final utc = parsed.toUtc();
  final DateTime zoned;
  final String suffix;
  if (timezone == 'Asia/Karachi') {
    zoned = utc.add(const Duration(hours: 5));
    suffix = 'PKT';
  } else if (timezone == 'UTC' || timezone == 'Etc/UTC') {
    zoned = utc;
    suffix = 'UTC';
  } else {
    zoned = utc.toLocal();
    suffix = timezone;
  }

  final mm = zoned.month.toString().padLeft(2, '0');
  final dd = zoned.day.toString().padLeft(2, '0');
  final hh = zoned.hour.toString().padLeft(2, '0');
  final min = zoned.minute.toString().padLeft(2, '0');
  return '${zoned.year}-$mm-$dd $hh:$min ($suffix)';
}
