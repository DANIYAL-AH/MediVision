import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/deletion/presentation/widgets/account_deletion_section.dart';

/// Accessible Settings screen available to every role (`UC-03`).
///
/// - Patient-managed patients can edit `name`, `date_of_birth`, and `timezone`.
/// - Caregivers and passwordless paired phones do not see profile editing.
/// - Every signed-in user can adjust `text_size` (100–200%) and `high_contrast`,
///   applied immediately on screen, saved locally, and synced via `PUT /display-settings`.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  static const List<String> _suggestedTimezones = <String>[
    'Asia/Karachi',
    'UTC',
    'Europe/London',
    'America/New_York',
  ];

  final _profileFormKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _timezoneController;

  String? _dateOfBirth;
  bool _savingProfile = false;
  ApiError? _profileError;
  String? _profileSuccessMessage;
  Map<String, String> _profileFieldErrors = const <String, String>{};

  bool _savingDisplay = false;
  ApiError? _displayError;
  String? _displaySuccessMessage;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authControllerProvider).user;
    _nameController = TextEditingController(text: user?.name ?? '');
    _timezoneController = TextEditingController(
      text: user?.timezone ?? AppConfig.defaultTimezone,
    );
    _dateOfBirth = user?.dateOfBirth;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _timezoneController.dispose();
    super.dispose();
  }

  Future<void> _pickDateOfBirth() async {
    final now = DateTime.now();
    final parsedInitial = _parseIsoDate(_dateOfBirth);
    final initialDate = parsedInitial ?? DateTime(1955, 1, 1);

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate.isAfter(now) ? now : initialDate,
      firstDate: DateTime(1900, 1, 1),
      lastDate: now,
    );

    if (picked != null && mounted) {
      setState(() {
        _dateOfBirth = _formatIsoDate(picked);
        _profileError = null;
        _profileSuccessMessage = null;
      });
    }
  }

  Future<void> _saveProfile() async {
    setState(() {
      _profileError = null;
      _profileSuccessMessage = null;
      _profileFieldErrors = const <String, String>{};
    });

    if (!(_profileFormKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _savingProfile = true;
    });

    try {
      final updated = await ref.read(authControllerProvider.notifier).updateProfile(
            name: _nameController.text,
            dateOfBirth: _dateOfBirth,
            timezone: _timezoneController.text,
          );
      if (!mounted) {
        return;
      }
      _nameController.text = updated.name;
      _timezoneController.text = updated.timezone;
      setState(() {
        _dateOfBirth = updated.dateOfBirth;
        _profileSuccessMessage = 'Profile updated.';
      });
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      final mappedFields = AuthFormValidators.extractFieldErrors(error);
      if (error.code == 'invalid_timezone' &&
          !mappedFields.containsKey('timezone')) {
        mappedFields['timezone'] = error.message;
      }
      setState(() {
        _profileError = error;
        _profileFieldErrors = mappedFields;
      });
    } finally {
      if (mounted) {
        setState(() {
          _savingProfile = false;
        });
      }
    }
  }

  Future<void> _saveDisplaySettings({
    required int textSize,
    required bool highContrast,
  }) async {
    setState(() {
      _displayError = null;
      _displaySuccessMessage = null;
      _savingDisplay = true;
    });

    try {
      await ref.read(authControllerProvider.notifier).saveDisplaySettings(
            textSize: textSize,
            highContrast: highContrast,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _displaySuccessMessage = 'Display settings saved.';
      });
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _displayError = error;
      });
    } finally {
      if (mounted) {
        setState(() {
          _savingDisplay = false;
        });
      }
    }
  }

  void _clearProfileFieldError(String field) {
    if (!_profileFieldErrors.containsKey(field)) {
      return;
    }
    setState(() {
      _profileFieldErrors = Map<String, String>.from(_profileFieldErrors)
        ..remove(field);
    });
  }

  static DateTime? _parseIsoDate(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw);
  }

  static String _formatIsoDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final authState = ref.watch(authControllerProvider);
    final user = authState.user;
    final displaySettings = ref.watch(displaySettingsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          key: const Key('settings_scroll_view'),
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (user != null) ...<Widget>[
                    _AccountSummaryCard(user: user),
                    const SizedBox(height: 16),
                  ],
                  if (user != null && user.canEditOwnProfile) ...<Widget>[
                    Card(
                      key: const Key('settings_profile_section'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Form(
                          key: _profileFormKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                'My Profile',
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Update your name, date of birth, and time zone.',
                                style: theme.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 16),
                              if (_profileError != null) ...<Widget>[
                                AuthFeedbackBanner(
                                  key: const Key('settings_profile_error_banner'),
                                  message: _profileError!.message,
                                  kind: FeedbackBannerKind.error,
                                  fieldErrors: _profileError!.fields,
                                ),
                                const SizedBox(height: 16),
                              ] else if (_profileSuccessMessage != null) ...<Widget>[
                                AuthFeedbackBanner(
                                  key: const Key('settings_profile_success_banner'),
                                  message: _profileSuccessMessage!,
                                  kind: FeedbackBannerKind.success,
                                ),
                                const SizedBox(height: 16),
                              ],
                              TextFormField(
                                key: const Key('settings_name_field'),
                                controller: _nameController,
                                textInputAction: TextInputAction.next,
                                textCapitalization: TextCapitalization.words,
                                validator: (String? value) =>
                                    AuthFormValidators.validateName(
                                  value,
                                  serverError: _profileFieldErrors['name'],
                                ),
                                onChanged: (_) => _clearProfileFieldError('name'),
                                decoration: InputDecoration(
                                  labelText: 'Full name',
                                  errorText: _profileFieldErrors['name'],
                                  errorMaxLines: 3,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: colorScheme.outline),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    Text(
                                      'Date of birth',
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _dateOfBirth ?? 'Not set',
                                      key: const Key('settings_dob_value'),
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    const SizedBox(height: 10),
                                    OutlinedButton.icon(
                                      key: const Key('settings_dob_button'),
                                      onPressed: _savingProfile
                                          ? null
                                          : _pickDateOfBirth,
                                      icon: const Icon(Icons.calendar_today),
                                      label: const Text('Choose Date of Birth'),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              TextFormField(
                                key: const Key('settings_timezone_field'),
                                controller: _timezoneController,
                                textInputAction: TextInputAction.done,
                                autocorrect: false,
                                validator: (String? value) {
                                  final trimmed = value?.trim() ?? '';
                                  if (trimmed.isEmpty) {
                                    return 'Please enter a time zone.';
                                  }
                                  return _profileFieldErrors['timezone'];
                                },
                                onChanged: (_) =>
                                    _clearProfileFieldError('timezone'),
                                decoration: InputDecoration(
                                  labelText: 'Time zone (IANA)',
                                  helperText:
                                      'Example: Asia/Karachi or Europe/London',
                                  helperMaxLines: 2,
                                  errorText: _profileFieldErrors['timezone'],
                                  errorMaxLines: 3,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: _suggestedTimezones.map((String tz) {
                                  return ActionChip(
                                    label: Text(tz),
                                    onPressed: _savingProfile
                                        ? null
                                        : () {
                                            _timezoneController.text = tz;
                                            _clearProfileFieldError('timezone');
                                          },
                                  );
                                }).toList(growable: false),
                              ),
                              const SizedBox(height: 20),
                              FilledButton(
                                key: const Key('settings_save_profile_button'),
                                onPressed: _savingProfile ? null : _saveProfile,
                                child: _savingProfile
                                    ? const SizedBox(
                                        height: 22,
                                        width: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                        ),
                                      )
                                    : const Text('Save Profile'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Card(
                    key: const Key('settings_display_section'),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            'Display & Accessibility',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Changes apply right away and are saved to your account.',
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          if (_displayError != null) ...<Widget>[
                            AuthFeedbackBanner(
                              key: const Key('settings_display_error_banner'),
                              message: _displayError!.message,
                              kind: FeedbackBannerKind.error,
                              fieldErrors: _displayError!.fields,
                            ),
                            const SizedBox(height: 16),
                          ] else if (_displaySuccessMessage != null) ...<Widget>[
                            AuthFeedbackBanner(
                              key: const Key('settings_display_success_banner'),
                              message: _displaySuccessMessage!,
                              kind: FeedbackBannerKind.success,
                            ),
                            const SizedBox(height: 16),
                          ],
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'Text size: ${displaySettings.textSize}%',
                                  key: const Key('settings_text_size_value'),
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              IconButton(
                                key: const Key(
                                  'settings_decrease_text_size_button',
                                ),
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                tooltip: 'Decrease text size',
                                onPressed: displaySettings.textSize <=
                                        AppConfig.minTextSizePercent
                                    ? null
                                    : () => _saveDisplaySettings(
                                          textSize:
                                              displaySettings.textSize - 10,
                                          highContrast:
                                              displaySettings.highContrast,
                                        ),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              IconButton(
                                key: const Key(
                                  'settings_increase_text_size_button',
                                ),
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                tooltip: 'Increase text size',
                                onPressed: displaySettings.textSize >=
                                        AppConfig.maxTextSizePercent
                                    ? null
                                    : () => _saveDisplaySettings(
                                          textSize:
                                              displaySettings.textSize + 10,
                                          highContrast:
                                              displaySettings.highContrast,
                                        ),
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                          Slider(
                            key: const Key('settings_text_size_slider'),
                            value: displaySettings.textSize.toDouble(),
                            min: AppConfig.minTextSizePercent.toDouble(),
                            max: AppConfig.maxTextSizePercent.toDouble(),
                            divisions: 10,
                            label: '${displaySettings.textSize}%',
                            onChanged: (double value) {
                              ref
                                  .read(displaySettingsProvider.notifier)
                                  .setTextSize(value.round());
                            },
                            onChangeEnd: (double value) {
                              _saveDisplaySettings(
                                textSize: value.round(),
                                highContrast: displaySettings.highContrast,
                              );
                            },
                          ),
                          const Divider(),
                          SwitchListTile(
                            key: const Key('settings_high_contrast_switch'),
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              'High contrast',
                              style: theme.textTheme.titleMedium,
                            ),
                            subtitle: Text(
                              'Increases text and border contrast for easier reading.',
                              style: theme.textTheme.bodyMedium,
                            ),
                            value: displaySettings.highContrast,
                            onChanged: (bool enabled) {
                              _saveDisplaySettings(
                                textSize: displaySettings.textSize,
                                highContrast: enabled,
                              );
                            },
                          ),
                          if (_savingDisplay) ...<Widget>[
                            const SizedBox(height: 8),
                            const LinearProgressIndicator(),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (user != null && user.canDeleteAccount) ...<Widget>[
                    AccountDeletionSection(user: user),
                    const SizedBox(height: 16),
                  ],
                  OutlinedButton.icon(
                    key: const Key('settings_sign_out_button'),
                    onPressed: () =>
                        ref.read(authControllerProvider.notifier).signOut(),
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign Out'),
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

class _AccountSummaryCard extends StatelessWidget {
  const _AccountSummaryCard({required this.user});

  final AuthUser user;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      key: const Key('settings_account_summary'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colorScheme.primary),
              ),
              child: Text(
                user.role.label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              user.name,
              style: theme.textTheme.titleLarge,
            ),
            if (user.email != null && user.email!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                user.email!,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
