import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/caregivers/data/caregiver_repository.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

@immutable
class LinkedPatientsState {
  const LinkedPatientsState({
    this.patients = const <PatientSummary>[],
    this.isLoading = false,
    this.hasLoaded = false,
    this.error,
  });

  final List<PatientSummary> patients;
  final bool isLoading;
  final bool hasLoaded;
  final ApiError? error;

  PatientSummary? findById(String patientId) {
    for (final patient in patients) {
      if (patient.patientId == patientId) {
        return patient;
      }
    }
    return null;
  }

  LinkedPatientsState copyWith({
    List<PatientSummary>? patients,
    bool? isLoading,
    bool? hasLoaded,
    ApiError? error,
    bool clearError = false,
  }) {
    return LinkedPatientsState(
      patients: patients ?? this.patients,
      isLoading: isLoading ?? this.isLoading,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Manages `GET /patients` for caregivers, including live permission refresh on app resume.
class LinkedPatientsController extends Notifier<LinkedPatientsState> {
  Future<void>? _refreshInFlight;

  @override
  LinkedPatientsState build() => const LinkedPatientsState();

  CaregiverRepository get _repo => ref.read(caregiverRepositoryProvider);

  Future<void> loadPatients() async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
    );
    try {
      final list = await _repo.listPatients();
      state = state.copyWith(
        patients: list,
        isLoading: false,
        hasLoaded: true,
      );
    } on ApiError catch (error) {
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        error: error,
      );
    }
  }

  /// Refreshes `GET /patients` when the app returns to foreground (`resumed`).
  Future<void> refreshOnResume() {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing;
    }
    final future = _refreshInternal();
    _refreshInFlight = future;
    return future.whenComplete(() {
      _refreshInFlight = null;
    });
  }

  Future<void> _refreshInternal() async {
    try {
      final list = await _repo.listPatients();
      state = state.copyWith(
        patients: list,
        hasLoaded: true,
        clearError: true,
      );
    } catch (_) {
      // Non-fatal on background resume; 401 invalid_token is handled by interceptor.
    }
  }
}

final linkedPatientsControllerProvider =
    NotifierProvider<LinkedPatientsController, LinkedPatientsState>(
  LinkedPatientsController.new,
);
