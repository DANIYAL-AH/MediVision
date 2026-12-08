import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/application/linked_patients_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// Wallet overview showing the sections available to the signed-in patient
/// (`/wallet`) or to a caregiver for a specific patient (`/patients/{id}/wallet`).
class WalletOverviewScreen extends ConsumerStatefulWidget {
  const WalletOverviewScreen({
    this.patientId,
    super.key,
  });

  final String? patientId;

  @override
  ConsumerState<WalletOverviewScreen> createState() =>
      _WalletOverviewScreenState();
}

class _WalletOverviewScreenState extends ConsumerState<WalletOverviewScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.patientId != null) {
      Future<void>.microtask(() {
        if (!mounted) {
          return;
        }
        final state = ref.read(linkedPatientsControllerProvider);
        if (!state.hasLoaded && !state.isLoading) {
          unawaited(
            ref.read(linkedPatientsControllerProvider.notifier).loadPatients(),
          );
        }
      });
    }
  }

  static IconData _iconForSection(WalletSection section) {
    switch (section) {
      case WalletSection.myMedicines:
        return Icons.medication_outlined;
      case WalletSection.allergies:
        return Icons.warning_amber_outlined;
      case WalletSection.appointments:
        return Icons.event_note_outlined;
      case WalletSection.healthHistory:
        return Icons.history_edu_outlined;
      case WalletSection.emergencyProfile:
        return Icons.emergency_outlined;
      case WalletSection.prescriptionImages:
        return Icons.photo_library_outlined;
    }
  }

  static String _descriptionForSection(WalletSection section) {
    switch (section) {
      case WalletSection.myMedicines:
        return 'View current medicines and their review status.';
      case WalletSection.allergies:
        return 'Record and review allergies.';
      case WalletSection.appointments:
        return 'Add and update upcoming or past appointments.';
      case WalletSection.healthHistory:
        return 'Record and review medical history notes.';
      case WalletSection.emergencyProfile:
        return 'Keep emergency contact details up to date.';
      case WalletSection.prescriptionImages:
        return 'Upload, view, and manage prescription photos.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCaregiverView = widget.patientId != null;

    if (!isCaregiverView) {
      final user = ref.watch(authControllerProvider.select((s) => s.user));
      final enabled =
          user?.isFeatureEnabled(AppFeature.personalHealthWallet) ?? false;

      return Scaffold(
        appBar: AppBar(
          title: const Text('Personal Health Wallet'),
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
                    if (!enabled)
                      Card(
                        key: const Key('wallet_feature_disabled_card'),
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            'Personal Health Wallet is currently turned off for this profile.',
                            style: theme.textTheme.bodyLarge,
                          ),
                        ),
                      )
                    else
                      for (final section in WalletSection.values) ...<Widget>[
                        _WalletSectionTile(
                          section: section,
                          icon: _iconForSection(section),
                          description: _descriptionForSection(section),
                          accessLabel: 'View & Edit',
                          onTap: () => context.push(
                            AppRoutes.ownWalletSectionPath(section),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final patientId = widget.patientId!;
    final patientsState = ref.watch(linkedPatientsControllerProvider);
    final patient = patientsState.findById(patientId);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          patient != null ? '${patient.name} — Wallet' : 'Patient Wallet',
        ),
        actions: <Widget>[
          IconButton(
            key: const Key('wallet_overview_refresh_button'),
            tooltip: 'Refresh permissions',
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
                      key: const Key('wallet_overview_error_banner'),
                      message: patientsState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: patientsState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (patientsState.isLoading && patient == null) ...<Widget>[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (patient == null) ...<Widget>[
                    Card(
                      key: const Key('wallet_patient_not_found'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'This patient link is not active or could not be found.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ),
                  ] else if (patient.viewableSections.isEmpty) ...<Widget>[
                    Card(
                      key: const Key('wallet_no_permitted_sections'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No Wallet sections are shared with you for ${patient.name} yet.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ),
                  ] else ...<Widget>[
                    for (final section
                        in patient.viewableSections) ...<Widget>[
                      _WalletSectionTile(
                        section: section,
                        icon: _iconForSection(section),
                        description: _descriptionForSection(section),
                        accessLabel: patient.canEditSection(section)
                            ? 'View & Edit'
                            : 'View only',
                        onTap: () => context.push(
                          AppRoutes.patientWalletSectionPath(
                            patientId,
                            section,
                          ),
                        ),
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

class _WalletSectionTile extends StatelessWidget {
  const _WalletSectionTile({
    required this.section,
    required this.icon,
    required this.description,
    required this.accessLabel,
    required this.onTap,
  });

  final WalletSection section;
  final IconData icon;
  final String description;
  final String accessLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      key: Key('wallet_section_card_${section.apiValue}'),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(icon, color: colorScheme.primary),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          section.label,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    key: Key(
                      'wallet_section_access_badge_${section.apiValue}',
                    ),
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
                      accessLabel,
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
                description,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
