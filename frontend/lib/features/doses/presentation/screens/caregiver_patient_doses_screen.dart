import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/application/linked_patients_controller.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/doses/presentation/widgets/dose_card.dart';

/// Read-only caregiver dose history screen (`GET /patients/{patient_id}/doses`).
///
/// Caregivers cannot post a dose status (`Taken`/`Skipped` buttons are hidden).
class CaregiverPatientDosesScreen extends ConsumerStatefulWidget {
  const CaregiverPatientDosesScreen({
    required this.patientId,
    super.key,
  });

  final String patientId;

  @override
  ConsumerState<CaregiverPatientDosesScreen> createState() =>
      _CaregiverPatientDosesScreenState();
}

class _CaregiverPatientDosesScreenState
    extends ConsumerState<CaregiverPatientDosesScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(
          ref
              .read(
                caregiverPatientDosesControllerProvider(widget.patientId)
                    .notifier,
              )
              .load(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dosesState = ref.watch(
      caregiverPatientDosesControllerProvider(widget.patientId),
    );
    final patient = ref.watch(
      linkedPatientsControllerProvider.select(
        (s) => s.findById(widget.patientId),
      ),
    );
    final timezone = ref.watch(displaySettingsProvider.select((s) => s.timezone));

    return Scaffold(
      appBar: AppBar(
        title: Text(
          patient != null ? '${patient.name} — Doses' : 'Patient Doses',
        ),
        actions: <Widget>[
          IconButton(
            key: const Key('caregiver_doses_refresh_button'),
            tooltip: 'Refresh doses',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: dosesState.isLoading
                ? null
                : () => ref
                    .read(
                      caregiverPatientDosesControllerProvider(widget.patientId)
                          .notifier,
                    )
                    .load(),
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
                  if (dosesState.error != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('caregiver_doses_error_banner'),
                      message: dosesState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: dosesState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ],
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text('Window:', style: theme.textTheme.titleMedium),
                      for (final daysOption in const <int>[1, 2, 7, 14])
                        ChoiceChip(
                          key: Key('caregiver_doses_days_$daysOption'),
                          label: Text(daysOption == 1 ? '1 day' : '$daysOption days'),
                          selected: dosesState.days == daysOption,
                          onSelected: dosesState.isLoading
                              ? null
                              : (bool selected) {
                                  if (selected) {
                                    unawaited(
                                      ref
                                          .read(
                                            caregiverPatientDosesControllerProvider(
                                              widget.patientId,
                                            ).notifier,
                                          )
                                          .load(days: daysOption),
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
                      key: const Key('caregiver_doses_empty_card'),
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
                        readOnly: true,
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
