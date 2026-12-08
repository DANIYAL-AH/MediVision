import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/faces/application/faces_controller.dart';
import 'package:medi_vision/features/faces/data/face_camera_picker.dart';
import 'package:medi_vision/features/faces/domain/face_models.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';

/// Consent-first UC-13 enrolment flow (`POST /enrolments` -> `POST /enrolments/{id}/face`).
///
/// The camera is NEVER opened until the familiar person explicitly agrees and
/// `POST /enrolments` succeeds (`FR-33`, `SEC-06`). Photos are never kept after upload.
class FaceEnrolScreen extends ConsumerStatefulWidget {
  const FaceEnrolScreen({this.patientId, super.key});

  final String? patientId;

  @override
  ConsumerState<FaceEnrolScreen> createState() => _FaceEnrolScreenState();
}

class _FaceEnrolScreenState extends ConsumerState<FaceEnrolScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _relationshipController = TextEditingController();
  final _consentedByController = TextEditingController();

  bool _consentGiven = false;
  bool _isSubmitting = false;
  FaceEnrolment? _createdEnrolment;
  ApiError? _apiError;
  String? _permissionError;

  @override
  void dispose() {
    _nameController.dispose();
    _relationshipController.dispose();
    _consentedByController.dispose();
    super.dispose();
  }

  Future<void> _submitConsent() async {
    setState(() {
      _apiError = null;
      _permissionError = null;
    });
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final created = await ref
          .read(facesControllerProvider(widget.patientId).notifier)
          .createEnrolment(
            name: _nameController.text,
            relationshipOrRole: _relationshipController.text,
            consentGiven: _consentGiven,
            consentedBy: _consentedByController.text,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _createdEnrolment = created;
        _isSubmitting = false;
      });
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _apiError = error;
        _isSubmitting = false;
      });
    }
  }

  Future<void> _captureAndUploadFace() async {
    final enrolment = _createdEnrolment;
    if (enrolment == null) {
      return;
    }

    setState(() {
      _apiError = null;
      _permissionError = null;
    });

    PickedImageData? picked;
    try {
      picked = await ref.read(faceCameraPickerProvider).captureFacePhoto();
    } on ImagePickPermissionException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _permissionError = error.message;
      });
      return;
    }

    if (picked == null || !mounted) {
      return;
    }

    Uint8List? uploadBytes = picked.bytes;
    final uploadName = picked.filename;
    picked = null;

    setState(() {
      _isSubmitting = true;
    });

    try {
      await ref
          .read(facesControllerProvider(widget.patientId).notifier)
          .uploadFacePhoto(
            enrolment: enrolment,
            bytes: uploadBytes,
            filename: uploadName,
          );
      uploadBytes = null;
      if (mounted) {
        context.pop();
      }
    } on ApiError catch (error) {
      uploadBytes = null;
      if (!mounted) {
        return;
      }
      setState(() {
        _apiError = error;
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enrolment = _createdEnrolment;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add Familiar Person'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (_apiError != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('face_enrol_error_banner'),
                      message: _apiError!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: _apiError!.fields,
                    ),
                    const SizedBox(height: 16),
                  ] else if (_permissionError != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('face_enrol_permission_banner'),
                      message: _permissionError!,
                      kind: FeedbackBannerKind.error,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (enrolment == null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                'Step 1: Details & Consent',
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                key: const Key('face_enrol_name_field'),
                                controller: _nameController,
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(
                                  labelText: 'Person\'s name',
                                ),
                                validator: (String? value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Please enter the person\'s name.';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                key: const Key('face_enrol_relationship_field'),
                                controller: _relationshipController,
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(
                                  labelText: 'Relationship or role',
                                  hintText: 'e.g., Son, Daughter, Caregiver',
                                ),
                                validator: (String? value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Please enter their relationship or role.';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                key: const Key('face_enrol_consented_by_field'),
                                controller: _consentedByController,
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(
                                  labelText: 'Consented by (optional)',
                                  hintText: 'Defaults to person\'s name',
                                ),
                              ),
                              const SizedBox(height: 18),
                              Container(
                                key: const Key('face_enrol_consent_notice'),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: theme.colorScheme.outline,
                                  ),
                                ),
                                child: Text(
                                  'Consent notice: We will take one photo to create '
                                  'a private face signature so this phone can help '
                                  'recognise familiar people. The photo is deleted '
                                  'right after the signature is created, is never '
                                  'used to sign in, and can be removed at any time.',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              const SizedBox(height: 10),
                              CheckboxListTile(
                                key: const Key('face_enrol_consent_checkbox'),
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                value: _consentGiven,
                                onChanged: _isSubmitting
                                    ? null
                                    : (bool? checked) {
                                        setState(() {
                                          _consentGiven = checked ?? false;
                                        });
                                      },
                                title: const Text('I agree'),
                                subtitle: const Text(
                                  'The person agrees before any camera opens.',
                                ),
                              ),
                              const SizedBox(height: 16),
                              FilledButton(
                                key: const Key(
                                  'face_enrol_consent_submit_button',
                                ),
                                onPressed:
                                    _isSubmitting ? null : _submitConsent,
                                child: _isSubmitting
                                    ? const SizedBox(
                                        height: 22,
                                        width: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                        ),
                                      )
                                    : const Text('Continue to Camera'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    Card(
                      key: const Key('face_enrol_camera_step_card'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              'Step 2: Take Face Photo',
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Consent recorded for ${enrolment.name} '
                              '(${enrolment.relationshipOrRole}). Take a clear '
                              'front-facing photo in good light. The photo is '
                              'not kept after creating the signature.',
                              style: theme.textTheme.bodyLarge,
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              key: const Key('face_enrol_take_photo_button'),
                              onPressed: _isSubmitting
                                  ? null
                                  : _captureAndUploadFace,
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: _isSubmitting
                                  ? const Text('Uploading...')
                                  : const Text('Take Face Photo'),
                            ),
                          ],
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
