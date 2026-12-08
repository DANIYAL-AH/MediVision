import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/application/linked_patients_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// Caregiver screen listing active linked (`PatientManaged`) and created
/// (`CaregiverCreated`) patients (`GET /patients`) to open their Wallet.
class LinkedPatientsScreen extends ConsumerStatefulWidget {
  const LinkedPatientsScreen({super.key});

  @override
  ConsumerState<LinkedPatientsScreen> createState() =>
      _LinkedPatientsScreenState();
}

class _LinkedPatientsScreenState extends ConsumerState<LinkedPatientsScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(
          ref.read(linkedPatientsControllerProvider.notifier).loadPatients(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final patientsState = ref.watch(linkedPatientsControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Linked Patients'),
        actions: <Widget>[
          IconButton(
            key: const Key('linked_patients_refresh_button'),
            tooltip: 'Refresh linked patients',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: patientsState.isLoading
                ? null
                : () => ref
                    .read(linkedPatientsControllerProvider.notifier)
                    .loadPatients(),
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
                  if (patientsState.error != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('linked_patients_error_banner'),
                      message: patientsState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: patientsState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (patientsState.isLoading &&
                      patientsState.patients.isEmpty) ...<Widget>[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (patientsState.patients.isEmpty) ...<Widget>[
                    Card(
                      key: const Key('linked_patients_empty_card'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No linked or created patients yet. Accept an invitation or create a patient profile to open their Wallet.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ),
                  ] else ...<Widget>[
                    for (final patient in patientsState.patients) ...<Widget>[
                      _LinkedPatientCard(patient: patient),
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

class _LinkedPatientCard extends StatelessWidget {
  const _LinkedPatientCard({required this.patient});

  final PatientSummary patient;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final viewable = patient.viewableSections;

    return Card(
      key: Key('linked_patient_card_${patient.patientId}'),
      child: Padding(
        padding: const EdgeInsets.all(20),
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
                  patient.name,
                  style: theme.textTheme.titleLarge,
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colorScheme.primary),
                  ),
                  child: Text(
                    patient.isCaregiverCreated
                        ? 'Caregiver-Created'
                        : 'Patient-Managed',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              patient.isCaregiverCreated
                  ? 'Full Wallet access (all 6 sections).'
                  : viewable.isEmpty
                      ? 'No Wallet sections shared with you yet.'
                      : 'Allowed sections: ${viewable.map((s) => s.label).join(', ')}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: Key('linked_patient_open_wallet_${patient.patientId}'),
              onPressed: () => context.push(
                AppRoutes.patientWalletPath(patient.patientId),
              ),
              icon: const Icon(Icons.folder_shared_outlined),
              label: const Text('Open Health Wallet'),
            ),
            if (patient.canViewSection(WalletSection.myMedicines)) ...<Widget>[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: Key('linked_patient_view_doses_${patient.patientId}'),
                onPressed: () => context.push(
                  AppRoutes.patientDosesPath(patient.patientId),
                ),
                icon: const Icon(Icons.medication_outlined),
                label: const Text('View Dose History'),
              ),
            ],
            if (patient.isCaregiverCreated) ...<Widget>[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: Key('linked_patient_manage_faces_${patient.patientId}'),
                onPressed: () => context.push(
                  AppRoutes.patientFacesPath(patient.patientId),
                ),
                icon: const Icon(Icons.face_outlined),
                label: const Text('Manage Faces'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
