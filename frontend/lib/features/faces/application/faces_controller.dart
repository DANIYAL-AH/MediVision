import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/caregivers/application/linked_patients_controller.dart';
import 'package:medi_vision/features/caregivers/application/patient_profiles_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/faces/data/face_camera_picker.dart';
import 'package:medi_vision/features/faces/data/face_local_store.dart';
import 'package:medi_vision/features/faces/data/faces_repository.dart';
import 'package:medi_vision/features/faces/domain/face_matcher.dart';
import 'package:medi_vision/features/faces/domain/face_models.dart';

@immutable
class FacesState {
  const FacesState({
    this.enrolments = const <FaceEnrolment>[],
    this.isLoading = false,
    this.isSubmitting = false,
    this.hasLoaded = false,
    this.accessBlocked = false,
    this.canManage = false,
    this.canRecognise = false,
    this.isReadOnlyPairedPhone = false,
    this.targetPatientName,
    this.pendingDeletionCount = 0,
    this.error,
    this.noticeMessage,
  });

  final List<FaceEnrolment> enrolments;
  final bool isLoading;
  final bool isSubmitting;
  final bool hasLoaded;
  final bool accessBlocked;
  final bool canManage;
  final bool canRecognise;
  final bool isReadOnlyPairedPhone;
  final String? targetPatientName;
  final int pendingDeletionCount;
  final ApiError? error;
  final String? noticeMessage;

  FacesState copyWith({
    List<FaceEnrolment>? enrolments,
    bool? isLoading,
    bool? isSubmitting,
    bool? hasLoaded,
    bool? accessBlocked,
    bool? canManage,
    bool? canRecognise,
    bool? isReadOnlyPairedPhone,
    String? targetPatientName,
    int? pendingDeletionCount,
    ApiError? error,
    bool clearError = false,
    String? noticeMessage,
    bool clearNotice = false,
  }) {
    return FacesState(
      enrolments: enrolments ?? this.enrolments,
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      accessBlocked: accessBlocked ?? this.accessBlocked,
      canManage: canManage ?? this.canManage,
      canRecognise: canRecognise ?? this.canRecognise,
      isReadOnlyPairedPhone:
          isReadOnlyPairedPhone ?? this.isReadOnlyPairedPhone,
      targetPatientName: targetPatientName ?? this.targetPatientName,
      pendingDeletionCount: pendingDeletionCount ?? this.pendingDeletionCount,
      error: clearError ? null : (error ?? this.error),
      noticeMessage:
          clearNotice ? null : (noticeMessage ?? this.noticeMessage),
    );
  }
}

class _FaceAccess {
  const _FaceAccess({
    required this.accessBlocked,
    required this.canManage,
    required this.canRecognise,
    required this.isReadOnlyPairedPhone,
    this.targetPatientId,
    this.targetPatientName,
  });

  final bool accessBlocked;
  final bool canManage;
  final bool canRecognise;
  final bool isReadOnlyPairedPhone;
  final String? targetPatientId;
  final String? targetPatientName;
}

/// Manages UC-13 face enrolment, SQLite 128-float signature sync, offline
/// delete retry queue, and UC-14 on-phone recognition.
class FacesController extends FamilyNotifier<FacesState, String?> {
  Future<void>? _syncInFlight;

  @override
  FacesState build(String? arg) {
    final access = _resolveAccess(arg);
    return FacesState(
      accessBlocked: access.accessBlocked,
      canManage: access.canManage,
      canRecognise: access.canRecognise,
      isReadOnlyPairedPhone: access.isReadOnlyPairedPhone,
      targetPatientName: access.targetPatientName,
    );
  }

  FacesRepository get _repo => ref.read(facesRepositoryProvider);
  FaceLocalStore get _localStore => ref.read(faceLocalStoreProvider);

  _FaceAccess _resolveAccess(String? patientIdArg) {
    final user = ref.watch(authControllerProvider.select((s) => s.user));
    final linkedState = ref.watch(linkedPatientsControllerProvider);
    final profilesState = ref.watch(patientProfilesControllerProvider);

    if (user == null) {
      return const _FaceAccess(
        accessBlocked: true,
        canManage: false,
        canRecognise: false,
        isReadOnlyPairedPhone: false,
      );
    }

    if (user.role == UserRole.patient) {
      if (patientIdArg != null && patientIdArg.isNotEmpty) {
        return const _FaceAccess(
          accessBlocked: true,
          canManage: false,
          canRecognise: false,
          isReadOnlyPairedPhone: false,
        );
      }
      final enabled = user.isFeatureEnabled(AppFeature.faceRecognition);
      final isPaired = user.isCaregiverCreatedPairedPhone;
      return _FaceAccess(
        accessBlocked: !enabled,
        canManage: enabled && !isPaired,
        canRecognise: enabled,
        isReadOnlyPairedPhone: isPaired,
        targetPatientId: user.accountId,
        targetPatientName: user.name,
      );
    }

    // Caregiver: allowed ONLY for CaregiverCreated profiles via patientIdArg.
    if (patientIdArg == null || patientIdArg.isEmpty) {
      return const _FaceAccess(
        accessBlocked: true,
        canManage: false,
        canRecognise: false,
        isReadOnlyPairedPhone: false,
      );
    }

    PatientSummary? patient = linkedState.findById(patientIdArg);
    if (patient == null) {
      for (final item in profilesState.profiles) {
        if (item.patientId == patientIdArg) {
          patient = item;
          break;
        }
      }
    }

    if (patient != null && !patient.isCaregiverCreated) {
      return _FaceAccess(
        accessBlocked: true,
        canManage: false,
        canRecognise: false,
        isReadOnlyPairedPhone: false,
        targetPatientId: patientIdArg,
        targetPatientName: patient.name,
      );
    }

    if (linkedState.hasLoaded && patient == null) {
      return _FaceAccess(
        accessBlocked: true,
        canManage: false,
        canRecognise: false,
        isReadOnlyPairedPhone: false,
        targetPatientId: patientIdArg,
      );
    }

    return _FaceAccess(
      accessBlocked: false,
      canManage: true,
      canRecognise: false,
      isReadOnlyPairedPhone: false,
      targetPatientId: patientIdArg,
      targetPatientName: patient?.name,
    );
  }

  /// Syncs pending deletions, `GET /enrolments`, missing `GET /enrolments/{id}/signature`
  /// downloads, and deletes local SQLite rows removed on the server.
  Future<void> loadAndSync({bool quietOnError = false}) {
    final existing = _syncInFlight;
    if (existing != null) {
      return existing;
    }
    final future = _loadAndSyncInternal(quietOnError: quietOnError);
    _syncInFlight = future;
    return future.whenComplete(() {
      _syncInFlight = null;
    });
  }

  /// Background resume sync (`ElderlyApp._handleAppResumed`).
  Future<void> syncOnResume() => loadAndSync(quietOnError: true);

  Future<void> _loadAndSyncInternal({required bool quietOnError}) async {
    final access = _resolveAccess(arg);
    final targetPatientId = access.targetPatientId;
    if (access.accessBlocked ||
        targetPatientId == null ||
        targetPatientId.isEmpty) {
      state = state.copyWith(
        accessBlocked: true,
        canManage: false,
        canRecognise: false,
        isLoading: false,
        hasLoaded: true,
      );
      return;
    }

    state = state.copyWith(
      isLoading: true,
      accessBlocked: false,
      canManage: access.canManage,
      canRecognise: access.canRecognise,
      isReadOnlyPairedPhone: access.isReadOnlyPairedPhone,
      targetPatientName: access.targetPatientName,
      clearError: !quietOnError,
    );

    // 1. Load locally stored SQLite rows immediately so offline recognition works.
    final initialCached = await _localStore.getEnrolments(targetPatientId);
    final initialPending =
        await _localStore.getPendingDeletions(targetPatientId);
    state = state.copyWith(
      enrolments: initialCached,
      pendingDeletionCount: initialPending.length,
    );

    // 2. Retry any offline-queued DELETE /enrolments/{id} calls first.
    if (access.canManage) {
      await _flushPendingDeletions(targetPatientId);
    }

    final remainingPending =
        await _localStore.getPendingDeletions(targetPatientId);
    final pendingIds =
        remainingPending.map((PendingFaceDeletion p) => p.enrolmentId).toSet();

    // 3. Fetch server list, purge deleted local rows, and fetch missing signatures.
    try {
      final serverList = await _repo.listEnrolments(patientId: arg);
      final activeIds = serverList
          .map((FaceEnrolment e) => e.enrolmentId)
          .where((String id) => !pendingIds.contains(id))
          .toSet();

      await _localStore.deleteMissingEnrolments(targetPatientId, activeIds);

      for (final item in serverList) {
        if (pendingIds.contains(item.enrolmentId)) {
          continue;
        }
        await _localStore.upsertEnrolment(item);
      }

      final syncedRows = await _localStore.getEnrolments(targetPatientId);
      ApiError? restoreError;
      for (final row in syncedRows) {
        if (!row.hasSignature) {
          try {
            final sigPayload = await _repo.restoreSignature(row.enrolmentId);
            await _localStore.saveSignature(
              row.enrolmentId,
              sigPayload.signature,
            );
          } on ApiError catch (err) {
            if (err.statusCode != 404) {
              restoreError ??= err;
            }
          }
        }
      }

      final updated = await _localStore.getEnrolments(targetPatientId);
      final updatedPending =
          await _localStore.getPendingDeletions(targetPatientId);
      state = state.copyWith(
        enrolments: updated,
        pendingDeletionCount: updatedPending.length,
        isLoading: false,
        hasLoaded: true,
        error: quietOnError ? null : restoreError,
        clearError: !quietOnError && restoreError == null,
      );
    } on ApiError catch (error) {
      final cached = await _localStore.getEnrolments(targetPatientId);
      final updatedPending =
          await _localStore.getPendingDeletions(targetPatientId);
      state = state.copyWith(
        enrolments: cached,
        pendingDeletionCount: updatedPending.length,
        isLoading: false,
        hasLoaded: true,
        error: quietOnError ? null : error,
      );
    }
  }

  Future<void> _flushPendingDeletions(String patientId) async {
    final pending = await _localStore.getPendingDeletions(patientId);
    for (final entry in pending) {
      try {
        await _repo.deleteEnrolment(entry.enrolmentId);
        await _localStore.removePendingDeletion(entry.enrolmentId);
      } on ApiError catch (error) {
        if (_isTransientOfflineError(error)) {
          // Stop retrying remaining deletes until online.
          break;
        }
        // Permanent 403/404: drop from queue so it does not loop forever.
        await _localStore.removePendingDeletion(entry.enrolmentId);
      }
    }
  }

  /// Step 1 (`FR-33`): calls `POST /enrolments` with consent flag BEFORE camera opens.
  ///
  /// Throws [ApiError] (e.g. `422 consent_required`) when consent is false.
  Future<FaceEnrolment> createEnrolment({
    required String name,
    required String relationshipOrRole,
    required bool consentGiven,
    String? consentedBy,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearNotice: true,
    );
    try {
      final created = await _repo.createEnrolment(
        patientId: arg,
        name: name,
        relationshipOrRole: relationshipOrRole,
        consentGiven: consentGiven,
        consentedBy: consentedBy,
      );
      state = state.copyWith(isSubmitting: false);
      return created;
    } on ApiError catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      rethrow;
    }
  }

  /// Step 2 (`DD-07`, `SEC-05`): uploads photo to `POST /enrolments/{id}/face`,
  /// stores the returned 128-float signature in SQLite, and discards the photo bytes.
  Future<FaceEnrolment> uploadFacePhoto({
    required FaceEnrolment enrolment,
    required Uint8List bytes,
    required String filename,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearNotice: true,
    );
    try {
      final payload = await _repo.uploadFace(
        enrolmentId: enrolment.enrolmentId,
        bytes: bytes,
        filename: filename,
      );
      final completed = enrolment.copyWith(signature: payload.signature);
      await _localStore.upsertEnrolment(completed);
      final updated = await _localStore.getEnrolments(enrolment.patientId);
      state = state.copyWith(
        enrolments: updated,
        isSubmitting: false,
        noticeMessage: '${enrolment.name} enrolled for recognition.',
      );
      return completed;
    } on ApiError catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      rethrow;
    }
  }

  /// Removes an enrolled person (`FR-36`).
  ///
  /// Deletes the local SQLite row immediately; if offline, queues the
  /// `DELETE /enrolments/{id}` call for retry when online.
  Future<void> removeEnrolment(FaceEnrolment enrolment) async {
    final access = _resolveAccess(arg);
    final targetPatientId = access.targetPatientId;
    if (!access.canManage || targetPatientId == null) {
      return;
    }

    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearNotice: true,
    );

    // Delete local row immediately so the person is gone from on-phone matching.
    await _localStore.deleteLocalEnrolment(enrolment.enrolmentId);
    final immediateRows = await _localStore.getEnrolments(targetPatientId);
    state = state.copyWith(enrolments: immediateRows);

    try {
      await _repo.deleteEnrolment(enrolment.enrolmentId);
      await _localStore.removePendingDeletion(enrolment.enrolmentId);
      final pending = await _localStore.getPendingDeletions(targetPatientId);
      state = state.copyWith(
        isSubmitting: false,
        pendingDeletionCount: pending.length,
        noticeMessage: '${enrolment.name} removed.',
      );
    } on ApiError catch (error) {
      if (_isTransientOfflineError(error)) {
        await _localStore.enqueuePendingDeletion(
          enrolmentId: enrolment.enrolmentId,
          patientId: targetPatientId,
        );
        final pending = await _localStore.getPendingDeletions(targetPatientId);
        state = state.copyWith(
          isSubmitting: false,
          pendingDeletionCount: pending.length,
          noticeMessage:
              'Removed from this phone. Will sync removal when online.',
        );
        return;
      }

      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
    }
  }

  /// On-phone recognition (`UC-14`, `FR-37`): compares captured bytes locally against SQLite signatures.
  Future<FaceMatchResult> recogniseOnPhone(Uint8List imageBytes) async {
    final access = _resolveAccess(arg);
    final targetPatientId = access.targetPatientId;
    final stored = (targetPatientId != null && targetPatientId.isNotEmpty)
        ? await _localStore.getEnrolments(targetPatientId)
        : state.enrolments;
    final matcher = ref.read(faceMatcherProvider);
    return matcher.match(
      imageBytes: imageBytes,
      enrolledFaces: stored,
    );
  }

  void clearFeedback() {
    if (state.error == null && state.noticeMessage == null) {
      return;
    }
    state = state.copyWith(clearError: true, clearNotice: true);
  }

  static bool _isTransientOfflineError(ApiError error) {
    return error.statusCode == null || error.statusCode! >= 500;
  }
}

final facesControllerProvider =
    NotifierProvider.family<FacesController, FacesState, String?>(
  FacesController.new,
);
