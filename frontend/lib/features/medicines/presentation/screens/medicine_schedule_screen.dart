import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/medicines/data/medicines_repository.dart';
import 'package:medi_vision/features/medicines/domain/schedule_validator.dart';
import 'package:medi_vision/features/wallet/application/wallet_section_controller.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// UC-09 reminder schedule editor (`POST /medicines/{medicine_id}/schedule`).
///
/// Only `Confirmed` medicines may be scheduled (`409 not_confirmed` otherwise).
class MedicineScheduleScreen extends ConsumerStatefulWidget {
  const MedicineScheduleScreen({
    required this.medicineId,
    this.patientId,
    this.initialMedicine,
    super.key,
  });

  final String medicineId;
  final String? patientId;
  final WalletMedicine? initialMedicine;

  @override
  ConsumerState<MedicineScheduleScreen> createState() =>
      _MedicineScheduleScreenState();
}

class _MedicineScheduleScreenState
    extends ConsumerState<MedicineScheduleScreen> {
  final _timeInputController = TextEditingController();

  WalletMedicine? _medicine;
  List<String> _times = <String>['08:00'];
  bool _isDaily = true;
  Set<int> _selectedDays = <int>{1, 3, 5};

  bool _loading = false;
  bool _submitting = false;
  ApiError? _error;
  String? _validationError;
  String? _savedMessage;
  bool _notificationDeniedAfterSave = false;

  WalletSectionArgs get _walletArgs => WalletSectionArgs(
        target: widget.patientId == null
            ? const WalletTarget.own()
            : WalletTarget.forPatient(widget.patientId!),
        section: WalletSection.myMedicines,
      );

  @override
  void initState() {
    super.initState();
    if (widget.initialMedicine != null) {
      _applyMedicine(widget.initialMedicine!);
    } else {
      Future<void>.microtask(_loadMedicine);
    }
  }

  @override
  void dispose() {
    _timeInputController.dispose();
    super.dispose();
  }

  void _applyMedicine(WalletMedicine medicine) {
    _medicine = medicine;
    final existing = medicine.schedule;
    if (existing != null) {
      _times = List<String>.from(existing.times);
      if (existing.repeat == 'daily') {
        _isDaily = true;
      } else {
        _isDaily = false;
        _selectedDays = ScheduleValidator.parseRepeatDays(existing.repeat);
        if (_selectedDays.isEmpty) {
          _selectedDays = <int>{1, 3, 5};
        }
      }
    }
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

  Future<void> _pickTime() async {
    final initial = _parseInitialTime(_times.isNotEmpty ? _times.last : '08:00');
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (picked == null || !mounted) {
      return;
    }
    final formatted =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    _addTime(formatted);
  }

  TimeOfDay _parseInitialTime(String hhmm) {
    final parts = hhmm.split(':');
    if (parts.length == 2) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (h != null && m != null && h >= 0 && h < 24 && m >= 0 && m < 60) {
        return TimeOfDay(hour: h, minute: m);
      }
    }
    return const TimeOfDay(hour: 8, minute: 0);
  }

  void _addTimeFromInput() {
    final raw = _timeInputController.text.trim();
    if (raw.isEmpty) {
      return;
    }
    if (!ScheduleValidator.isValidTime(raw)) {
      setState(() {
        _validationError = 'Enter time as HH:MM in 24-hour format (e.g. 08:30).';
      });
      return;
    }
    _addTime(raw);
    _timeInputController.clear();
  }

  void _addTime(String hhmm) {
    if (_times.contains(hhmm)) {
      setState(() {
        _validationError = null;
      });
      return;
    }
    if (_times.length >= 12) {
      setState(() {
        _validationError = 'You can add up to 12 reminder times per medicine.';
      });
      return;
    }
    setState(() {
      _validationError = null;
      _times = <String>[..._times, hhmm]..sort();
    });
  }

  void _removeTime(String hhmm) {
    setState(() {
      _validationError = null;
      _times = _times.where((String t) => t != hhmm).toList(growable: false);
    });
  }

  Future<void> _saveSchedule() async {
    setState(() {
      _error = null;
      _validationError = null;
      _savedMessage = null;
      _notificationDeniedAfterSave = false;
    });

    if (_times.isEmpty || _times.length > 12) {
      setState(() {
        _validationError = 'Add between 1 and 12 reminder times (HH:MM).';
      });
      return;
    }

    final String repeat;
    if (_isDaily) {
      repeat = 'daily';
    } else {
      if (_selectedDays.isEmpty) {
        setState(() {
          _validationError = 'Select at least one day of the week.';
        });
        return;
      }
      repeat = ScheduleValidator.buildDaysRepeat(_selectedDays);
    }

    setState(() {
      _submitting = true;
    });

    try {
      final updated = await ref.read(medicinesRepositoryProvider).setSchedule(
            medicineId: widget.medicineId,
            times: _times,
            repeat: repeat,
          );

      if (!mounted) {
        return;
      }

      ref.read(walletSectionControllerProvider(_walletArgs).notifier).upsertMedicine(
            updated,
            confirmationMessage: 'Reminder schedule saved for ${updated.name}.',
          );

      final isOwnPatientPhone = widget.patientId == null &&
          ref.read(authControllerProvider).user?.role == UserRole.patient &&
          (ref
                  .read(authControllerProvider)
                  .user
                  ?.isFeatureEnabled(AppFeature.medicineReminders) ??
              false);

      if (isOwnPatientPhone) {
        final dosesNotifier = ref.read(dosesControllerProvider.notifier);
        final permission =
            await dosesNotifier.ensureNotificationPermissionPrompted();
        await dosesNotifier.loadAndSync();

        if (!mounted) {
          return;
        }

        if (permission == NotificationPermissionState.denied) {
          setState(() {
            _applyMedicine(updated);
            _submitting = false;
            _savedMessage = 'Reminder schedule saved.';
            _notificationDeniedAfterSave = true;
          });
          return;
        }
      }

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
    final med = _medicine;
    final isConfirmed = med == null || med.status == 'Confirmed';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reminder Schedule'),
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
                      key: const Key('schedule_error_banner'),
                      message: _error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: _error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_validationError != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('schedule_validation_banner'),
                      message: _validationError!,
                      kind: FeedbackBannerKind.error,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_savedMessage != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('schedule_saved_banner'),
                      message: _savedMessage!,
                      kind: FeedbackBannerKind.success,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_notificationDeniedAfterSave &&
                      ref.watch(
                            dosesControllerProvider.select(
                              (s) => s.notificationPermission,
                            ),
                          ) ==
                          NotificationPermissionState.denied) ...<Widget>[
                    const AuthFeedbackBanner(
                      key: Key('schedule_notification_denied_warning'),
                      message:
                          'Notifications are turned off on this phone. Your schedule was saved, but reminders will not alert until notifications are enabled in system settings.',
                      kind: FeedbackBannerKind.error,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const Key('schedule_open_settings_button'),
                      onPressed: () => ref
                          .read(dosesControllerProvider.notifier)
                          .openSystemNotificationSettings(),
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Open System Settings'),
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
                  ] else ...<Widget>[
                    if (med != null) ...<Widget>[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                med.name,
                                style: theme.textTheme.titleLarge,
                              ),
                              if (med.strength != null &&
                                  med.strength!.trim().isNotEmpty) ...<Widget>[
                                const SizedBox(height: 4),
                                Text(
                                  'Strength: ${med.strength}',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                              if (!isConfirmed) ...<Widget>[
                                const SizedBox(height: 10),
                                const AuthFeedbackBanner(
                                  key: Key('schedule_not_confirmed_notice'),
                                  message:
                                      'This medicine is Unreviewed. Confirm it before saving a schedule.',
                                  kind: FeedbackBannerKind.info,
                                ),
                              ],
                            ],
                          ),
                        ),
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
                              'Reminder Times (24-hour HH:MM)',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                for (final time in _times)
                                  InputChip(
                                    key: Key('schedule_time_chip_$time'),
                                    label: Text(time),
                                    onDeleted: _submitting
                                        ? null
                                        : () => _removeTime(time),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                SizedBox(
                                  width: 170,
                                  child: TextField(
                                    key: const Key('schedule_time_input'),
                                    controller: _timeInputController,
                                    enabled: !_submitting,
                                    decoration: const InputDecoration(
                                      labelText: 'Time (HH:MM)',
                                      hintText: '20:30',
                                    ),
                                    onSubmitted: (_) => _addTimeFromInput(),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: const Key('schedule_add_time_button'),
                                  onPressed:
                                      _submitting ? null : _addTimeFromInput,
                                  icon: const Icon(Icons.add),
                                  label: const Text('Add Time'),
                                ),
                                OutlinedButton.icon(
                                  key: const Key('schedule_pick_time_button'),
                                  onPressed: _submitting ? null : _pickTime,
                                  icon: const Icon(Icons.access_time),
                                  label: const Text('Pick Time'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            Text(
                              'Repeat',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: <Widget>[
                                ChoiceChip(
                                  key: const Key('schedule_repeat_daily'),
                                  label: const Text('Daily'),
                                  selected: _isDaily,
                                  onSelected: _submitting
                                      ? null
                                      : (bool selected) {
                                          if (selected) {
                                            setState(() {
                                              _isDaily = true;
                                              _validationError = null;
                                            });
                                          }
                                        },
                                ),
                                ChoiceChip(
                                  key: const Key('schedule_repeat_days'),
                                  label: const Text('Specific days'),
                                  selected: !_isDaily,
                                  onSelected: _submitting
                                      ? null
                                      : (bool selected) {
                                          if (selected) {
                                            setState(() {
                                              _isDaily = false;
                                              _validationError = null;
                                            });
                                          }
                                        },
                                ),
                              ],
                            ),
                            if (!_isDaily) ...<Widget>[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <Widget>[
                                  for (final entry in ScheduleValidator
                                      .weekdayNames.entries)
                                    FilterChip(
                                      key: Key('schedule_day_${entry.key}'),
                                      label: Text(entry.value),
                                      selected:
                                          _selectedDays.contains(entry.key),
                                      onSelected: _submitting
                                          ? null
                                          : (bool selected) {
                                              setState(() {
                                                _validationError = null;
                                                final next =
                                                    Set<int>.from(_selectedDays);
                                                if (selected) {
                                                  next.add(entry.key);
                                                } else {
                                                  next.remove(entry.key);
                                                }
                                                _selectedDays = next;
                                              });
                                            },
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              key: const Key('schedule_save_button'),
                              onPressed: _submitting ? null : _saveSchedule,
                              icon: _submitting
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.alarm_add_outlined),
                              label: const Text('Save Schedule'),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              key: const Key('schedule_back_button'),
                              onPressed: _submitting
                                  ? null
                                  : () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('Back'),
                            ),
                          ],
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
