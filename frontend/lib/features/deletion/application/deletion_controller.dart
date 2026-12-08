import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/deletion/data/deletion_repository.dart';
import 'package:medi_vision/features/deletion/domain/deletion_models.dart';

@immutable
class DeletionState {
  const DeletionState({
    this.requests = const <DeletionRequestItem>[],
    this.isLoading = false,
    this.isSubmitting = false,
    this.error,
    this.confirmationMessage,
  });

  final List<DeletionRequestItem> requests;
  final bool isLoading;
  final bool isSubmitting;
  final ApiError? error;
  final String? confirmationMessage;

  DeletionRequestItem? get activeScheduledRequest {
    for (final item in requests) {
      if (item.status == DeletionStatus.scheduled ||
          item.status == DeletionStatus.submitted) {
        return item;
      }
    }
    return null;
  }

  DeletionRequestItem? get latestRequest =>
      requests.isEmpty ? null : requests.first;

  DeletionState copyWith({
    List<DeletionRequestItem>? requests,
    bool? isLoading,
    bool? isSubmitting,
    ApiError? error,
    bool clearError = false,
    String? confirmationMessage,
    bool clearConfirmation = false,
  }) {
    return DeletionState(
      requests: requests ?? this.requests,
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      error: clearError ? null : (error ?? this.error),
      confirmationMessage: clearConfirmation
          ? null
          : (confirmationMessage ?? this.confirmationMessage),
    );
  }
}

/// Manages UC-15 account deletion requests (`GET/POST /deletion-requests`, `PUT /deletion-requests/{id}`).
class DeletionController extends Notifier<DeletionState> {
  @override
  DeletionState build() {
    ref.watch(authControllerProvider.select((s) => s.user?.accountId));
    return const DeletionState();
  }

  DeletionRepository get _repo => ref.read(deletionRepositoryProvider);

  Future<void> loadRequests() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null || !user.canDeleteAccount) {
      return;
    }

    state = state.copyWith(
      isLoading: true,
      clearError: true,
    );
    try {
      final list = await _repo.listDeletionRequests();
      final sorted = List<DeletionRequestItem>.from(list)
        ..sort(
          (DeletionRequestItem a, DeletionRequestItem b) =>
              b.submittedAt.compareTo(a.submittedAt),
        );
      state = state.copyWith(
        requests: sorted,
        isLoading: false,
      );
    } on ApiError catch (error) {
      state = state.copyWith(
        isLoading: false,
        error: error,
      );
    }
  }

  Future<bool> requestDeletion() async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );
    try {
      final created = await _repo.requestDeletion();
      final updated = <DeletionRequestItem>[
        created,
        ...state.requests.where(
          (DeletionRequestItem r) => r.requestId != created.requestId,
        ),
      ];
      state = state.copyWith(
        requests: updated,
        isSubmitting: false,
        confirmationMessage:
            'Account deletion scheduled. Your data will be deleted after 7 days unless you cancel before then.',
      );
      return true;
    } on ApiError catch (error) {
      if (error.code == 'already_requested') {
        try {
          final existing = await _repo.listDeletionRequests();
          final sorted = List<DeletionRequestItem>.from(existing)
            ..sort(
              (DeletionRequestItem a, DeletionRequestItem b) =>
                  b.submittedAt.compareTo(a.submittedAt),
            );
          state = state.copyWith(
            requests: sorted,
            isSubmitting: false,
            error: error,
          );
          return false;
        } catch (_) {
          // Fall through to showing the API error if reload fails.
        }
      }
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      return false;
    }
  }

  Future<bool> cancelDeletion(String requestId) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );
    try {
      final updatedItem = await _repo.updateDeletionStatus(
        requestId: requestId,
        status: DeletionStatus.cancelled,
      );
      final updatedList = state.requests
          .map(
            (DeletionRequestItem r) =>
                r.requestId == updatedItem.requestId ? updatedItem : r,
          )
          .toList(growable: false);
      state = state.copyWith(
        requests: updatedList,
        isSubmitting: false,
        confirmationMessage: 'Account deletion request cancelled.',
      );
      return true;
    } on ApiError catch (error) {
      if (error.code == 'already_requested') {
        try {
          final existing = await _repo.listDeletionRequests();
          final sorted = List<DeletionRequestItem>.from(existing)
            ..sort(
              (DeletionRequestItem a, DeletionRequestItem b) =>
                  b.submittedAt.compareTo(a.submittedAt),
            );
          state = state.copyWith(
            requests: sorted,
            isSubmitting: false,
            error: error,
          );
          return false;
        } catch (_) {
          // Fall through to showing the API error if reload fails.
        }
      }
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      return false;
    }
  }

  void clearFeedback() {
    if (state.error == null && state.confirmationMessage == null) {
      return;
    }
    state = state.copyWith(clearError: true, clearConfirmation: true);
  }
}

final deletionControllerProvider =
    NotifierProvider<DeletionController, DeletionState>(
  DeletionController.new,
);
