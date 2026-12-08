import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/presentation/widgets/dose_card.dart';
import 'package:medi_vision/features/notifications/application/notifications_controller.dart';
import 'package:medi_vision/features/notifications/domain/notification_models.dart';

/// Caregiver in-app notifications (`GET /notifications`) and per-link dose
/// notification settings (`PUT /notification-settings`) for `UC-11`.
///
/// Displays `text` exactly as stored by the backend without adding medicine names.
class CaregiverNotificationsScreen extends ConsumerStatefulWidget {
  const CaregiverNotificationsScreen({super.key});

  @override
  ConsumerState<CaregiverNotificationsScreen> createState() =>
      _CaregiverNotificationsScreenState();
}

class _CaregiverNotificationsScreenState
    extends ConsumerState<CaregiverNotificationsScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(
          ref.read(notificationsControllerProvider.notifier).loadAll(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(notificationsControllerProvider);
    final timezone =
        ref.watch(displaySettingsProvider.select((s) => s.timezone));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: <Widget>[
          IconButton(
            key: const Key('notifications_refresh_button'),
            tooltip: 'Refresh notifications',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: state.isLoading
                ? null
                : () => ref
                    .read(notificationsControllerProvider.notifier)
                    .loadAll(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _NotificationSettingsCard(state: state),
                  const SizedBox(height: 20),
                  Text(
                    'Dose Updates',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  if (state.notificationsError != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('notifications_error_banner'),
                      message: state.notificationsError!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: state.notificationsError!.fields,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (state.isLoadingNotifications &&
                      state.notifications.isEmpty) ...<Widget>[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (state.notifications.isEmpty) ...<Widget>[
                    Card(
                      key: const Key('notifications_empty_card'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No dose notifications yet.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ),
                  ] else ...<Widget>[
                    for (final item in state.notifications) ...<Widget>[
                      _NotificationItemCard(
                        item: item,
                        timezone: timezone,
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NotificationSettingsCard extends ConsumerWidget {
  const _NotificationSettingsCard({required this.state});

  final NotificationsState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return Card(
      key: const Key('notification_settings_card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Notification Settings',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              'Choose which patients send you dose update alerts.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            if (state.settingsError != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('notification_settings_error_banner'),
                message: state.settingsError!.message,
                kind: FeedbackBannerKind.error,
                fieldErrors: state.settingsError!.fields,
              ),
              const SizedBox(height: 12),
            ] else if (state.confirmationMessage != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('notification_settings_success_banner'),
                message: state.confirmationMessage!,
                kind: FeedbackBannerKind.success,
              ),
              const SizedBox(height: 12),
            ],
            if (state.isLoadingSettings && state.settings.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (state.settings.isEmpty)
              Text(
                'Link with a patient or create a patient profile to manage dose notification settings.',
                key: const Key('notification_settings_empty_text'),
                style: theme.textTheme.bodyMedium,
              )
            else
              for (final setting in state.settings)
                SwitchListTile(
                  key: Key('notification_setting_switch_${setting.linkId}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    setting.patientName,
                    style: theme.textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    setting.isCaregiverCreated
                        ? 'Caregiver-created profile'
                        : 'Linked patient',
                    style: theme.textTheme.bodyMedium,
                  ),
                  value: setting.enabled,
                  onChanged: state.updatingLinkIds.contains(setting.linkId)
                      ? null
                      : (bool enabled) {
                          unawaited(
                            ref
                                .read(notificationsControllerProvider.notifier)
                                .setNotificationEnabled(
                                  linkId: setting.linkId,
                                  enabled: enabled,
                                ),
                          );
                        },
                ),
          ],
        ),
      ),
    );
  }
}

class _NotificationItemCard extends StatelessWidget {
  const _NotificationItemCard({
    required this.item,
    required this.timezone,
  });

  final CaregiverNotificationItem item;
  final String timezone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final status = item.status;

    final Color? statusColor;
    if (status == DoseResponseType.taken) {
      statusColor = colorScheme.secondary;
    } else if (status == DoseResponseType.notConfirmed) {
      statusColor = colorScheme.error;
    } else if (status == DoseResponseType.skipped) {
      statusColor = colorScheme.tertiary;
    } else {
      statusColor = null;
    }

    return Card(
      key: Key('notification_card_${item.notificationId}'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              item.text,
              key: Key('notification_text_${item.notificationId}'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              formatDoseDateTime(item.createdAt, timezone),
              style: theme.textTheme.bodyMedium,
            ),
            if (status != null || item.late) ...<Widget>[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  if (status != null && statusColor != null)
                    Container(
                      key: Key('notification_status_${item.notificationId}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: statusColor),
                      ),
                      child: Text(
                        status.label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (item.late)
                    Container(
                      key: Key('notification_late_${item.notificationId}'),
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
                ],
              ),
            ],
            if (item.patientId.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: Key('notification_open_doses_${item.notificationId}'),
                onPressed: () => context.push(
                  AppRoutes.patientDosesPath(item.patientId),
                ),
                icon: const Icon(Icons.medication_outlined),
                label: const Text('View Patient Doses'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
