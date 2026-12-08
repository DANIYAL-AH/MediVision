import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/medicines/data/medicines_repository.dart';
import 'package:medi_vision/features/medicines/domain/ocr_models.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';
import 'package:medi_vision/features/wallet/data/wallet_repository.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// Outcome of attempting `POST /ocr` from My Medicines.
sealed class OcrFlowResult {
  const OcrFlowResult();
}

class OcrFlowCancelled extends OcrFlowResult {
  const OcrFlowCancelled();
}

class OcrFlowReview extends OcrFlowResult {
  const OcrFlowReview(this.response);
  final OcrResponse response;
}

class OcrFlowFallbackManual extends OcrFlowResult {
  const OcrFlowFallbackManual(this.message);
  final String message;
}

class OcrFlowError extends OcrFlowResult {
  const OcrFlowError(this.error);
  final ApiError error;
}

@immutable
class WalletSectionArgs {
  const WalletSectionArgs({
    required this.target,
    required this.section,
  });

  final WalletTarget target;
  final WalletSection section;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is WalletSectionArgs &&
            other.target == target &&
            other.section == section;
  }

  @override
  int get hashCode => Object.hash(target, section);
}

@immutable
class WalletSectionState {
  const WalletSectionState({
    this.records = const <WalletRecord>[],
    this.medicines = const <WalletMedicine>[],
    this.imageBytes = const <String, Uint8List>{},
    this.loadingImageIds = const <String>{},
    this.imageErrors = const <String, String>{},
    this.isLoading = false,
    this.isSubmitting = false,
    this.error,
    this.confirmationMessage,
  });

  final List<WalletRecord> records;
  final List<WalletMedicine> medicines;
  final Map<String, Uint8List> imageBytes;
  final Set<String> loadingImageIds;
  final Map<String, String> imageErrors;
  final bool isLoading;
  final bool isSubmitting;
  final ApiError? error;
  final String? confirmationMessage;

  WalletSectionState copyWith({
    List<WalletRecord>? records,
    List<WalletMedicine>? medicines,
    Map<String, Uint8List>? imageBytes,
    Set<String>? loadingImageIds,
    Map<String, String>? imageErrors,
    bool? isLoading,
    bool? isSubmitting,
    ApiError? error,
    bool clearError = false,
    String? confirmationMessage,
    bool clearConfirmation = false,
  }) {
    return WalletSectionState(
      records: records ?? this.records,
      medicines: medicines ?? this.medicines,
      imageBytes: imageBytes ?? this.imageBytes,
      loadingImageIds: loadingImageIds ?? this.loadingImageIds,
      imageErrors: imageErrors ?? this.imageErrors,
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      error: clearError ? null : (error ?? this.error),
      confirmationMessage: clearConfirmation
          ? null
          : (confirmationMessage ?? this.confirmationMessage),
    );
  }
}

/// Manages loading and mutations for a single Wallet section.
class WalletSectionController
    extends AutoDisposeFamilyNotifier<WalletSectionState, WalletSectionArgs> {
  @override
  WalletSectionState build(WalletSectionArgs arg) => const WalletSectionState();

  WalletRepository get _repo => ref.read(walletRepositoryProvider);

  Future<void> load({bool preserveConfirmation = false}) async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearConfirmation: !preserveConfirmation,
    );

    try {
      if (arg.section.isMedicines) {
        final meds = await _repo.listMedicines(target: arg.target);
        state = state.copyWith(
          medicines: meds,
          isLoading: false,
        );
        return;
      }

      final records = await _repo.listSectionRecords(
        target: arg.target,
        section: arg.section,
      );
      state = state.copyWith(
        records: records,
        isLoading: false,
      );

      if (arg.section.isPrescriptionImages) {
        for (final record in records) {
          if (!state.imageBytes.containsKey(record.recordId)) {
            unawaited(loadImageBytes(record.recordId));
          }
        }
      }
    } on ApiError catch (error) {
      state = state.copyWith(
        isLoading: false,
        error: error,
      );
    }
  }

  Future<void> loadImageBytes(String recordId) async {
    if (state.loadingImageIds.contains(recordId)) {
      return;
    }
    state = state.copyWith(
      loadingImageIds: <String>{...state.loadingImageIds, recordId},
      imageErrors: Map<String, String>.from(state.imageErrors)..remove(recordId),
    );

    try {
      final bytes = await _repo.downloadPrescriptionImageBytes(
        target: arg.target,
        recordId: recordId,
      );
      state = state.copyWith(
        imageBytes: <String, Uint8List>{
          ...state.imageBytes,
          recordId: bytes,
        },
        loadingImageIds: Set<String>.from(state.loadingImageIds)
          ..remove(recordId),
      );
    } on ApiError catch (error) {
      state = state.copyWith(
        loadingImageIds: Set<String>.from(state.loadingImageIds)
          ..remove(recordId),
        imageErrors: <String, String>{
          ...state.imageErrors,
          recordId: error.message,
        },
      );
    }
  }

  Future<bool> saveRecord({
    String? recordId,
    required Map<String, dynamic> details,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );

    try {
      final saved = await _repo.putSectionRecord(
        target: arg.target,
        section: arg.section,
        recordId: recordId,
        details: details,
      );

      final List<WalletRecord> updated;
      if (arg.section.isEmergencyProfile) {
        updated = <WalletRecord>[saved];
      } else if (recordId != null) {
        updated = state.records
            .map(
              (WalletRecord item) =>
                  item.recordId == recordId ? saved : item,
            )
            .toList(growable: false);
      } else {
        updated = <WalletRecord>[...state.records, saved];
      }

      state = state.copyWith(
        records: updated,
        isSubmitting: false,
        confirmationMessage:
            recordId != null || arg.section.isEmergencyProfile
                ? '${arg.section.label} saved.'
                : '${arg.section.label} added.',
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

  Future<bool> pickAndUploadImage(ImageSource source) async {
    state = state.copyWith(
      clearError: true,
      clearConfirmation: true,
    );

    PickedImageData? picked;
    try {
      picked = await ref.read(prescriptionImagePickerProvider).pickImage(source);
    } on ImagePickPermissionException catch (error) {
      state = state.copyWith(
        error: ApiError(
          code: 'permission_denied',
          message: error.message,
        ),
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        error: const ApiError(
          code: 'image_pick_failed',
          message: 'Unable to open the selected image source.',
        ),
      );
      return false;
    }

    if (picked == null) {
      return false;
    }

    return uploadImageBytes(
      bytes: picked.bytes,
      filename: picked.filename,
    );
  }

  Future<bool> uploadImageBytes({
    required Uint8List bytes,
    required String filename,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );

    try {
      await _repo.uploadPrescriptionImage(
        target: arg.target,
        bytes: bytes,
        filename: filename,
      );
      state = state.copyWith(
        isSubmitting: false,
        confirmationMessage: 'Prescription image uploaded.',
      );
      await load(preserveConfirmation: true);
      return true;
    } on ApiError catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        error: error,
      );
      return false;
    }
  }

  Future<bool> deleteImage(String recordId) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );

    try {
      await _repo.deletePrescriptionImage(
        target: arg.target,
        recordId: recordId,
      );
      final nextBytes = Map<String, Uint8List>.from(state.imageBytes)
        ..remove(recordId);
      final nextErrors = Map<String, String>.from(state.imageErrors)
        ..remove(recordId);
      state = state.copyWith(
        records: state.records
            .where((WalletRecord r) => r.recordId != recordId)
            .toList(growable: false),
        imageBytes: nextBytes,
        imageErrors: nextErrors,
        isSubmitting: false,
        confirmationMessage: 'Prescription image deleted.',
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

  void upsertMedicine(
    WalletMedicine medicine, {
    String? confirmationMessage,
  }) {
    final index = state.medicines.indexWhere(
      (WalletMedicine item) => item.medicineId == medicine.medicineId,
    );
    final List<WalletMedicine> nextMedicines;
    if (index >= 0) {
      nextMedicines = List<WalletMedicine>.from(state.medicines);
      nextMedicines[index] = medicine;
    } else {
      nextMedicines = <WalletMedicine>[medicine, ...state.medicines];
    }
    state = state.copyWith(
      medicines: nextMedicines,
      clearError: true,
      confirmationMessage: confirmationMessage,
      clearConfirmation: confirmationMessage == null,
    );
  }

  Future<OcrFlowResult> pickAndReadPrescription(ImageSource source) async {
    state = state.copyWith(
      clearError: true,
      clearConfirmation: true,
    );

    PickedImageData? picked;
    try {
      picked = await ref.read(prescriptionImagePickerProvider).pickImage(source);
    } on ImagePickPermissionException catch (error) {
      final apiError = ApiError(
        code: 'permission_denied',
        message: error.message,
      );
      state = state.copyWith(error: apiError);
      return OcrFlowError(apiError);
    } catch (_) {
      const apiError = ApiError(
        code: 'image_pick_failed',
        message: 'Unable to open the selected image source.',
      );
      state = state.copyWith(error: apiError);
      return const OcrFlowError(apiError);
    }

    if (picked == null) {
      return const OcrFlowCancelled();
    }

    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearConfirmation: true,
    );

    try {
      final result = await ref.read(medicinesRepositoryProvider).readPrescription(
            bytes: picked.bytes,
            filename: picked.filename,
            patientId: arg.target.patientId,
          );

      if (!result.usable || result.medicine == null) {
        state = state.copyWith(isSubmitting: false);
        return OcrFlowFallbackManual(
          result.message.trim().isNotEmpty
              ? result.message
              : 'No readable text was found. Please enter the medicine manually.',
        );
      }

      upsertMedicine(result.medicine!);
      state = state.copyWith(isSubmitting: false);
      return OcrFlowReview(result);
    } on ApiError catch (error) {
      state = state.copyWith(isSubmitting: false);
      if (error.statusCode == 503 || error.code == 'ocr_unavailable') {
        return OcrFlowFallbackManual(error.message);
      }
      state = state.copyWith(error: error);
      return OcrFlowError(error);
    }
  }

  void clearFeedback() {
    state = state.copyWith(clearError: true, clearConfirmation: true);
  }
}

final walletSectionControllerProvider = AutoDisposeNotifierProviderFamily<
    WalletSectionController, WalletSectionState, WalletSectionArgs>(
  WalletSectionController.new,
);
