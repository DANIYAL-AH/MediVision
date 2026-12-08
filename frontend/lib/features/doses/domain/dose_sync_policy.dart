import 'package:medi_vision/features/doses/domain/dose_models.dart';

/// Action to take on a queued offline dose response after a sync attempt.
enum DoseSyncAction {
  /// Remove the item from the local queue (200 OK, including already Taken/Skipped,
  /// or invalid NotConfirmed attempt blocked locally).
  removeFromQueue,

  /// Keep the item marked with an error message and do NOT retry automatically
  /// (`409 too_early`, `422 future_time`, or non-retryable client error).
  holdDoNotRetry,

  /// Drop the queued answer and refresh `GET /doses` (`409 too_late`).
  dropAndRefresh,

  /// Keep the item in the pending queue to retry when online (`network_error`,
  /// `timeout`, `5xx`, or auth pause).
  keepPending,
}

/// Pure result describing how a single dose sync attempt should update state.
class DoseSyncDecision {
  const DoseSyncDecision({
    required this.action,
    required this.shouldRetry,
    required this.shouldRefreshDoses,
    this.message,
    this.blockedStatus,
    this.updatedDose,
  });

  final DoseSyncAction action;
  final bool shouldRetry;
  final bool shouldRefreshDoses;
  final String? message;
  final PendingSyncStatus? blockedStatus;
  final DoseItem? updatedDose;
}

/// Display model for rendering a dose status consistently across patient and caregiver views.
class DoseDisplayStatus {
  const DoseDisplayStatus({
    required this.label,
    required this.isLate,
    required this.isPendingSync,
    required this.canAnswer,
    this.errorMessage,
  });

  final String label;
  final bool isLate;
  final bool isPendingSync;
  final bool canAnswer;
  final String? errorMessage;
}

/// Returns true only when [response] is `Taken` or `Skipped`.
///
/// The phone must never send `NotConfirmed` (`422 window_open`).
bool isValidOutgoingDoseResponse(DoseResponseType response) {
  return response == DoseResponseType.taken ||
      response == DoseResponseType.skipped;
}

/// Formats a timestamp as timezone-aware UTC ISO-8601 (`...Z`).
String formatUtcIso8601(DateTime timestamp) {
  return timestamp.toUtc().toIso8601String();
}

/// Pure decision function for `POST /doses/{dose_id}/status` outcomes (`FLUTTER_HANDOFF.md` §5).
DoseSyncDecision decideDoseSyncOutcome({
  required int? statusCode,
  String? errorCode,
  String? errorMessage,
  DoseItem? updatedDose,
}) {
  if (statusCode == 200) {
    return DoseSyncDecision(
      action: DoseSyncAction.removeFromQueue,
      shouldRetry: false,
      shouldRefreshDoses: false,
      updatedDose: updatedDose,
    );
  }

  if (statusCode == 409 && errorCode == 'too_early') {
    return const DoseSyncDecision(
      action: DoseSyncAction.holdDoNotRetry,
      shouldRetry: false,
      shouldRefreshDoses: false,
      message: 'This dose is not due yet.',
      blockedStatus: PendingSyncStatus.blockedTooEarly,
    );
  }

  if (statusCode == 409 && errorCode == 'too_late') {
    return DoseSyncDecision(
      action: DoseSyncAction.dropAndRefresh,
      shouldRetry: false,
      shouldRefreshDoses: true,
      message: (errorMessage != null && errorMessage.trim().isNotEmpty)
          ? errorMessage
          : 'This dose can no longer be answered: the next dose is due.',
    );
  }

  if (statusCode == 422 && errorCode == 'future_time') {
    return DoseSyncDecision(
      action: DoseSyncAction.holdDoNotRetry,
      shouldRetry: false,
      shouldRefreshDoses: false,
      message: (errorMessage != null && errorMessage.trim().isNotEmpty)
          ? errorMessage
          : 'The response time is in the future.',
      blockedStatus: PendingSyncStatus.blockedFutureTime,
    );
  }

  if (statusCode == 422 && errorCode == 'window_open') {
    // The phone must not send NotConfirmed; remove if an invalid item ever existed.
    return DoseSyncDecision(
      action: DoseSyncAction.removeFromQueue,
      shouldRetry: false,
      shouldRefreshDoses: false,
      message: errorMessage,
    );
  }

  if (statusCode == 401 || statusCode == 403) {
    return DoseSyncDecision(
      action: DoseSyncAction.keepPending,
      shouldRetry: false,
      shouldRefreshDoses: false,
      message: errorMessage,
    );
  }

  if (statusCode == null ||
      statusCode >= 500 ||
      errorCode == 'network_error' ||
      errorCode == 'timeout') {
    return DoseSyncDecision(
      action: DoseSyncAction.keepPending,
      shouldRetry: true,
      shouldRefreshDoses: false,
      message: errorMessage,
    );
  }

  return DoseSyncDecision(
    action: DoseSyncAction.holdDoNotRetry,
    shouldRetry: false,
    shouldRefreshDoses: false,
    message: errorMessage,
    blockedStatus: PendingSyncStatus.blockedFutureTime,
  );
}

/// Computes the exact UI status label, late flag, and answerability for a [DoseItem].
///
/// Ensures `NotConfirmed` is always shown as `Not Confirmed` (never `Taken`)
/// and late answers remain `Taken` or `Skipped` with `isLate == true`.
DoseDisplayStatus describeDoseStatus(
  DoseItem dose, {
  PendingDoseResponse? pending,
  bool readOnly = false,
}) {
  if (pending != null) {
    if (pending.status == PendingSyncStatus.pending &&
        (dose.response == null ||
            dose.response == DoseResponseType.notConfirmed)) {
      return DoseDisplayStatus(
        label: pending.response.label,
        isLate: dose.late,
        isPendingSync: true,
        canAnswer: false,
      );
    }

    if (pending.status == PendingSyncStatus.blockedTooEarly ||
        pending.status == PendingSyncStatus.blockedFutureTime) {
      return DoseDisplayStatus(
        label: dose.response?.label ?? 'Scheduled',
        isLate: dose.late,
        isPendingSync: false,
        canAnswer: !readOnly &&
            (dose.response == null ||
                dose.response == DoseResponseType.notConfirmed),
        errorMessage: pending.errorMessage,
      );
    }
  }

  switch (dose.response) {
    case DoseResponseType.taken:
      return DoseDisplayStatus(
        label: DoseResponseType.taken.label,
        isLate: dose.late,
        isPendingSync: false,
        canAnswer: false,
      );
    case DoseResponseType.skipped:
      return DoseDisplayStatus(
        label: DoseResponseType.skipped.label,
        isLate: dose.late,
        isPendingSync: false,
        canAnswer: false,
      );
    case DoseResponseType.notConfirmed:
      return DoseDisplayStatus(
        label: DoseResponseType.notConfirmed.label,
        isLate: false,
        isPendingSync: false,
        canAnswer: !readOnly,
      );
    case null:
      return DoseDisplayStatus(
        label: 'Scheduled',
        isLate: false,
        isPendingSync: false,
        canAnswer: !readOnly,
      );
  }
}
