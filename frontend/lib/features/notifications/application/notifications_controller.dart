import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/caregivers/data/caregiver_repository.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/notifications/data/notifications_repository.dart';
import 'package:medi_vision/features/notifications/domain/notification_models.dart';

/// Per-link dose notification setting item for a caregiver (`PUT /notification-settings`).
@immutable
class NotificationLinkSetting {
  const NotificationLinkSetting({
    required this.linkId,
    required this.patientId,
    required this.patientName,
    required this.arrangement,
    required this.enabled,
  });

  final String linkId;
  final String patientId;
  final String patientName;
  final String arrangement;
  final bool enabled;

  bool get isCaregiverCreated => arrangement == 'CaregiverCreated';

  NotificationLinkSetting copyWith({bool? enabled}) {
    return NotificationLinkSetting(
      linkId: linkId,
      patientId: patientId,
      patientName: patientName,
      arrangement: arrangement,
      enabled: enabled ?? this.enabled,
    );
  }
}

@immutable
class NotificationsState {
  const NotificationsState({
    this.notifications = const <CaregiverNotificationItem>[],
    this.settings = const <NotificationLinkSetting>[],
    this.isLoadingNotifications = false,
    this.isLoadingSettings = false,
    this.updatingLinkIds = const <String>{},
    this.notificationsError,
    this.settingsError,
    this.confirmationMessage,
  });

  final List<CaregiverNotificationItem> notifications;
  final List<NotificationLinkSetting> settings;
  final bool isLoadingNotifications;
  final bool isLoadingSettings;
  final Set<String> updatingLinkIds;
  final ApiError? notificationsError;
  final ApiError? settingsError;
  final String? confirmationMessage;

  bool get isLoading => isLoadingNotifications || isLoadingSettings;

  NotificationsState copyWith({
    List<CaregiverNotificationItem>? notifications,
    List<NotificationLinkSetting>? settings,
    bool? isLoadingNotifications,
    bool? isLoadingSettings,
    Set<String>? updatingLinkIds,
    ApiError? notificationsError,
    bool clearNotificationsError = false,
    ApiError? settingsError,
    bool clearSettingsError = false,
    String? confirmationMessage,
    bool clearConfirmation = false,
  }) {
    return NotificationsState(
      notifications: notifications ?? this.notifications,
      settings: settings ?? this.settings,
      isLoadingNotifications:
          isLoadingNotifications ?? this.isLoadingNotifications,
      isLoadingSettings: isLoadingSettings ?? this.isLoadingSettings,
      updatingLinkIds: updatingLinkIds ?? this.updatingLinkIds,
      notificationsError: clearNotificationsError
          ? null
          : (notificationsError ?? this.notificationsError),
      settingsError:
          clearSettingsError ? null : (settingsError ?? this.settingsError),
      confirmationMessage: clearConfirmation
          ? null
          : (confirmationMessage ?? this.confirmationMessage),
    );
  }
}

/// Manages caregiver in-app notifications (`GET /notifications`) and
/// per-link notification settings (`PUT /notification-settings`).
class NotificationsController extends Notifier<NotificationsState> {
  @override
  NotificationsState build() {
    ref.watch(authControllerProvider.select((s) => s.user?.accountId));
    return const NotificationsState();
  }

  NotificationsRepository get _repo =>
      ref.read(notificationsRepositoryProvider);
  CaregiverRepository get _caregiverRepo =>
      ref.read(caregiverRepositoryProvider);

  Future<void> loadAll() async {
    await Future.wait<void>(<Future<void>>[
      loadNotifications(),
      loadSettings(),
    ]);
  }

  Future<void> loadNotifications() async {
    state = state.copyWith(
      isLoadingNotifications: true,
      clearNotificationsError: true,
    );
    try {
      final items = await _repo.listNotifications();
      state = state.copyWith(
        notifications: items,
        isLoadingNotifications: false,
      );
    } on ApiError catch (error) {
      state = state.copyWith(
        isLoadingNotifications: false,
        notificationsError: error,
      );
    }
  }

  Future<void> loadSettings() async {
    state = state.copyWith(
      isLoadingSettings: true,
      clearSettingsError: true,
    );

    List<CaregiverLink>? links;
    List<PatientSummary>? patients;
    ApiError? firstError;

    try {
      links = await _caregiverRepo.listLinks();
    } on ApiError catch (error) {
      firstError = error;
    }

    try {
      patients = await _caregiverRepo.listPatients();
    } on ApiError catch (error) {
      firstError ??= error;
    }

    if (links == null && patients == null) {
      state = state.copyWith(
        isLoadingSettings: false,
        settingsError: firstError,
      );
      return;
    }

    final previousByLinkId = <String, bool>{
      for (final item in state.settings) item.linkId: item.enabled,
    };

    final merged = <String, NotificationLinkSetting>{};
    if (links != null) {
      for (final link in links) {
        if (link.status != LinkStatus.active || link.linkId.isEmpty) {
          continue;
        }
        merged[link.linkId] = NotificationLinkSetting(
          linkId: link.linkId,
          patientId: link.patient.accountId,
          patientName: link.patient.name,
          arrangement: link.arrangement,
          enabled: link.notificationsEnabled,
        );
      }
    }

    if (patients != null) {
      for (final patient in patients) {
        if (patient.linkId.isEmpty || merged.containsKey(patient.linkId)) {
          continue;
        }
        merged[patient.linkId] = NotificationLinkSetting(
          linkId: patient.linkId,
          patientId: patient.patientId,
          patientName: patient.name,
          arrangement: patient.arrangement,
          enabled: previousByLinkId[patient.linkId] ?? true,
        );
      }
    }

    state = state.copyWith(
      settings: merged.values.toList(growable: false),
      isLoadingSettings: false,
    );
  }

  Future<bool> setNotificationEnabled({
    required String linkId,
    required bool enabled,
  }) async {
    state = state.copyWith(
      updatingLinkIds: <String>{...state.updatingLinkIds, linkId},
      clearSettingsError: true,
      clearConfirmation: true,
    );

    try {
      final result = await _repo.setNotificationSettings(
        linkId: linkId,
        enabled: enabled,
      );
      final updatedSettings = state.settings
          .map(
            (NotificationLinkSetting item) => item.linkId == linkId
                ? item.copyWith(enabled: result.enabled)
                : item,
          )
          .toList(growable: false);
      final nextUpdating = Set<String>.from(state.updatingLinkIds)
        ..remove(linkId);
      state = state.copyWith(
        settings: updatedSettings,
        updatingLinkIds: nextUpdating,
        confirmationMessage: result.enabled
            ? 'Dose notifications enabled.'
            : 'Dose notifications paused.',
      );
      return true;
    } on ApiError catch (error) {
      final nextUpdating = Set<String>.from(state.updatingLinkIds)
        ..remove(linkId);
      state = state.copyWith(
        updatingLinkIds: nextUpdating,
        settingsError: error,
      );
      return false;
    }
  }
}

final notificationsControllerProvider =
    NotifierProvider<NotificationsController, NotificationsState>(
  NotificationsController.new,
);
