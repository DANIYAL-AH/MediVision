import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/caregivers/data/caregiver_repository.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

@immutable
class PatientProfilesState {
  const PatientProfilesState({
    this.profiles = const <PatientSummary>[],
    this.isLoading = false,
    this.isSubmitting = false,
    this.error,
    this.confirmationMessage,
  });

  final List<PatientSummary> profiles;
  final bool isLoading;
  final bool isSubmitting;
  final ApiError? error;
  final String? confirmationMessage;

  PatientProfilesState copyWith({
    List<PatientSummary>? profiles,
    bool? isLoading,
    bool? isSubmitting,
    ApiError? error,
    bool clearError = false,
    String? confirmationMessage,
    bool clearConfirmation = false,
  }) {
    return PatientProfilesState(
      profiles: profiles ?? this.profiles,
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      error: clearError ? null : (error ?? this.error),
      confirmationMessage: clearConfirmation
          ? null
          : (confirmationMessage ?? this.confirmationMessage),
    );
  }
}

/// Manages UC-02 caregiver-created patient profiles, feature flags, and pairing codes.
class PatientProfilesController extends Notifier<PatientProfilesState> {
  @override
  PatientProfilesState build() => const PatientProfilesState();

  CaregiverRepository get _repo => ref.read(caregiverRepositoryProvider);

  Future<void> loadProfiles({bool preserveConfirmation = false}) async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearConfirmation: !preserveConfirmation,
    );
    try {
      final allPatients = await _repo.listPatients();
      final createdOnly = allPatients
          .where((PatientSummary p) => p.isCaregiverCreated)
          .toList(growable: false);
      state = state.copyWith(
        profiles: createdOnly,
        isLoading: false,
      );
    } on ApiError catch (error) {
      state = state.copyWith(
        isLoading: false,
        error: error,
      );
    }
  }

  Future<PatientSummary?> createProfile({
    required String name,
    String? dateOfBirth,
    required List<AppFeature> features,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );
    try {
      final created = await _repo.createPatientProfile(
        name: name,
        dateOfBirth: dateOfBirth,
        features: features,
      );
      state = state.copyWith(
        profiles: <PatientSummary>[created, ...state.profiles],
        isSubmitting: false,
        confirmationMessage: 'Patient profile created.',
      );
      return created;
    } on ApiError catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      return null;
    }
  }

  Future<bool> updateFeatures({
    required String patientId,
    required List<AppFeature> features,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );
    try {
      final updatedMap = await _repo.updatePatientFeatures(
        patientId: patientId,
        features: features,
      );
      state = state.copyWith(
        profiles: state.profiles
            .map(
              (PatientSummary p) => p.patientId == patientId
                  ? p.copyWith(features: updatedMap)
                  : p,
            )
            .toList(growable: false),
        isSubmitting: false,
        confirmationMessage: 'Features updated.',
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

  Future<bool> updateCreatedProfile({
    required String patientId,
    String? name,
    String? dateOfBirth,
    String? timezone,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );
    try {
      final updatedUser = await _repo.updateCreatedPatientProfile(
        patientId: patientId,
        name: name,
        dateOfBirth: dateOfBirth,
        timezone: timezone,
      );
      state = state.copyWith(
        profiles: state.profiles
            .map(
              (PatientSummary p) => p.patientId == patientId
                  ? p.copyWith(
                      name: updatedUser.name,
                      dateOfBirth: updatedUser.dateOfBirth,
                      timezone: updatedUser.timezone,
                      features: updatedUser.features,
                    )
                  : p,
            )
            .toList(growable: false),
        isSubmitting: false,
        confirmationMessage: 'Patient profile updated.',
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

  Future<bool> deleteProfile(String patientId) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );
    try {
      await _repo.deletePatientProfile(patientId: patientId);
      state = state.copyWith(
        profiles: state.profiles
            .where((PatientSummary p) => p.patientId != patientId)
            .toList(growable: false),
        isSubmitting: false,
        confirmationMessage: 'Patient profile deleted.',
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

  Future<PairingCodeInfo?> generatePairingCode(String patientId) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
    );
    try {
      final info = await _repo.createPairingCode(patientId: patientId);
      state = state.copyWith(isSubmitting: false);
      return info;
    } on ApiError catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      return null;
    }
  }

  void clearFeedback() {
    state = state.copyWith(clearError: true, clearConfirmation: true);
  }
}

final patientProfilesControllerProvider =
    NotifierProvider<PatientProfilesController, PatientProfilesState>(
  PatientProfilesController.new,
);
