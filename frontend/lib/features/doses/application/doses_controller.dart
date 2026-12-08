import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/doses/data/dose_local_store.dart';
import 'package:medi_vision/features/doses/data/doses_repository.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/domain/dose_sync_policy.dart';
import 'package:medi_vision/features/medicines/data/medicines_repository.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

@immutable
class DosesState {
  const DosesState({
    this.doses = const <DoseItem>[],
    this.pendingByDoseId = const <String, PendingDoseResponse>{},
    this.days = 2,
    this.isLoading = false,
    this.isSyncing = false,
    this.error,
    this.syncMessage,
    this.notificationPermission = NotificationPermissionState.granted,
  });

  final List<DoseItem> doses;
  final Map<String, PendingDoseResponse> pendingByDoseId;
  final int days;
  final bool isLoading;
  final bool isSyncing;
  final ApiError? error;
  final String? syncMessage;
  final NotificationPermissionState notificationPermission;

  int get pendingCount => pendingByDoseId.values
      .where((PendingDoseResponse p) => p.status == PendingSyncStatus.pending)
      .length;

  DosesState copyWith({
    List<DoseItem>? doses,
    Map<String, PendingDoseResponse>? pendingByDoseId,
    int? days,
    bool? isLoading,
    bool? isSyncing,
    ApiError? error,
    bool clearError = false,
    String? syncMessage,
    bool clearSyncMessage = false,
    NotificationPermissionState? notificationPermission,
  }) {
    return DosesState(
      doses: doses ?? this.doses,
      pendingByDoseId: pendingByDoseId ?? this.pendingByDoseId,
      days: days ?? this.days,
      isLoading: isLoading ?? this.isLoading,
      isSyncing: isSyncing ?? this.isSyncing,
      error: clearError ? null : (error ?? this.error),
      syncMessage:
          clearSyncMessage ? null : (syncMessage ?? this.syncMessage),
      notificationPermission:
          notificationPermission ?? this.notificationPermission,
    );
  }
}

/// Manages UC-10 patient doses: Drift SQLite cache & offline queue, sync policy,
/// `GET /doses`, `POST /doses/{id}/status`, and local notifications.
class DosesController extends Notifier<DosesState> {
  Future<void>? _syncInFlight;
  final Set<String> _pausedMedicineIds = <String>{};

  @override
  DosesState build() {
    ref.watch(authControllerProvider.select((s) => s.user?.accountId));
    _pausedMedicineIds.clear();
    return const DosesState();
  }

  AuthUser? get _currentUser => ref.read(authControllerProvider).user;

  bool get _isPatientRemindersEnabled {
    final user = _currentUser;
    return user != null &&
        user.role == UserRole.patient &&
        user.isFeatureEnabled(AppFeature.medicineReminders);
  }

  DoseLocalStore get _store => ref.read(doseLocalStoreProvider);
  DosesRepository get _repo => ref.read(dosesRepositoryProvider);
  NotificationService get _notifications =>
      ref.read(notificationServiceProvider);

  Future<void> refreshNotificationPermission() async {
    if (!_isPatientRemindersEnabled) {
      return;
    }
    final permission = await _notifications.checkPermission();
    state = state.copyWith(notificationPermission: permission);
    if (permission == NotificationPermissionState.granted &&
        state.doses.isNotEmpty) {
      await _syncScheduledAlarms(
        doses: state.doses,
        pendingByDoseId: state.pendingByDoseId,
      );
    }
  }

  Future<NotificationPermissionState> ensureNotificationPermissionPrompted() async {
    if (!_isPatientRemindersEnabled) {
      return NotificationPermissionState.granted;
    }
    var permission = await _notifications.checkPermission();
    if (permission == NotificationPermissionState.denied) {
      permission = await _notifications.requestPermission();
    }
    state = state.copyWith(notificationPermission: permission);
    if (permission == NotificationPermissionState.granted &&
        state.doses.isNotEmpty) {
      await _syncScheduledAlarms(
        doses: state.doses,
        pendingByDoseId: state.pendingByDoseId,
      );
    }
    return permission;
  }

  Future<bool> openSystemNotificationSettings() {
    return _notifications.openSystemSettings();
  }

  Future<void> loadAndSync({int? days, bool clearMessages = false}) {
    final existing = _syncInFlight;
    if (existing != null && days == null) {
      return existing;
    }
    final future = _loadAndSyncInternal(
      days: days,
      clearMessages: clearMessages,
    );
    _syncInFlight = future;
    return future.whenComplete(() {
      _syncInFlight = null;
    });
  }

  /// Handles silent `schedule_sync` FCM push on the patient phone (`UC-11`, `FIX-05`).
  ///
  /// Refetches `GET /medicines/{medicine_id}` (if present) and `GET /doses`,
  /// then reschedules local alarms while dropping alarms for paused schedules.
  Future<void> syncFromSchedulePush({String? medicineId}) async {
    if (!_isPatientRemindersEnabled) {
      return;
    }
    final existing = _syncInFlight;
    if (existing != null) {
      try {
        await existing;
      } catch (_) {
        // Continue with schedule_sync refresh after in-flight sync finishes.
      }
    }
    final future = _syncFromSchedulePushInternal(medicineId: medicineId);
    _syncInFlight = future;
    return future.whenComplete(() {
      _syncInFlight = null;
    });
  }

  Future<void> _syncFromSchedulePushInternal({String? medicineId}) async {
    final user = _currentUser;
    if (user == null || !_isPatientRemindersEnabled) {
      return;
    }

    final normalizedMedId = medicineId?.trim();
    if (normalizedMedId != null && normalizedMedId.isNotEmpty) {
      try {
        final WalletMedicine medicine = await ref
            .read(medicinesRepositoryProvider)
            .getMedicine(normalizedMedId);
        final isPaused = (medicine.schedule?.paused ?? false) ||
            medicine.status != 'Confirmed';
        if (isPaused) {
          _pausedMedicineIds.add(medicine.medicineId);
        } else {
          _pausedMedicineIds.remove(medicine.medicineId);
        }
      } on ApiError {
        // Non-fatal: still refetch GET /doses and reschedule remaining active doses.
      } catch (_) {
        // Non-fatal: still refetch GET /doses and reschedule remaining active doses.
      }
    }

    await _flushPendingQueue(user.accountId);

    try {
      final fresh = await _repo.listOwnDoses(days: state.days);
      final pendingMap =
          await _persistFreshDosesAndReadPending(user.accountId, fresh);
      state = state.copyWith(
        doses: fresh,
        pendingByDoseId: pendingMap,
        isLoading: false,
      );
      await _syncScheduledAlarms(
        doses: fresh,
        pendingByDoseId: pendingMap,
      );
    } on ApiError {
      final cached = await _store.getCachedDoses(user.accountId);
      final updatedPending = await _store.getPendingResponses(user.accountId);
      final pendingMap = _mapPending(updatedPending);
      await _syncScheduledAlarms(
        doses: cached,
        pendingByDoseId: pendingMap,
      );
    }
  }

  Future<Map<String, PendingDoseResponse>> _persistFreshDosesAndReadPending(
    String patientId,
    List<DoseItem> fresh,
  ) async {
    await _store.replaceCachedDoses(patientId, fresh);
    for (final dose in fresh) {
      if (dose.response == DoseResponseType.taken ||
          dose.response == DoseResponseType.skipped) {
        await _store.removePendingResponse(dose.doseId);
      }
    }
    final updatedPending = await _store.getPendingResponses(patientId);
    return _mapPending(updatedPending);
  }

  Future<void> _loadAndSyncInternal({
    int? days,
    bool clearMessages = false,
  }) async {
    final user = _currentUser;
    if (user == null || !_isPatientRemindersEnabled) {
      return;
    }

    final targetDays = (days ?? state.days).clamp(1, 14);
    state = state.copyWith(
      days: targetDays,
      isLoading: true,
      clearError: true,
      clearSyncMessage: clearMessages,
    );

    // 1. Load cached doses & queue from SQLite first so offline UI works immediately.
    final cached = await _store.getCachedDoses(user.accountId);
    final pendingList = await _store.getPendingResponses(user.accountId);
    final permission = await _notifications.checkPermission();
    state = state.copyWith(
      doses: cached,
      pendingByDoseId: _mapPending(pendingList),
      notificationPermission: permission,
    );

    // 2. Sync any retryable offline answers.
    final flushedAny = await _flushPendingQueue(user.accountId);

    // 3. Refresh GET /doses?days=N and update SQLite cache + local notifications.
    try {
      final fresh = await _repo.listOwnDoses(days: targetDays);
      final pendingMap =
          await _persistFreshDosesAndReadPending(user.accountId, fresh);
      final shouldClearStaleOffline = !flushedAny &&
          state.syncMessage == 'Saved offline. Will sync when online.';
      state = state.copyWith(
        doses: fresh,
        pendingByDoseId: pendingMap,
        isLoading: false,
        clearSyncMessage: shouldClearStaleOffline,
      );
      await _syncScheduledAlarms(
        doses: fresh,
        pendingByDoseId: pendingMap,
      );
    } on ApiError catch (error) {
      final updatedPending = await _store.getPendingResponses(user.accountId);
      final pendingMap = _mapPending(updatedPending);
      state = state.copyWith(
        pendingByDoseId: pendingMap,
        isLoading: false,
        error: error,
      );
      if (cached.isNotEmpty) {
        await _syncScheduledAlarms(
          doses: cached,
          pendingByDoseId: pendingMap,
        );
      }
    }
  }

  /// Records a patient's `Taken` or `Skipped` response locally first, then
  /// attempts immediate sync (`POST /doses/{id}/status`).
  Future<void> answerDose({
    required DoseItem dose,
    required DoseResponseType response,
    DateTime? respondedAt,
  }) async {
    final user = _currentUser;
    if (user == null || !_isPatientRemindersEnabled) {
      return;
    }
    if (!isValidOutgoingDoseResponse(response)) {
      return;
    }

    final timestampUtc = (respondedAt ?? DateTime.now()).toUtc();
    await _store.enqueueResponse(
      doseId: dose.doseId,
      patientId: user.accountId,
      response: response,
      respondedAt: timestampUtc,
    );

    final pendingList = await _store.getPendingResponses(user.accountId);
    state = state.copyWith(
      pendingByDoseId: _mapPending(pendingList),
      isSyncing: true,
      clearError: true,
      clearSyncMessage: true,
    );

    final pendingEntry = _mapPending(pendingList)[dose.doseId]!;
    final result = await _syncSinglePending(user.accountId, pendingEntry);

    var refreshedFromServer = false;
    List<DoseItem>? freshDoses;
    if (result.shouldRefreshDoses) {
      try {
        freshDoses = await _repo.listOwnDoses(days: state.days);
        await _store.replaceCachedDoses(user.accountId, freshDoses);
        refreshedFromServer = true;
      } on ApiError {
        // Keep existing cached doses if refresh fails.
      }
    }

    final remainingPending = await _store.getPendingResponses(user.accountId);
    final pendingMap = _mapPending(remainingPending);
    final updatedDoses = refreshedFromServer
        ? freshDoses!
        : await _store.getCachedDoses(user.accountId);
    state = state.copyWith(
      doses: (refreshedFromServer || updatedDoses.isNotEmpty)
          ? updatedDoses
          : state.doses,
      pendingByDoseId: pendingMap,
      isSyncing: false,
      syncMessage: result.message,
      clearSyncMessage: result.message == null,
    );

    await _syncScheduledAlarms(
      doses: state.doses,
      pendingByDoseId: pendingMap,
    );
  }

  Future<void> _syncScheduledAlarms({
    required List<DoseItem> doses,
    required Map<String, PendingDoseResponse> pendingByDoseId,
  }) async {
    final activeDoses = _pausedMedicineIds.isEmpty
        ? doses
        : doses
            .where((DoseItem dose) => !_pausedMedicineIds.contains(dose.medicineId))
            .toList(growable: false);
    await _notifications.syncScheduledDoseNotifications(
      doses: activeDoses,
      timezone: _activeTimezone(),
      answeredPendingDoseIds: _pendingAnswerDoseIds(pendingByDoseId),
    );
  }

  Future<bool> _flushPendingQueue(String patientId) async {
    final retryable = await _store.getRetryablePendingResponses(patientId);
    if (retryable.isEmpty) {
      return false;
    }

    state = state.copyWith(isSyncing: true);
    String? latestMessage;

    for (final entry in retryable) {
      final decision = await _syncSinglePending(patientId, entry);
      if (decision.message != null && decision.message!.isNotEmpty) {
        latestMessage = decision.message;
      }
      if (decision.action == DoseSyncAction.keepPending &&
          decision.shouldRetry) {
        // Offline / server down: stop flushing remaining queue items until back online.
        break;
      }
    }

    final remaining = await _store.getPendingResponses(patientId);
    final updatedDoses = await _store.getCachedDoses(patientId);
    state = state.copyWith(
      doses: updatedDoses.isNotEmpty ? updatedDoses : state.doses,
      pendingByDoseId: _mapPending(remaining),
      isSyncing: false,
      syncMessage: latestMessage,
      clearSyncMessage: latestMessage == null,
    );
    return true;
  }

  Future<DoseSyncDecision> _syncSinglePending(
    String patientId,
    PendingDoseResponse entry,
  ) async {
    if (!isValidOutgoingDoseResponse(entry.response)) {
      await _store.removePendingResponse(entry.doseId);
      return const DoseSyncDecision(
        action: DoseSyncAction.removeFromQueue,
        shouldRetry: false,
        shouldRefreshDoses: false,
      );
    }

    try {
      final updated = await _repo.recordDoseStatus(
        doseId: entry.doseId,
        response: entry.response,
        respondedAt: entry.respondedAtUtc,
      );
      final decision = decideDoseSyncOutcome(
        statusCode: 200,
        updatedDose: updated,
      );
      await _store.removePendingResponse(entry.doseId);
      await _store.upsertCachedDose(patientId, updated);
      return decision;
    } on ApiError catch (error) {
      final decision = decideDoseSyncOutcome(
        statusCode: error.statusCode,
        errorCode: error.code,
        errorMessage: error.message,
      );

      switch (decision.action) {
        case DoseSyncAction.removeFromQueue:
          await _store.removePendingResponse(entry.doseId);
          break;
        case DoseSyncAction.dropAndRefresh:
          await _store.removePendingResponse(entry.doseId);
          break;
        case DoseSyncAction.holdDoNotRetry:
          await _store.markPendingBlocked(
            doseId: entry.doseId,
            status:
                decision.blockedStatus ?? PendingSyncStatus.blockedFutureTime,
            errorMessage: decision.message ?? error.message,
          );
          break;
        case DoseSyncAction.keepPending:
          return DoseSyncDecision(
            action: decision.action,
            shouldRetry: decision.shouldRetry,
            shouldRefreshDoses: decision.shouldRefreshDoses,
            message: decision.shouldRetry
                ? 'Saved offline. Will sync when online.'
                : decision.message,
          );
      }
      return decision;
    }
  }

  String _activeTimezone() {
    final userTz = _currentUser?.timezone;
    if (userTz != null && userTz.trim().isNotEmpty) {
      return userTz.trim();
    }
    final displayTz = ref.read(displaySettingsProvider).timezone;
    return displayTz.trim().isNotEmpty ? displayTz.trim() : AppConfig.defaultTimezone;
  }

  static Set<String> _pendingAnswerDoseIds(
    Map<String, PendingDoseResponse> pendingByDoseId,
  ) {
    return pendingByDoseId.values
        .where(
          (PendingDoseResponse item) =>
              item.status == PendingSyncStatus.pending,
        )
        .map((PendingDoseResponse item) => item.doseId)
        .toSet();
  }

  static Map<String, PendingDoseResponse> _mapPending(
    List<PendingDoseResponse> list,
  ) {
    return <String, PendingDoseResponse>{
      for (final item in list) item.doseId: item,
    };
  }
}

final dosesControllerProvider =
    NotifierProvider<DosesController, DosesState>(
  DosesController.new,
);

@immutable
class CaregiverPatientDosesState {
  const CaregiverPatientDosesState({
    this.doses = const <DoseItem>[],
    this.days = 2,
    this.isLoading = false,
    this.error,
  });

  final List<DoseItem> doses;
  final int days;
  final bool isLoading;
  final ApiError? error;

  CaregiverPatientDosesState copyWith({
    List<DoseItem>? doses,
    int? days,
    bool? isLoading,
    ApiError? error,
    bool clearError = false,
  }) {
    return CaregiverPatientDosesState(
      doses: doses ?? this.doses,
      days: days ?? this.days,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Read-only dose list controller for caregivers (`GET /patients/{patient_id}/doses`).
class CaregiverPatientDosesController
    extends AutoDisposeFamilyNotifier<CaregiverPatientDosesState, String> {
  @override
  CaregiverPatientDosesState build(String arg) =>
      const CaregiverPatientDosesState();

  Future<void> load({int? days}) async {
    final targetDays = (days ?? state.days).clamp(1, 14);
    state = state.copyWith(
      days: targetDays,
      isLoading: true,
      clearError: true,
    );

    try {
      final doses = await ref
          .read(dosesRepositoryProvider)
          .listPatientDoses(patientId: arg, days: targetDays);
      state = state.copyWith(
        doses: doses,
        isLoading: false,
      );
    } on ApiError catch (error) {
      state = state.copyWith(
        isLoading: false,
        error: error,
      );
    }
  }
}

final caregiverPatientDosesControllerProvider =
    AutoDisposeNotifierProviderFamily<CaregiverPatientDosesController,
        CaregiverPatientDosesState, String>(
  CaregiverPatientDosesController.new,
);
