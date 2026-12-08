import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/medicines/data/medicines_repository.dart';
import 'package:medi_vision/features/medicines/domain/ocr_models.dart';
import 'package:medi_vision/features/medicines/presentation/widgets/medicine_form_fields.dart';
import 'package:medi_vision/features/medicines/presentation/widgets/medicine_status_badge.dart';
import 'package:medi_vision/features/wallet/application/wallet_section_controller.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// UC-07 review and editing screen for OCR-extracted or existing medicines.
class MedicineReviewScreen extends ConsumerStatefulWidget {
  const MedicineReviewScreen({
    required this.medicineId,
    this.patientId,
    this.initialArgs,
    super.key,
  });

  final String medicineId;
  final String? patientId;
  final MedicineReviewRouteArgs? initialArgs;

  @override
  ConsumerState<MedicineReviewScreen> createState() =>
      _MedicineReviewScreenState();
}

class _MedicineReviewScreenState extends ConsumerState<MedicineReviewScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _strengthController = TextEditingController();
  final _instructionsController = TextEditingController();

  WalletMedicine? _medicine;
  List<String> _ocrLines = const <String>[];
  String? _ocrMessage;
  int? _processingMs;

  bool _loading = false;
  bool _submitting = false;
  ApiError? _error;
  String? _successMessage;

  WalletSectionArgs get _walletArgs => WalletSectionArgs(
        target: widget.patientId == null
            ? const WalletTarget.own()
            : WalletTarget.forPatient(widget.patientId!),
        section: WalletSection.myMedicines,
      );

  @override
  void initState() {
    super.initState();
    final args = widget.initialArgs;
    if (args != null) {
      _ocrLines = args.ocrLines;
      _ocrMessage = args.ocrMessage;
      _processingMs = args.processingMs;
      if (args.medicine != null) {
        _applyMedicine(args.medicine!);
        return;
      }
    }
    Future<void>.microtask(_loadMedicine);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _strengthController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  void _applyMedicine(WalletMedicine medicine) {
    _medicine = medicine;
    _nameController.text = medicine.name;
    _strengthController.text = medicine.strength ?? '';
    _instructionsController.text = medicine.instructions ?? '';
  }

  Future<void> _loadMedicine() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final loaded = await ref
          .read(medicinesRepositoryProvider)
          .getMedicine(widget.medicineId);
      if (!mounted) {
        return;
      }
      setState(() {
        _applyMedicine(loaded);
        _loading = false;
      });
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  static String _norm(String? value) => value?.trim() ?? '';

  bool _hasUnsavedEdits(WalletMedicine medicine) {
    return _norm(_nameController.text) != _norm(medicine.name) ||
        _norm(_strengthController.text) != _norm(medicine.strength) ||
        _norm(_instructionsController.text) != _norm(medicine.instructions);
  }

  Future<void> _saveChanges() async {
    final current = _medicine;
    if (current == null) {
      return;
    }

    setState(() {
      _error = null;
      _successMessage = null;
    });

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final wasConfirmed = current.status == 'Confirmed';
    setState(() {
      _submitting = true;
    });

    try {
      final updated = await ref.read(medicinesRepositoryProvider).updateMedicine(
            medicineId: current.medicineId,
            name: _nameController.text.trim(),
            strength: _strengthController.text,
            instructions: _instructionsController.text,
          );

      if (!mounted) {
        return;
      }

      final message = wasConfirmed
          ? 'Changes saved. Status returned to Unreviewed and reminders paused. Tap Confirm when ready.'
          : 'Changes saved. Review details and tap Confirm when ready.';

      ref.read(walletSectionControllerProvider(_walletArgs).notifier).upsertMedicine(
            updated,
            confirmationMessage: message,
          );

      setState(() {
        _applyMedicine(updated);
        _submitting = false;
        _successMessage = message;
      });
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _error = error;
      });
    }
  }

  Future<void> _confirmMedicine() async {
    final current = _medicine;
    if (current == null) {
      return;
    }

    setState(() {
      _error = null;
      _successMessage = null;
    });

    if (!(_formKey.currentState?.validate() ?? false) ||
        _nameController.text.trim().isEmpty) {
      return;
    }

    setState(() {
      _submitting = true;
    });

    final repo = ref.read(medicinesRepositoryProvider);

    try {
      var latest = current;
      if (_hasUnsavedEdits(current)) {
        latest = await repo.updateMedicine(
          medicineId: current.medicineId,
          name: _nameController.text.trim(),
          strength: _strengthController.text,
          instructions: _instructionsController.text,
        );
      }

      final confirmed = await repo.confirmMedicine(latest.medicineId);
      if (!mounted) {
        return;
      }

      const message = 'Medicine confirmed.';
      ref.read(walletSectionControllerProvider(_walletArgs).notifier).upsertMedicine(
            confirmed,
            confirmationMessage: '${confirmed.name} confirmed.',
          );

      setState(() {
        _applyMedicine(confirmed);
        _submitting = false;
        _successMessage = message;
      });
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _error = error;
      });
    }
  }

  void _openManualEntry() {
    final path = widget.patientId == null
        ? AppRoutes.ownManualMedicinePath()
        : AppRoutes.patientManualMedicinePath(widget.patientId!);
    unawaited(context.push(path));
  }

  void _openSchedule(WalletMedicine medicine) {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final med = _medicine;
    final isConfirmed = med?.status == 'Confirmed';
    final canSchedule = isConfirmed &&
        (widget.patientId != null ||
            (ref.watch(
                  authControllerProvider.select(
                    (s) => s.user?.isFeatureEnabled(AppFeature.medicineReminders),
                  ),
                ) ??
                false));
    final isNetworkError =
        _error?.code == 'network_error' || _error?.code == 'timeout';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Review Medicine'),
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
                  if (_error != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('medicine_review_error_banner'),
                      message: _error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: _error!.fields,
                    ),
                    if (isNetworkError) ...<Widget>[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const Key('medicine_review_manual_fallback_button'),
                        onPressed: _openManualEntry,
                        icon: const Icon(Icons.edit_note_outlined),
                        label: const Text('Enter manually'),
                      ),
                    ],
                    const SizedBox(height: 16),
                  ] else if (_successMessage != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('medicine_review_success_banner'),
                      message: _successMessage!,
                      kind: FeedbackBannerKind.success,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_loading && med == null) ...<Widget>[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (med == null) ...<Widget>[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              'Unable to load this medicine.',
                              style: theme.textTheme.bodyLarge,
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _loadMedicine,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else ...<Widget>[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              'Source: ${med.source}',
                              style: theme.textTheme.titleMedium,
                            ),
                            MedicineStatusBadge(
                              status: med.status,
                              badgeKey: const Key('medicine_review_status_badge'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_ocrMessage != null &&
                        _ocrMessage!.trim().isNotEmpty &&
                        !isConfirmed) ...<Widget>[
                      AuthFeedbackBanner(
                        key: const Key('medicine_review_ocr_message_banner'),
                        message: _ocrMessage!,
                        kind: FeedbackBannerKind.info,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (isConfirmed) ...<Widget>[
                      const AuthFeedbackBanner(
                        key: Key('medicine_confirmed_edit_notice'),
                        message:
                            'Editing a Confirmed medicine returns it to Unreviewed and pauses reminders until you confirm it again.',
                        kind: FeedbackBannerKind.info,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_ocrLines.isNotEmpty) ...<Widget>[
                      Card(
                        key: const Key('ocr_lines_card'),
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                'Prescription Text (OCR)',
                                style: theme.textTheme.titleMedium,
                              ),
                              if (_processingMs != null) ...<Widget>[
                                const SizedBox(height: 4),
                                Text(
                                  'Read in $_processingMs ms',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                              const SizedBox(height: 10),
                              for (final line in _ocrLines)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    line,
                                    style: theme.textTheme.bodyLarge,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                'Medicine Details',
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Check the text against the prescription label before confirming.',
                                style: theme.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 16),
                              MedicineFormFields(
                                nameController: _nameController,
                                strengthController: _strengthController,
                                instructionsController: _instructionsController,
                                nameFieldKey:
                                    const Key('medicine_review_name_field'),
                                strengthFieldKey:
                                    const Key('medicine_review_strength_field'),
                                instructionsFieldKey: const Key(
                                  'medicine_review_instructions_field',
                                ),
                                enabled: !_submitting,
                              ),
                              const SizedBox(height: 20),
                              if (!isConfirmed) ...<Widget>[
                                FilledButton.icon(
                                  key: const Key('medicine_confirm_button'),
                                  onPressed:
                                      _submitting ? null : _confirmMedicine,
                                  icon: _submitting
                                      ? const SizedBox(
                                          height: 20,
                                          width: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.check_circle_outline),
                                  label: const Text('Confirm'),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  key: const Key('medicine_save_changes_button'),
                                  onPressed: _submitting ? null : _saveChanges,
                                  icon: const Icon(Icons.save_outlined),
                                  label: const Text('Save Changes'),
                                ),
                              ] else ...<Widget>[
                                FilledButton.icon(
                                  key: const Key('medicine_save_changes_button'),
                                  onPressed: _submitting ? null : _saveChanges,
                                  icon: _submitting
                                      ? const SizedBox(
                                          height: 20,
                                          width: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.save_outlined),
                                  label: const Text('Save Changes'),
                                ),
                                if (canSchedule) ...<Widget>[
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    key: const Key(
                                      'medicine_review_schedule_button',
                                    ),
                                    onPressed: _submitting
                                        ? null
                                        : () => _openSchedule(med),
                                    icon: const Icon(Icons.alarm_add_outlined),
                                    label: Text(
                                      med.schedule == null
                                          ? 'Set Schedule'
                                          : 'Edit Schedule',
                                    ),
                                  ),
                                ],
                              ],
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                key: const Key('medicine_back_button'),
                                onPressed: _submitting
                                    ? null
                                    : () => Navigator.of(context).pop(),
                                icon: const Icon(Icons.arrow_back),
                                label: const Text('Back to My Medicines'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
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
