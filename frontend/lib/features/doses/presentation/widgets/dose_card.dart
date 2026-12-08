import 'package:flutter/material.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/domain/dose_sync_policy.dart';

bool _tzLoaded = false;

void _ensureTzLoaded() {
  if (_tzLoaded) {
    return;
  }
  tzdata.initializeTimeZones();
  _tzLoaded = true;
}

/// Formats a UTC [DateTime] into `YYYY-MM-DD HH:MM` in the user's [timezone].
String formatDoseDateTime(DateTime utcTime, String timezone) {
  _ensureTzLoaded();
  tz.Location location;
  try {
    location = tz.getLocation(
      timezone.trim().isNotEmpty ? timezone.trim() : AppConfig.defaultTimezone,
    );
  } catch (_) {
    try {
      location = tz.getLocation(AppConfig.defaultTimezone);
    } catch (_) {
      location = tz.UTC;
    }
  }
  final local = tz.TZDateTime.from(utcTime.toUtc(), location);
  final year = local.year.toString().padLeft(4, '0');
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$year-$month-$day $hour:$minute';
}

/// Accessible card showing one scheduled dose, its status/late badges,
/// and (on the patient phone only) Taken / Skipped buttons.
class DoseCard extends StatelessWidget {
  const DoseCard({
    required this.dose,
    required this.timezone,
    this.pending,
    this.readOnly = false,
    this.isBusy = false,
    this.onAnswer,
    super.key,
  });

  final DoseItem dose;
  final String timezone;
  final PendingDoseResponse? pending;
  final bool readOnly;
  final bool isBusy;
  final void Function(DoseResponseType response)? onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final display = describeDoseStatus(
      dose,
      pending: pending,
      readOnly: readOnly,
    );

    final Color badgeColor;
    if (display.label == DoseResponseType.taken.label) {
      badgeColor = colorScheme.secondary;
    } else if (display.label == DoseResponseType.notConfirmed.label) {
      badgeColor = colorScheme.error;
    } else if (display.label == DoseResponseType.skipped.label) {
      badgeColor = colorScheme.tertiary;
    } else {
      badgeColor = colorScheme.primary;
    }

    return Card(
      key: Key('dose_card_${dose.doseId}'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  dose.medicineName,
                  style: theme.textTheme.titleMedium,
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    Container(
                      key: Key('dose_status_${dose.doseId}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: badgeColor),
                      ),
                      child: Text(
                        display.label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (display.isLate)
                      Container(
                        key: Key('dose_late_${dose.doseId}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.tertiary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: colorScheme.tertiary),
                        ),
                        child: Text(
                          'Late',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (display.isPendingSync)
                      Container(
                        key: Key('dose_pending_sync_${dose.doseId}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: colorScheme.primary),
                        ),
                        child: Text(
                          'Pending sync',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Scheduled: ${formatDoseDateTime(dose.scheduledTime, timezone)}',
              style: theme.textTheme.bodyLarge,
            ),
            if (dose.strength != null &&
                dose.strength!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Strength: ${dose.strength}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (dose.instructions != null &&
                dose.instructions!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Instructions: ${dose.instructions}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (display.errorMessage != null &&
                display.errorMessage!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                display.errorMessage!,
                key: Key('dose_error_${dose.doseId}'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (!readOnly && display.canAnswer && onAnswer != null) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  FilledButton.icon(
                    key: Key('dose_taken_button_${dose.doseId}'),
                    onPressed:
                        isBusy ? null : () => onAnswer!(DoseResponseType.taken),
                    icon: const Icon(Icons.check),
                    label: const Text('Taken'),
                  ),
                  OutlinedButton.icon(
                    key: Key('dose_skipped_button_${dose.doseId}'),
                    onPressed: isBusy
                        ? null
                        : () => onAnswer!(DoseResponseType.skipped),
                    icon: const Icon(Icons.skip_next_outlined),
                    label: const Text('Skipped'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
