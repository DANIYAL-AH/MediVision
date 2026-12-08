import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:medi_vision/app/router.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/caregivers/application/patient_profiles_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// Caregiver screen for UC-02: creating/managing passwordless patient profiles,
/// toggling features, deleting a created profile, and generating one-time pairing codes.
class PatientProfilesScreen extends ConsumerStatefulWidget {
  const PatientProfilesScreen({super.key});

  @override
  ConsumerState<PatientProfilesScreen> createState() =>
      _PatientProfilesScreenState();
}

class _PatientProfilesScreenState extends ConsumerState<PatientProfilesScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(
          ref.read(patientProfilesControllerProvider.notifier).loadProfiles(),
        );
      }
    });
  }

  Future<void> _openCreateDialog() async {
    ref.read(patientProfilesControllerProvider.notifier).clearFeedback();
    final created = await showDialog<PatientSummary>(
      context: context,
      builder: (BuildContext dialogContext) {
        return const _CreatePatientProfileDialog();
      },
    );
    if (created != null && mounted) {
      // Optional immediate prompt is avoided; user sees created profile and "Set up phone".
    }
  }

  Future<void> _openEditFeaturesDialog(PatientSummary profile) async {
    ref.read(patientProfilesControllerProvider.notifier).clearFeedback();
    await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _EditFeaturesDialog(profile: profile);
      },
    );
  }

  Future<void> _openEditProfileDialog(PatientSummary profile) async {
    ref.read(patientProfilesControllerProvider.notifier).clearFeedback();
    await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _EditPatientProfileDialog(profile: profile);
      },
    );
  }

  Future<void> _confirmAndDelete(PatientSummary profile) async {
    ref.read(patientProfilesControllerProvider.notifier).clearFeedback();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          key: const Key('delete_profile_confirm_dialog'),
          title: const Text('Delete Patient Profile?'),
          content: Text(
            'This permanently deletes ${profile.name}\'s profile, health wallet records, '
            'reminders, face backups, and paired phone sessions. '
            'Your caregiver account will not be deleted.',
          ),
          actions: <Widget>[
            TextButton(
              key: const Key('delete_profile_cancel_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('delete_profile_confirm_button'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete Profile'),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      await ref
          .read(patientProfilesControllerProvider.notifier)
          .deleteProfile(profile.patientId);
    }
  }

  Future<void> _generateAndShowPairingCode(PatientSummary profile) async {
    ref.read(patientProfilesControllerProvider.notifier).clearFeedback();
    final info = await ref
        .read(patientProfilesControllerProvider.notifier)
        .generatePairingCode(profile.patientId);
    if (info == null || !mounted) {
      return;
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return _PairingCodeDialog(
          patientName: profile.name,
          pairingCodeInfo: info,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profilesState = ref.watch(patientProfilesControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Patient Profiles'),
        actions: <Widget>[
          IconButton(
            key: const Key('patient_profiles_refresh_button'),
            tooltip: 'Refresh patient profiles',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: profilesState.isLoading
                ? null
                : () => ref
                    .read(patientProfilesControllerProvider.notifier)
                    .loadProfiles(),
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
                  if (profilesState.error != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('patient_profiles_error_banner'),
                      message: profilesState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: profilesState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ] else if (profilesState.confirmationMessage != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('patient_profiles_confirmation_banner'),
                      message: profilesState.confirmationMessage!,
                      kind: FeedbackBannerKind.success,
                    ),
                    const SizedBox(height: 16),
                  ],
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            'Manage Patient Profiles',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Create a profile for a patient who does not use an email or password, '
                            'choose which features are enabled, and generate a one-time pairing code to set up their phone.',
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            key: const Key('create_patient_profile_open_button'),
                            onPressed: profilesState.isSubmitting
                                ? null
                                : _openCreateDialog,
                            icon: const Icon(Icons.person_add_alt_1_outlined),
                            label: const Text('Create Patient Profile'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (profilesState.isLoading &&
                      profilesState.profiles.isEmpty) ...<Widget>[
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ] else if (profilesState.profiles.isEmpty) ...<Widget>[
                    Card(
                      key: const Key('patient_profiles_empty_card'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No caregiver-created patient profiles yet. Create one above to set up a patient phone.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ),
                  ] else ...<Widget>[
                    for (final profile in profilesState.profiles) ...<Widget>[
                      _PatientProfileCard(
                        profile: profile,
                        isBusy: profilesState.isSubmitting,
                        onSetUpPhone: () => _generateAndShowPairingCode(profile),
                        onEditFeatures: () => _openEditFeaturesDialog(profile),
                        onEditProfile: () => _openEditProfileDialog(profile),
                        onManageFaces: () => context.push(
                          AppRoutes.patientFacesPath(profile.patientId),
                        ),
                        onDeleteProfile: () => _confirmAndDelete(profile),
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

class _PatientProfileCard extends StatelessWidget {
  const _PatientProfileCard({
    required this.profile,
    required this.isBusy,
    required this.onSetUpPhone,
    required this.onEditFeatures,
    required this.onEditProfile,
    required this.onManageFaces,
    required this.onDeleteProfile,
  });

  final PatientSummary profile;
  final bool isBusy;
  final VoidCallback onSetUpPhone;
  final VoidCallback onEditFeatures;
  final VoidCallback onEditProfile;
  final VoidCallback onManageFaces;
  final VoidCallback onDeleteProfile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final enabled = profile.enabledFeatures;

    return Card(
      key: Key('patient_profile_card_${profile.patientId}'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              profile.name,
              style: theme.textTheme.titleLarge,
            ),
            if (profile.dateOfBirth != null &&
                profile.dateOfBirth!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Date of birth: ${profile.dateOfBirth}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            const SizedBox(height: 4),
            Text(
              'Time zone: ${profile.timezone}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Text(
              'Enabled features',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            if (enabled.isEmpty)
              Text(
                'No features enabled',
                style: theme.textTheme.bodyMedium,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: enabled
                    .map(
                      (AppFeature feature) => Chip(
                        key: Key(
                          'profile_feature_chip_${profile.patientId}_${feature.apiValue}',
                        ),
                        label: Text(feature.label),
                      ),
                    )
                    .toList(growable: false),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: Key('setup_phone_button_${profile.patientId}'),
              onPressed: isBusy ? null : onSetUpPhone,
              icon: const Icon(Icons.qr_code_2),
              label: const Text('Set up phone'),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: Key('edit_features_button_${profile.patientId}'),
                  onPressed: isBusy ? null : onEditFeatures,
                  icon: const Icon(Icons.tune),
                  label: const Text('Features'),
                ),
                OutlinedButton.icon(
                  key: Key('edit_profile_button_${profile.patientId}'),
                  onPressed: isBusy ? null : onEditProfile,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit Profile'),
                ),
                OutlinedButton.icon(
                  key: Key('manage_faces_button_${profile.patientId}'),
                  onPressed: isBusy ? null : onManageFaces,
                  icon: const Icon(Icons.face_outlined),
                  label: const Text('Faces'),
                ),
                OutlinedButton.icon(
                  key: Key('delete_profile_button_${profile.patientId}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colorScheme.error,
                    side: BorderSide(color: colorScheme.error),
                  ),
                  onPressed: isBusy ? null : onDeleteProfile,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CreatePatientProfileDialog extends ConsumerStatefulWidget {
  const _CreatePatientProfileDialog();

  @override
  ConsumerState<_CreatePatientProfileDialog> createState() =>
      _CreatePatientProfileDialogState();
}

class _CreatePatientProfileDialogState
    extends ConsumerState<_CreatePatientProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final Map<AppFeature, bool> _selectedFeatures = <AppFeature, bool>{
    AppFeature.personalHealthWallet: true,
    AppFeature.medicineReminders: true,
    AppFeature.faceRecognition: false,
  };
  String? _dateOfBirth;
  bool _submitting = false;
  ApiError? _apiError;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickDob() async {
    final now = DateTime.now();
    final initial = _dateOfBirth != null
        ? (DateTime.tryParse(_dateOfBirth!) ?? DateTime(1955, 1, 1))
        : DateTime(1955, 1, 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(now) ? now : initial,
      firstDate: DateTime(1900, 1, 1),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() {
        _dateOfBirth = _formatIsoDate(picked);
      });
    }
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

    final chosenFeatures = AppFeature.values
        .where((AppFeature f) => _selectedFeatures[f] == true)
        .toList(growable: false);

    final created = await ref
        .read(patientProfilesControllerProvider.notifier)
        .createProfile(
          name: _nameController.text,
          dateOfBirth: _dateOfBirth,
          features: chosenFeatures,
        );

    if (!mounted) {
      return;
    }
    if (created != null) {
      Navigator.of(context).pop(created);
      return;
    }

    setState(() {
      _submitting = false;
      _apiError = ref.read(patientProfilesControllerProvider).error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      key: const Key('create_profile_dialog'),
      title: const Text('Create Patient Profile'),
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
                    key: const Key('create_profile_error_banner'),
                    message: _apiError!.message,
                    kind: FeedbackBannerKind.error,
                    fieldErrors: _apiError!.fields,
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: const Key('create_profile_name_field'),
                  controller: _nameController,
                  textCapitalization: TextCapitalization.words,
                  validator: (String? value) =>
                      AuthFormValidators.validateName(value),
                  decoration: const InputDecoration(
                    labelText: 'Patient full name',
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Date of birth (optional)',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  _dateOfBirth ?? 'Not set',
                  key: const Key('create_profile_dob_value'),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    OutlinedButton.icon(
                      key: const Key('create_profile_dob_button'),
                      onPressed: _submitting ? null : _pickDob,
                      icon: const Icon(Icons.calendar_today),
                      label: const Text('Choose Date'),
                    ),
                    if (_dateOfBirth != null)
                      TextButton(
                        key: const Key('create_profile_dob_clear_button'),
                        onPressed: _submitting
                            ? null
                            : () {
                                setState(() {
                                  _dateOfBirth = null;
                                });
                              },
                        child: const Text('Clear'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Features on patient phone',
                  style: theme.textTheme.titleMedium,
                ),
                for (final feature in AppFeature.values)
                  SwitchListTile(
                    key: Key('create_profile_feature_${feature.apiValue}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(feature.label),
                    value: _selectedFeatures[feature] ?? false,
                    onChanged: _submitting
                        ? null
                        : (bool enabled) {
                            setState(() {
                              _selectedFeatures[feature] = enabled;
                            });
                          },
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('create_profile_cancel_button'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('create_profile_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Create Profile'),
        ),
      ],
    );
  }
}

class _EditFeaturesDialog extends ConsumerStatefulWidget {
  const _EditFeaturesDialog({required this.profile});

  final PatientSummary profile;

  @override
  ConsumerState<_EditFeaturesDialog> createState() =>
      _EditFeaturesDialogState();
}

class _EditFeaturesDialogState extends ConsumerState<_EditFeaturesDialog> {
  late final Map<AppFeature, bool> _selected;
  bool _submitting = false;
  ApiError? _apiError;

  @override
  void initState() {
    super.initState();
    _selected = <AppFeature, bool>{
      for (final feature in AppFeature.values)
        feature: widget.profile.features?[feature.apiValue] ?? false,
    };
  }

  Future<void> _save() async {
    setState(() {
      _submitting = true;
      _apiError = null;
    });
    final chosen = AppFeature.values
        .where((AppFeature f) => _selected[f] == true)
        .toList(growable: false);
    final ok = await ref
        .read(patientProfilesControllerProvider.notifier)
        .updateFeatures(
          patientId: widget.profile.patientId,
          features: chosen,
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
      _apiError = ref.read(patientProfilesControllerProvider).error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('edit_features_dialog'),
      title: Text('Features for ${widget.profile.name}'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_apiError != null) ...<Widget>[
                AuthFeedbackBanner(
                  message: _apiError!.message,
                  kind: FeedbackBannerKind.error,
                  fieldErrors: _apiError!.fields,
                ),
                const SizedBox(height: 12),
              ],
              for (final feature in AppFeature.values)
                SwitchListTile(
                  key: Key('edit_feature_${feature.apiValue}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(feature.label),
                  value: _selected[feature] ?? false,
                  onChanged: _submitting
                      ? null
                      : (bool enabled) {
                          setState(() {
                            _selected[feature] = enabled;
                          });
                        },
                ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('edit_features_cancel_button'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('edit_features_save_button'),
          onPressed: _submitting ? null : _save,
          child: _submitting
              ? const SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save Features'),
        ),
      ],
    );
  }
}

class _EditPatientProfileDialog extends ConsumerStatefulWidget {
  const _EditPatientProfileDialog({required this.profile});

  final PatientSummary profile;

  @override
  ConsumerState<_EditPatientProfileDialog> createState() =>
      _EditPatientProfileDialogState();
}

class _EditPatientProfileDialogState
    extends ConsumerState<_EditPatientProfileDialog> {
  static const List<String> _suggestedTimezones = <String>[
    'Asia/Karachi',
    'UTC',
    'Europe/London',
    'America/New_York',
  ];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _timezoneController;
  String? _dateOfBirth;
  bool _submitting = false;
  ApiError? _apiError;
  Map<String, String> _fieldErrors = const <String, String>{};

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.profile.name);
    _timezoneController = TextEditingController(text: widget.profile.timezone);
    _dateOfBirth = widget.profile.dateOfBirth;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _timezoneController.dispose();
    super.dispose();
  }

  Future<void> _pickDob() async {
    final now = DateTime.now();
    final initial = _dateOfBirth != null
        ? (DateTime.tryParse(_dateOfBirth!) ?? DateTime(1955, 1, 1))
        : DateTime(1955, 1, 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(now) ? now : initial,
      firstDate: DateTime(1900, 1, 1),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() {
        _dateOfBirth = _formatIsoDate(picked);
      });
    }
  }

  Future<void> _save() async {
    setState(() {
      _apiError = null;
      _fieldErrors = const <String, String>{};
    });
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _submitting = true;
    });

    final ok = await ref
        .read(patientProfilesControllerProvider.notifier)
        .updateCreatedProfile(
          patientId: widget.profile.patientId,
          name: _nameController.text,
          dateOfBirth: _dateOfBirth,
          timezone: _timezoneController.text,
        );

    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }

    final error = ref.read(patientProfilesControllerProvider).error;
    final mapped = error != null
        ? AuthFormValidators.extractFieldErrors(error)
        : <String, String>{};
    if (error != null &&
        error.code == 'invalid_timezone' &&
        !mapped.containsKey('timezone')) {
      mapped['timezone'] = error.message;
    }
    setState(() {
      _submitting = false;
      _apiError = error;
      _fieldErrors = mapped;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      key: const Key('edit_profile_dialog'),
      title: const Text('Edit Patient Profile'),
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
                    key: const Key('edit_profile_error_banner'),
                    message: _apiError!.message,
                    kind: FeedbackBannerKind.error,
                    fieldErrors: _apiError!.fields,
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: const Key('edit_profile_name_field'),
                  controller: _nameController,
                  textCapitalization: TextCapitalization.words,
                  validator: (String? value) => AuthFormValidators.validateName(
                    value,
                    serverError: _fieldErrors['name'],
                  ),
                  decoration: InputDecoration(
                    labelText: 'Full name',
                    errorText: _fieldErrors['name'],
                    errorMaxLines: 3,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Date of birth',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  _dateOfBirth ?? 'Not set',
                  key: const Key('edit_profile_dob_value'),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('edit_profile_dob_button'),
                  onPressed: _submitting ? null : _pickDob,
                  icon: const Icon(Icons.calendar_today),
                  label: const Text('Choose Date of Birth'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('edit_profile_timezone_field'),
                  controller: _timezoneController,
                  autocorrect: false,
                  validator: (String? value) {
                    final trimmed = value?.trim() ?? '';
                    if (trimmed.isEmpty) {
                      return 'Please enter a time zone.';
                    }
                    return _fieldErrors['timezone'];
                  },
                  decoration: InputDecoration(
                    labelText: 'Time zone (IANA)',
                    errorText: _fieldErrors['timezone'],
                    errorMaxLines: 3,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _suggestedTimezones
                      .map(
                        (String tz) => ActionChip(
                          label: Text(tz),
                          onPressed: _submitting
                              ? null
                              : () {
                                  _timezoneController.text = tz;
                                  setState(() {
                                    _fieldErrors =
                                        Map<String, String>.from(_fieldErrors)
                                          ..remove('timezone');
                                  });
                                },
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('edit_profile_cancel_button'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('edit_profile_save_button'),
          onPressed: _submitting ? null : _save,
          child: _submitting
              ? const SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save Changes'),
        ),
      ],
    );
  }
}

class _PairingCodeDialog extends StatelessWidget {
  const _PairingCodeDialog({
    required this.patientName,
    required this.pairingCodeInfo,
  });

  final String patientName;
  final PairingCodeInfo pairingCodeInfo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parsedExpiry = DateTime.tryParse(pairingCodeInfo.expiresAt)?.toLocal();
    final expiryText = parsedExpiry != null
        ? '${parsedExpiry.year}-${parsedExpiry.month.toString().padLeft(2, '0')}-${parsedExpiry.day.toString().padLeft(2, '0')} '
            '${parsedExpiry.hour.toString().padLeft(2, '0')}:${parsedExpiry.minute.toString().padLeft(2, '0')}'
        : pairingCodeInfo.expiresAt;

    return Dialog(
      key: const Key('pairing_code_dialog'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Set Up $patientName\'s Phone',
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        'Scan this QR code or enter the pairing code on the patient\'s phone.',
                        style: theme.textTheme.bodyMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: theme.colorScheme.outline),
                        ),
                        child: SizedBox(
                          width: 200,
                          height: 200,
                          child: QrImageView(
                            key: const Key('pairing_code_qr'),
                            data: pairingCodeInfo.code,
                            version: QrVersions.auto,
                            size: 200,
                            backgroundColor: Colors.white,
                            semanticsLabel: 'Pairing QR code',
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SelectableText(
                        pairingCodeInfo.code,
                        key: const Key('pairing_code_text'),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontFamily: 'monospace',
                          letterSpacing: 3,
                          fontWeight: FontWeight.w700,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'This code is shown once and lasts 10 minutes '
                        '(expires $expiryText). Characters omit 0, O, 1, and I.',
                        key: const Key('pairing_code_notice'),
                        style: theme.textTheme.bodyMedium,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  key: const Key('pairing_code_close_button'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatIsoDate(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}
