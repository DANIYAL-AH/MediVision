import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/presentation/widgets/dose_card.dart';

/// UC-10 Patient medicine reminders & dose response screen (`GET /doses`, `POST /doses/{id}/status`).
class PatientDosesScreen extends ConsumerStatefulWidget {
  const PatientDosesScreen({super.key});

  @override
  ConsumerState<PatientDosesScreen> createState() => _PatientDosesScreenState();
}

class _PatientDosesScreenState extends ConsumerState<PatientDosesScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(
          ref.read(dosesControllerProvider.notifier).loadAndSync(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dosesState = ref.watch(dosesControllerProvider);
    final timezone = ref.watch(displaySettingsProvider.select((s) => s.timezone));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Medicine Reminders'),
        actions: <Widget>[
          IconButton(
            key: const Key('patient_doses_refresh_button'),
            tooltip: 'Sync and refresh doses',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: dosesState.isLoading || dosesState.isSyncing
                ? null
                : () => ref
                    .read(dosesControllerProvider.notifier)
                    .loadAndSync(clearMessages: true),
            icon: const Icon(Icons.sync),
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
                  if (dosesState.notificationPermission ==
                      NotificationPermissionState.denied) ...<Widget>[
                    const AuthFeedbackBanner(
                      key: Key('doses_notification_permission_banner'),
                      message:
                          'Notifications are turned off on this phone. Enable notifications in system settings to get reminder alerts.',
                      kind: FeedbackBannerKind.error,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const Key('doses_open_settings_button'),
                      onPressed: () => ref
                          .read(dosesControllerProvider.notifier)
                          .openSystemNotificationSettings(),
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Open System Settings'),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (dosesState.syncMessage != null &&
                      dosesState.syncMessage!.isNotEmpty) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('patient_doses_sync_banner'),
                      message: dosesState.syncMessage!,
                      kind: FeedbackBannerKind.info,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (dosesState.error != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('patient_doses_error_banner'),
                      message: dosesState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: dosesState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (dosesState.pendingCount > 0) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('patient_doses_offline_queue_banner'),
                      message:
                          '${dosesState.pendingCount} dose answer(s) saved offline waiting to sync.',
                      kind: FeedbackBannerKind.info,
                    ),
                    const SizedBox(height: 16),
                  ],
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text('Show:', style: theme.textTheme.titleMedium),
                      for (final daysOption in const <int>[1, 2, 7, 14])
                        ChoiceChip(
                          key: Key('patient_doses_days_$daysOption'),
                          label: Text(daysOption == 1 ? '1 day' : '$daysOption days'),
                          selected: dosesState.days == daysOption,
                          onSelected: dosesState.isLoading
                              ? null
                              : (bool selected) {
                                  if (selected) {
                                    unawaited(
                                      ref
                                          .read(dosesControllerProvider.notifier)
                                          .loadAndSync(days: daysOption),
                                    );
                                  }
                                },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (dosesState.isLoading && dosesState.doses.isEmpty) ...<Widget>[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (dosesState.doses.isEmpty) ...<Widget>[
                    Card(
                      key: const Key('patient_doses_empty_card'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No scheduled doses in this window.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ),
                  ] else ...<Widget>[
                    for (final dose in dosesState.doses) ...<Widget>[
                      DoseCard(
                        dose: dose,
                        timezone: timezone,
                        pending: dosesState.pendingByDoseId[dose.doseId],
                        isBusy: dosesState.isSyncing,
                        onAnswer: (DoseResponseType response) => ref
                            .read(dosesControllerProvider.notifier)
                            .answerDose(dose: dose, response: response),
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
