import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/medicines/data/medicines_repository.dart';
import 'package:medi_vision/features/medicines/presentation/widgets/medicine_form_fields.dart';
import 'package:medi_vision/features/wallet/application/wallet_section_controller.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// UC-08 manual medicine entry screen (`POST /medicines`).
///
/// Manual entries are saved with `source: Manual` and `status: Confirmed`.
class ManualMedicineScreen extends ConsumerStatefulWidget {
  const ManualMedicineScreen({
    this.patientId,
    this.initialMessage,
    super.key,
  });

  final String? patientId;
  final String? initialMessage;

  @override
  ConsumerState<ManualMedicineScreen> createState() =>
      _ManualMedicineScreenState();
}

class _ManualMedicineScreenState extends ConsumerState<ManualMedicineScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _strengthController = TextEditingController();
  final _instructionsController = TextEditingController();

  bool _submitting = false;
  ApiError? _error;

  WalletSectionArgs get _walletArgs => WalletSectionArgs(
        target: widget.patientId == null
            ? const WalletTarget.own()
            : WalletTarget.forPatient(widget.patientId!),
        section: WalletSection.myMedicines,
      );

  @override
  void dispose() {
    _nameController.dispose();
    _strengthController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _error = null;
    });

    if (!(_formKey.currentState?.validate() ?? false) ||
        _nameController.text.trim().isEmpty) {
      return;
    }

    setState(() {
      _submitting = true;
    });

    try {
      final created =
          await ref.read(medicinesRepositoryProvider).addMedicineManually(
                name: _nameController.text.trim(),
                strength: _strengthController.text,
                instructions: _instructionsController.text,
                patientId: widget.patientId,
              );

      if (!mounted) {
        return;
      }

      ref
          .read(walletSectionControllerProvider(_walletArgs).notifier)
          .upsertMedicine(
            created,
            confirmationMessage: '${created.name} added.',
          );

      Navigator.of(context).pop(true);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final infoMessage = widget.initialMessage?.trim();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Enter Medicine Manually'),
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
                      key: const Key('manual_medicine_error_banner'),
                      message: _error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: _error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (infoMessage != null && infoMessage.isNotEmpty) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('manual_medicine_info_banner'),
                      message: infoMessage,
                      kind: FeedbackBannerKind.info,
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
                              'Manual entries are saved as Confirmed.',
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 16),
                            MedicineFormFields(
                              nameController: _nameController,
                              strengthController: _strengthController,
                              instructionsController: _instructionsController,
                              nameFieldKey:
                                  const Key('manual_medicine_name_field'),
                              strengthFieldKey:
                                  const Key('manual_medicine_strength_field'),
                              instructionsFieldKey: const Key(
                                'manual_medicine_instructions_field',
                              ),
                              enabled: !_submitting,
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              key: const Key('manual_medicine_save_button'),
                              onPressed: _submitting ? null : _submit,
                              icon: _submitting
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.check),
                              label: const Text('Save Medicine'),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              key: const Key('manual_medicine_cancel_button'),
                              onPressed: _submitting
                                  ? null
                                  : () => Navigator.of(context).pop(false),
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('Cancel'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
