import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/application/linked_patients_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/medicines/domain/ocr_models.dart';
import 'package:medi_vision/features/medicines/presentation/widgets/medicine_status_badge.dart';
import 'package:medi_vision/features/wallet/application/wallet_section_controller.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// Displays a single Wallet section for either the signed-in patient (`/wallet/...`)
/// or a caregiver viewing a patient (`/patients/{patientId}/wallet/...`).
class WalletSectionScreen extends ConsumerStatefulWidget {
  const WalletSectionScreen({
    required this.section,
    this.patientId,
    super.key,
  });

  final WalletSection section;
  final String? patientId;

  @override
  ConsumerState<WalletSectionScreen> createState() =>
      _WalletSectionScreenState();
}

class _WalletSectionScreenState extends ConsumerState<WalletSectionScreen> {
  WalletTarget get _target => widget.patientId == null
      ? const WalletTarget.own()
      : WalletTarget.forPatient(widget.patientId!);

  WalletSectionArgs get _args => WalletSectionArgs(
        target: _target,
        section: widget.section,
      );

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (!mounted) {
        return;
      }
      if (widget.patientId != null) {
        final patientsState = ref.read(linkedPatientsControllerProvider);
        if (!patientsState.hasLoaded && !patientsState.isLoading) {
          unawaited(
            ref.read(linkedPatientsControllerProvider.notifier).loadPatients(),
          );
        }
      }
      unawaited(
        ref.read(walletSectionControllerProvider(_args).notifier).load(),
      );
    });
  }

  bool _canEdit(WidgetRef ref) {
    if (widget.patientId == null) {
      final user = ref.watch(authControllerProvider.select((s) => s.user));
      return user != null &&
          user.role == UserRole.patient &&
          user.isFeatureEnabled(AppFeature.personalHealthWallet);
    }
    final patient = ref.watch(
      linkedPatientsControllerProvider.select(
        (s) => s.findById(widget.patientId!),
      ),
    );
    return patient?.canEditSection(widget.section) ?? false;
  }

  void _openManualMedicine({String? initialMessage}) {
    final path = widget.patientId == null
        ? AppRoutes.ownManualMedicinePath()
        : AppRoutes.patientManualMedicinePath(widget.patientId!);
    unawaited(
      context.push(
        path,
        extra: ManualMedicineRouteArgs(initialMessage: initialMessage),
      ),
    );
  }

  void _openMedicineReview(
    WalletMedicine medicine, {
    List<String> ocrLines = const <String>[],
    String? ocrMessage,
    int? processingMs,
  }) {
    final path = widget.patientId == null
        ? AppRoutes.ownMedicineReviewPath(medicine.medicineId)
        : AppRoutes.patientMedicineReviewPath(
            widget.patientId!,
            medicine.medicineId,
          );
    unawaited(
      context.push(
        path,
        extra: MedicineReviewRouteArgs(
          medicine: medicine,
          ocrLines: ocrLines,
          ocrMessage: ocrMessage,
          processingMs: processingMs,
        ),
      ),
    );
  }

  void _openMedicineSchedule(WalletMedicine medicine) {
    final path = widget.patientId == null
        ? AppRoutes.ownMedicineSchedulePath(medicine.medicineId)
        : AppRoutes.patientMedicineSchedulePath(
            widget.patientId!,
            medicine.medicineId,
          );
    unawaited(
      context.push(
        path,
        extra: MedicineScheduleRouteArgs(medicine: medicine),
      ),
    );
  }

  bool _canScheduleMedicine(WidgetRef ref, bool canEdit) {
    if (!canEdit) {
      return false;
    }
    if (widget.patientId != null) {
      return true;
    }
    final user = ref.watch(authControllerProvider.select((s) => s.user));
    return user?.isFeatureEnabled(AppFeature.medicineReminders) ?? false;
  }

  Future<void> _handleOcrPick(ImageSource source) async {
    final result = await ref
        .read(walletSectionControllerProvider(_args).notifier)
        .pickAndReadPrescription(source);
    if (!mounted) {
      return;
    }

    switch (result) {
      case OcrFlowCancelled():
      case OcrFlowError():
        return;
      case OcrFlowFallbackManual(:final message):
        _openManualMedicine(initialMessage: message);
        return;
      case OcrFlowReview(:final response):
        final medicine = response.medicine;
        if (medicine == null) {
          _openManualMedicine(initialMessage: response.message);
          return;
        }
        _openMedicineReview(
          medicine,
          ocrLines: response.lines,
          ocrMessage: response.message,
          processingMs: response.processingMs,
        );
        return;
    }
  }

  Future<void> _openRecordDialog({WalletRecord? existing}) async {
    ref.read(walletSectionControllerProvider(_args).notifier).clearFeedback();
    await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _WalletRecordDialog(
          args: _args,
          existing: existing,
        );
      },
    );
  }

  Future<void> _confirmAndDeleteImage(WalletRecord record) async {
    ref.read(walletSectionControllerProvider(_args).notifier).clearFeedback();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          key: const Key('wallet_delete_image_confirm_dialog'),
          title: const Text('Delete Prescription Image?'),
          content: const Text(
            'This permanently removes this prescription image from the Health Wallet.',
          ),
          actions: <Widget>[
            TextButton(
              key: const Key('wallet_delete_image_cancel_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('wallet_delete_image_confirm_button'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      await ref
          .read(walletSectionControllerProvider(_args).notifier)
          .deleteImage(record.recordId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sectionState = ref.watch(walletSectionControllerProvider(_args));
    final canEdit = _canEdit(ref);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.section.label),
        actions: <Widget>[
          IconButton(
            key: const Key('wallet_section_refresh_button'),
            tooltip: 'Refresh ${widget.section.label}',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: sectionState.isLoading
                ? null
                : () => ref
                    .read(walletSectionControllerProvider(_args).notifier)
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
                  if (sectionState.error != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('wallet_section_error_banner'),
                      message: sectionState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: sectionState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ] else if (sectionState.confirmationMessage !=
                      null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('wallet_section_confirmation_banner'),
                      message: sectionState.confirmationMessage!,
                      kind: FeedbackBannerKind.success,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (widget.section.isPrescriptionImages &&
                      canEdit) ...<Widget>[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              'Upload Prescription Image',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'JPEG or PNG only, maximum 10 MB.',
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: <Widget>[
                                FilledButton.icon(
                                  key: const Key('wallet_upload_camera_button'),
                                  onPressed: sectionState.isSubmitting
                                      ? null
                                      : () => ref
                                          .read(
                                            walletSectionControllerProvider(
                                              _args,
                                            ).notifier,
                                          )
                                          .pickAndUploadImage(
                                            ImageSource.camera,
                                          ),
                                  icon: const Icon(Icons.camera_alt_outlined),
                                  label: const Text('Take Photo'),
                                ),
                                OutlinedButton.icon(
                                  key: const Key(
                                    'wallet_upload_gallery_button',
                                  ),
                                  onPressed: sectionState.isSubmitting
                                      ? null
                                      : () => ref
                                          .read(
                                            walletSectionControllerProvider(
                                              _args,
                                            ).notifier,
                                          )
                                          .pickAndUploadImage(
                                            ImageSource.gallery,
                                          ),
                                  icon: const Icon(
                                    Icons.photo_library_outlined,
                                  ),
                                  label: const Text('Choose from Gallery'),
                                ),
                              ],
                            ),
                            if (sectionState.isSubmitting) ...<Widget>[
                              const SizedBox(height: 12),
                              const LinearProgressIndicator(),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ] else if (widget.section.isMedicines &&
                      (canEdit || widget.patientId != null)) ...<Widget>[
                    if (canEdit) ...<Widget>[
                      Card(
                        key: const Key('medicines_actions_card'),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                'Add Medicine',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Scan a prescription for review, or enter medicine details manually.',
                                style: theme.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: <Widget>[
                                  FilledButton.icon(
                                    key: const Key(
                                      'medicines_capture_prescription_button',
                                    ),
                                    onPressed: sectionState.isSubmitting
                                        ? null
                                        : () =>
                                            _handleOcrPick(ImageSource.camera),
                                    icon: const Icon(Icons.camera_alt_outlined),
                                    label: const Text('Capture prescription'),
                                  ),
                                  OutlinedButton.icon(
                                    key: const Key(
                                      'medicines_upload_prescription_button',
                                    ),
                                    onPressed: sectionState.isSubmitting
                                        ? null
                                        : () => _handleOcrPick(
                                              ImageSource.gallery,
                                            ),
                                    icon: const Icon(
                                      Icons.photo_library_outlined,
                                    ),
                                    label: const Text('Upload prescription'),
                                  ),
                                  OutlinedButton.icon(
                                    key: const Key(
                                      'medicines_enter_manually_button',
                                    ),
                                    onPressed: sectionState.isSubmitting
                                        ? null
                                        : () => _openManualMedicine(),
                                    icon: const Icon(Icons.edit_note_outlined),
                                    label: const Text('Enter manually'),
                                  ),
                                ],
                              ),
                              if (sectionState.isSubmitting) ...<Widget>[
                                const SizedBox(height: 12),
                                const LinearProgressIndicator(),
                                const SizedBox(height: 6),
                                Text(
                                  'Reading prescription...',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (widget.patientId != null) ...<Widget>[
                      Card(
                        key: const Key('caregiver_doses_history_card'),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                'Dose History',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'View scheduled and recorded doses for this patient.',
                                style: theme.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 12),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton.icon(
                                  key: const Key(
                                    'caregiver_view_doses_button',
                                  ),
                                  onPressed: sectionState.isSubmitting
                                      ? null
                                      : () => context.push(
                                            AppRoutes.patientDosesPath(
                                              widget.patientId!,
                                            ),
                                          ),
                                  icon: const Icon(Icons.medication_outlined),
                                  label: const Text('View Dose History'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ] else if (!widget.section.isEmergencyProfile &&
                      !widget.section.isMedicines &&
                      canEdit) ...<Widget>[
                    FilledButton.icon(
                      key: const Key('wallet_add_button'),
                      onPressed: sectionState.isSubmitting
                          ? null
                          : () => _openRecordDialog(),
                      icon: const Icon(Icons.add),
                      label: Text('Add ${_singularLabel(widget.section)}'),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (sectionState.isLoading &&
                      sectionState.records.isEmpty &&
                      sectionState.medicines.isEmpty) ...<Widget>[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (widget.section.isMedicines) ...<Widget>[
                    _buildMedicinesList(theme, sectionState, canEdit),
                  ] else if (widget.section.isEmergencyProfile) ...<Widget>[
                    _buildEmergencyProfile(theme, sectionState, canEdit),
                  ] else if (widget.section.isPrescriptionImages) ...<Widget>[
                    _buildPrescriptionImagesList(theme, sectionState, canEdit),
                  ] else ...<Widget>[
                    _buildStandardRecordsList(theme, sectionState, canEdit),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMedicinesList(
    ThemeData theme,
    WalletSectionState sectionState,
    bool canEdit,
  ) {
    if (sectionState.medicines.isEmpty) {
      return Card(
        key: const Key('wallet_empty_card'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'No medicines recorded yet.',
            style: theme.textTheme.bodyLarge,
          ),
        ),
      );
    }

    final canSchedule = _canScheduleMedicine(ref, canEdit);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final med in sectionState.medicines) ...<Widget>[
          _MedicineCard(
            medicine: med,
            canEdit: canEdit,
            canSchedule: canSchedule,
            isBusy: sectionState.isSubmitting,
            onReviewOrEdit: () => _openMedicineReview(med),
            onSchedule: () => _openMedicineSchedule(med),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildEmergencyProfile(
    ThemeData theme,
    WalletSectionState sectionState,
    bool canEdit,
  ) {
    final existing =
        sectionState.records.isNotEmpty ? sectionState.records.first : null;

    return Card(
      key: const Key('wallet_emergency_profile_card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Emergency Profile',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (existing == null) ...<Widget>[
              Text(
                'No emergency profile has been added yet.',
                style: theme.textTheme.bodyLarge,
              ),
            ] else ...<Widget>[
              _DetailRow(
                label: 'Emergency contact',
                value: existing.stringDetail('emergency_contact'),
                valueKey: const Key('wallet_emergency_contact_value'),
              ),
              if (existing.stringDetail('blood_group').isNotEmpty)
                _DetailRow(
                  label: 'Blood group',
                  value: existing.stringDetail('blood_group'),
                ),
              if (existing.stringDetail('doctor_contact').isNotEmpty)
                _DetailRow(
                  label: 'Doctor contact',
                  value: existing.stringDetail('doctor_contact'),
                ),
              if (existing.stringDetail('notes').isNotEmpty)
                _DetailRow(
                  label: 'Notes',
                  value: existing.stringDetail('notes'),
                ),
            ],
            if (canEdit) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('wallet_emergency_edit_button'),
                onPressed: sectionState.isSubmitting
                    ? null
                    : () => _openRecordDialog(existing: existing),
                icon: Icon(existing == null ? Icons.add : Icons.edit_outlined),
                label: Text(
                  existing == null
                      ? 'Add Emergency Profile'
                      : 'Update Emergency Profile',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrescriptionImagesList(
    ThemeData theme,
    WalletSectionState sectionState,
    bool canEdit,
  ) {
    if (sectionState.records.isEmpty) {
      return Card(
        key: const Key('wallet_empty_card'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'No prescription images uploaded yet.',
            style: theme.textTheme.bodyLarge,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final record in sectionState.records) ...<Widget>[
          _PrescriptionImageCard(
            record: record,
            bytes: sectionState.imageBytes[record.recordId],
            isLoadingBytes:
                sectionState.loadingImageIds.contains(record.recordId),
            loadError: sectionState.imageErrors[record.recordId],
            canEdit: canEdit,
            isBusy: sectionState.isSubmitting,
            onRetryLoad: () => ref
                .read(walletSectionControllerProvider(_args).notifier)
                .loadImageBytes(record.recordId),
            onDelete: () => _confirmAndDeleteImage(record),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildStandardRecordsList(
    ThemeData theme,
    WalletSectionState sectionState,
    bool canEdit,
  ) {
    if (sectionState.records.isEmpty) {
      return Card(
        key: const Key('wallet_empty_card'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'No ${widget.section.label.toLowerCase()} records yet.',
            style: theme.textTheme.bodyLarge,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final record in sectionState.records) ...<Widget>[
          _StandardWalletRecordCard(
            section: widget.section,
            record: record,
            canEditInPlace: canEdit && widget.section.allowsEditInPlace,
            isBusy: sectionState.isSubmitting,
            onEdit: () => _openRecordDialog(existing: record),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  static String _singularLabel(WalletSection section) {
    switch (section) {
      case WalletSection.allergies:
        return 'Allergy';
      case WalletSection.appointments:
        return 'Appointment';
      case WalletSection.healthHistory:
        return 'Health History';
      case WalletSection.emergencyProfile:
        return 'Emergency Profile';
      case WalletSection.myMedicines:
        return 'Medicine';
      case WalletSection.prescriptionImages:
        return 'Prescription Image';
    }
  }
}

class _MedicineCard extends StatelessWidget {
  const _MedicineCard({
    required this.medicine,
    required this.canEdit,
    required this.canSchedule,
    required this.isBusy,
    required this.onReviewOrEdit,
    required this.onSchedule,
  });

  final WalletMedicine medicine;
  final bool canEdit;
  final bool canSchedule;
  final bool isBusy;
  final VoidCallback onReviewOrEdit;
  final VoidCallback onSchedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isConfirmed = medicine.status == 'Confirmed';

    return Card(
      key: Key('wallet_medicine_card_${medicine.medicineId}'),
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
                  medicine.name.trim().isEmpty
                      ? 'Unnamed medicine'
                      : medicine.name,
                  style: theme.textTheme.titleMedium,
                ),
                MedicineStatusBadge(
                  status: medicine.status,
                  badgeKey: Key('wallet_medicine_status_${medicine.medicineId}'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Source: ${medicine.source}',
              style: theme.textTheme.bodyMedium,
            ),
            if (medicine.strength != null &&
                medicine.strength!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Strength: ${medicine.strength}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (medicine.instructions != null &&
                medicine.instructions!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Instructions: ${medicine.instructions}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (medicine.schedule != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Schedule: ${medicine.schedule!.times.join(', ')} (${medicine.schedule!.repeat})'
                '${medicine.schedule!.paused ? ' — Paused' : ''}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (canEdit) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  if (isConfirmed) ...<Widget>[
                    OutlinedButton.icon(
                      key: Key('medicine_edit_button_${medicine.medicineId}'),
                      onPressed: isBusy ? null : onReviewOrEdit,
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                    ),
                    if (canSchedule)
                      FilledButton.icon(
                        key: Key(
                          'medicine_schedule_button_${medicine.medicineId}',
                        ),
                        onPressed: isBusy ? null : onSchedule,
                        icon: const Icon(Icons.alarm_add_outlined),
                        label: Text(
                          medicine.schedule == null
                              ? 'Set Schedule'
                              : 'Edit Schedule',
                        ),
                      ),
                  ] else
                    FilledButton.icon(
                      key: Key(
                        'medicine_review_confirm_button_${medicine.medicineId}',
                      ),
                      onPressed: isBusy ? null : onReviewOrEdit,
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Review & Confirm'),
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

class _StandardWalletRecordCard extends StatelessWidget {
  const _StandardWalletRecordCard({
    required this.section,
    required this.record,
    required this.canEditInPlace,
    required this.isBusy,
    required this.onEdit,
  });

  final WalletSection section;
  final WalletRecord record;
  final bool canEditInPlace;
  final bool isBusy;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final requiredKey = section.requiredFieldKey;
    final primaryValue =
        requiredKey != null ? record.stringDetail(requiredKey) : '';

    return Card(
      key: Key('wallet_record_card_${record.recordId}'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (primaryValue.isNotEmpty) ...<Widget>[
              Text(
                section.requiredFieldLabel,
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(
                primaryValue,
                style: theme.textTheme.titleMedium,
              ),
            ],
            for (final entry in record.details.entries)
              if (entry.key != requiredKey &&
                  entry.value != null &&
                  entry.value.toString().trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                _DetailRow(
                  label: _prettyKey(entry.key),
                  value: entry.value.toString(),
                ),
              ],
            if (canEditInPlace) ...<Widget>[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: Key('wallet_edit_button_${record.recordId}'),
                  onPressed: isBusy ? null : onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _prettyKey(String raw) {
    switch (raw) {
      case 'reaction':
        return 'Reaction';
      case 'doctor':
        return 'Doctor';
      case 'location':
        return 'Location';
      case 'date':
        return 'Date';
      case 'notes':
        return 'Notes';
      default:
        return raw;
    }
  }
}

class _PrescriptionImageCard extends StatelessWidget {
  const _PrescriptionImageCard({
    required this.record,
    required this.bytes,
    required this.isLoadingBytes,
    required this.loadError,
    required this.canEdit,
    required this.isBusy,
    required this.onRetryLoad,
    required this.onDelete,
  });

  final WalletRecord record;
  final Uint8List? bytes;
  final bool isLoadingBytes;
  final String? loadError;
  final bool canEdit;
  final bool isBusy;
  final VoidCallback onRetryLoad;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      key: Key('wallet_record_card_${record.recordId}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (isLoadingBytes) ...<Widget>[
              const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              ),
            ] else if (loadError != null) ...<Widget>[
              Text(
                loadError!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.error,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: onRetryLoad,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry Download'),
              ),
            ] else if (bytes != null) ...<Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  bytes!,
                  key: Key('wallet_image_memory_${record.recordId}'),
                  height: 220,
                  fit: BoxFit.contain,
                  errorBuilder: (
                    BuildContext context,
                    Object error,
                    StackTrace? stackTrace,
                  ) {
                    return Container(
                      key: Key('wallet_image_fallback_${record.recordId}'),
                      height: 120,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colorScheme.outline),
                      ),
                      child: Text(
                        'Prescription image (${bytes!.length} bytes)',
                        style: theme.textTheme.bodyMedium,
                      ),
                    );
                  },
                ),
              ),
            ],
            if (record.createdAt != null &&
                record.createdAt!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Uploaded: ${record.createdAt}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (canEdit) ...<Widget>[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: Key('wallet_delete_image_button_${record.recordId}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colorScheme.error,
                    side: BorderSide(color: colorScheme.error),
                  ),
                  onPressed: isBusy ? null : onDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete Image'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.valueKey,
  });

  final String label;
  final String value;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.labelMedium,
          ),
          Text(
            value,
            key: valueKey,
            style: theme.textTheme.bodyLarge,
          ),
        ],
      ),
    );
  }
}

class _WalletRecordDialog extends ConsumerStatefulWidget {
  const _WalletRecordDialog({
    required this.args,
    this.existing,
  });

  final WalletSectionArgs args;
  final WalletRecord? existing;

  @override
  ConsumerState<_WalletRecordDialog> createState() =>
      _WalletRecordDialogState();
}

class _WalletRecordDialogState extends ConsumerState<_WalletRecordDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _primaryController;
  late final TextEditingController _secondaryController;
  late final TextEditingController _tertiaryController;
  late final TextEditingController _notesController;

  bool _submitting = false;
  ApiError? _apiError;

  WalletSection get _section => widget.args.section;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final requiredKey = _section.requiredFieldKey ?? '';
    _primaryController = TextEditingController(
      text: existing?.stringDetail(requiredKey) ?? '',
    );
    switch (_section) {
      case WalletSection.allergies:
        _secondaryController = TextEditingController(
          text: existing?.stringDetail('reaction') ?? '',
        );
        _tertiaryController = TextEditingController();
        break;
      case WalletSection.appointments:
        _secondaryController = TextEditingController(
          text: existing?.stringDetail('doctor') ?? '',
        );
        _tertiaryController = TextEditingController(
          text: existing?.stringDetail('location') ?? '',
        );
        break;
      case WalletSection.healthHistory:
        _secondaryController = TextEditingController(
          text: existing?.stringDetail('date') ?? '',
        );
        _tertiaryController = TextEditingController();
        break;
      case WalletSection.emergencyProfile:
        _secondaryController = TextEditingController(
          text: existing?.stringDetail('blood_group') ?? '',
        );
        _tertiaryController = TextEditingController(
          text: existing?.stringDetail('doctor_contact') ?? '',
        );
        break;
      case WalletSection.myMedicines:
      case WalletSection.prescriptionImages:
        _secondaryController = TextEditingController();
        _tertiaryController = TextEditingController();
        break;
    }
    _notesController = TextEditingController(
      text: existing?.stringDetail('notes') ?? '',
    );
  }

  @override
  void dispose() {
    _primaryController.dispose();
    _secondaryController.dispose();
    _tertiaryController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildDetails() {
    final requiredKey = _section.requiredFieldKey!;
    final details = <String, dynamic>{
      requiredKey: _primaryController.text.trim(),
    };

    void putIfNonEmpty(String key, TextEditingController controller) {
      final value = controller.text.trim();
      if (value.isNotEmpty) {
        details[key] = value;
      }
    }

    switch (_section) {
      case WalletSection.allergies:
        putIfNonEmpty('reaction', _secondaryController);
        break;
      case WalletSection.appointments:
        putIfNonEmpty('doctor', _secondaryController);
        putIfNonEmpty('location', _tertiaryController);
        break;
      case WalletSection.healthHistory:
        putIfNonEmpty('date', _secondaryController);
        break;
      case WalletSection.emergencyProfile:
        putIfNonEmpty('blood_group', _secondaryController);
        putIfNonEmpty('doctor_contact', _tertiaryController);
        break;
      case WalletSection.myMedicines:
      case WalletSection.prescriptionImages:
        break;
    }
    putIfNonEmpty('notes', _notesController);
    return details;
  }

  Future<void> _submit() async {
    setState(() {
      _apiError = null;
    });
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _submitting = true;
    });

    final ok = await ref
        .read(walletSectionControllerProvider(widget.args).notifier)
        .saveRecord(
          recordId:
              _section.isEmergencyProfile ? null : widget.existing?.recordId,
          details: _buildDetails(),
        );

    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }

    setState(() {
      _submitting = false;
      _apiError = ref.read(walletSectionControllerProvider(widget.args)).error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final requiredKey = _section.requiredFieldKey!;
    final isEdit = widget.existing != null;

    return AlertDialog(
      key: const Key('wallet_record_dialog'),
      title: Text('${isEdit ? 'Edit' : 'Add'} ${_section.label}'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 440,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_apiError != null) ...<Widget>[
                  AuthFeedbackBanner(
                    key: const Key('wallet_dialog_error_banner'),
                    message: _apiError!.message,
                    kind: FeedbackBannerKind.error,
                    fieldErrors: _apiError!.fields,
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: Key('wallet_field_$requiredKey'),
                  controller: _primaryController,
                  maxLines: _section == WalletSection.healthHistory ? 3 : 1,
                  validator: (String? value) {
                    if ((value?.trim() ?? '').isEmpty) {
                      return '${_section.requiredFieldLabel} is required.';
                    }
                    return null;
                  },
                  decoration: InputDecoration(
                    labelText: '${_section.requiredFieldLabel} *',
                    helperText: _section == WalletSection.appointments
                        ? 'Example: 2026-12-10 10:30'
                        : null,
                  ),
                ),
                const SizedBox(height: 12),
                if (_section == WalletSection.allergies) ...<Widget>[
                  TextFormField(
                    key: const Key('wallet_field_reaction'),
                    controller: _secondaryController,
                    decoration: const InputDecoration(
                      labelText: 'Reaction (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                ] else if (_section == WalletSection.appointments) ...<Widget>[
                  TextFormField(
                    key: const Key('wallet_field_doctor'),
                    controller: _secondaryController,
                    decoration: const InputDecoration(
                      labelText: 'Doctor or clinic (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('wallet_field_location'),
                    controller: _tertiaryController,
                    decoration: const InputDecoration(
                      labelText: 'Location (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                ] else if (_section == WalletSection.healthHistory) ...<Widget>[
                  TextFormField(
                    key: const Key('wallet_field_date'),
                    controller: _secondaryController,
                    decoration: const InputDecoration(
                      labelText: 'Date (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                ] else if (_section == WalletSection.emergencyProfile) ...<Widget>[
                  TextFormField(
                    key: const Key('wallet_field_blood_group'),
                    controller: _secondaryController,
                    decoration: const InputDecoration(
                      labelText: 'Blood group (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('wallet_field_doctor_contact'),
                    controller: _tertiaryController,
                    decoration: const InputDecoration(
                      labelText: 'Doctor contact (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: const Key('wallet_field_notes'),
                  controller: _notesController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Notes (optional)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('wallet_dialog_cancel_button'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('wallet_dialog_save_button'),
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}
