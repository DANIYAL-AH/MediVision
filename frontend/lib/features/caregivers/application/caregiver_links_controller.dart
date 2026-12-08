import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/caregivers/data/caregiver_repository.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// State for caregiver link invitations, active links, and permissions (`UC-04`, `UC-05`).
@immutable
class CaregiverLinksState {
  const CaregiverLinksState({
    this.links = const <CaregiverLink>[],
    this.isLoading = false,
    this.isSubmitting = false,
    this.error,
    this.confirmationMessage,
  });

  final List<CaregiverLink> links;
  final bool isLoading;
  final bool isSubmitting;
  final ApiError? error;
  final String? confirmationMessage;

  CaregiverLinksState copyWith({
    List<CaregiverLink>? links,
    bool? isLoading,
    bool? isSubmitting,
    ApiError? error,
    bool clearError = false,
    String? confirmationMessage,
    bool clearConfirmation = false,
  }) {
    return CaregiverLinksState(
      links: links ?? this.links,
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      error: clearError ? null : (error ?? this.error),
      confirmationMessage: clearConfirmation
          ? null
          : (confirmationMessage ?? this.confirmationMessage),
    );
  }
}

class CaregiverLinksController extends Notifier<CaregiverLinksState> {
  @override
  CaregiverLinksState build() => const CaregiverLinksState();

  CaregiverRepository get _repo => ref.read(caregiverRepositoryProvider);

  Future<void> loadLinks({bool preserveConfirmation = false}) async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearConfirmation: !preserveConfirmation,
    );

    try {
      final links = await _repo.listLinks();
      state = state.copyWith(
        links: links,
        isLoading: false,
      );
    } on ApiError catch (error) {
      state = state.copyWith(
        isLoading: false,
        error: error,
      );
    }
  }

  Future<bool> inviteCaregiver(String email) async {
    return _runMutation(
      action: () async {
        final created = await _repo.inviteCaregiver(caregiverEmail: email);
        final next = <CaregiverLink>[
          created,
          ...state.links.where((CaregiverLink l) => l.linkId != created.linkId),
        ];
        return next;
      },
      confirmation: 'Invitation sent.',
    );
  }

  Future<bool> cancelLink(String linkId) {
    return _changeStatus(
      linkId: linkId,
      status: LinkStatus.cancelled,
      confirmation: 'Invitation cancelled.',
    );
  }

  Future<bool> revokeLink(String linkId) {
    return _changeStatus(
      linkId: linkId,
      status: LinkStatus.revoked,
      confirmation: 'Caregiver access revoked.',
    );
  }

  Future<bool> acceptLink(String linkId) {
    return _changeStatus(
      linkId: linkId,
      status: LinkStatus.active,
      confirmation: 'Invitation accepted.',
    );
  }

  Future<bool> declineLink(String linkId) {
    return _changeStatus(
      linkId: linkId,
      status: LinkStatus.declined,
      confirmation: 'Invitation declined.',
    );
  }

  Future<bool> savePermissions({
    required String linkId,
    required List<SectionPermission> permissions,
  }) {
    return _runMutation(
      action: () async {
        final updated = await _repo.updatePermissions(
          linkId: linkId,
          permissions: permissions,
        );
        return state.links
            .map((CaregiverLink l) => l.linkId == linkId ? updated : l)
            .toList(growable: false);
      },
      confirmation: 'Permissions saved.',
    );
  }

  void clearFeedback() {
    state = state.copyWith(clearError: true, clearConfirmation: true);
  }

  Future<bool> _changeStatus({
    required String linkId,
    required LinkStatus status,
    required String confirmation,
  }) {
    return _runMutation(
      action: () async {
        final updated = await _repo.updateLinkStatus(
          linkId: linkId,
          status: status,
        );
        if (status == LinkStatus.cancelled ||
            status == LinkStatus.revoked ||
            status == LinkStatus.declined) {
          return state.links
              .where((CaregiverLink l) => l.linkId != linkId)
              .toList(growable: false);
        }
        return state.links
            .map((CaregiverLink l) => l.linkId == linkId ? updated : l)
            .toList(growable: false);
      },
      confirmation: confirmation,
    );
  }

  Future<bool> _runMutation({
    required Future<List<CaregiverLink>> Function() action,
    required String confirmation,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );
    try {
      final updatedLinks = await action();
      state = state.copyWith(
        links: updatedLinks,
        isSubmitting: false,
        confirmationMessage: confirmation,
      );
      return true;
    } on ApiError catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      return false;
    }
  }
}

final caregiverLinksControllerProvider =
    NotifierProvider<CaregiverLinksController, CaregiverLinksState>(
  CaregiverLinksController.new,
);
