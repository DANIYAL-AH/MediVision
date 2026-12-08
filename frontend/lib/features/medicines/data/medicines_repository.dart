import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/medicines/domain/ocr_models.dart';
import 'package:medi_vision/features/medicines/domain/schedule_validator.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// Repository for UC-07 (`POST /ocr`, `PUT /medicines/{id}`, `PUT /medicines/{id}/confirm`)
/// and UC-08 (`POST /medicines`, `GET /medicines/{id}`).
class MedicinesRepository {
  MedicinesRepository(this._dio);

  final Dio _dio;

  /// `POST /ocr` multipart upload.
  ///
  /// Caregivers include `patient_id`; patients may omit it.
  Future<OcrResponse> readPrescription({
    required Uint8List bytes,
    required String filename,
    String? patientId,
  }) async {
    return guardApiCall(() async {
      final lower = filename.toLowerCase();
      final contentType = lower.endsWith('.png')
          ? DioMediaType('image', 'png')
          : DioMediaType('image', 'jpeg');

      final formData = FormData.fromMap(<String, dynamic>{
        'file': MultipartFile.fromBytes(
          bytes,
          filename: filename,
          contentType: contentType,
        ),
        if (patientId != null && patientId.isNotEmpty) 'patient_id': patientId,
      });

      final response = await _dio.post<Map<String, dynamic>>(
        '/ocr',
        data: formData,
      );
      return OcrResponse.fromJson(requireJsonMap(response.data));
    });
  }

  /// `POST /medicines` — saves a manual medicine as `source: Manual`, `status: Confirmed`.
  Future<WalletMedicine> addMedicineManually({
    required String name,
    String? strength,
    String? instructions,
    String? patientId,
  }) async {
    return guardApiCall(() async {
      final payload = <String, dynamic>{
        'name': name.trim(),
        'strength': _nullIfBlank(strength),
        'instructions': _nullIfBlank(instructions),
        if (patientId != null && patientId.isNotEmpty) 'patient_id': patientId,
      };
      final response = await _dio.post<Map<String, dynamic>>(
        '/medicines',
        data: payload,
      );
      return WalletMedicine.fromJson(requireJsonMap(response.data));
    });
  }

  /// `GET /medicines/{medicine_id}`.
  Future<WalletMedicine> getMedicine(String medicineId) async {
    return guardApiCall(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/medicines/$medicineId',
      );
      return WalletMedicine.fromJson(requireJsonMap(response.data));
    });
  }

  /// `PUT /medicines/{medicine_id}` — corrects text or edits a medicine.
  ///
  /// Editing a `Confirmed` medicine returns it to `Unreviewed` and pauses reminders.
  Future<WalletMedicine> updateMedicine({
    required String medicineId,
    required String name,
    String? strength,
    String? instructions,
  }) async {
    return guardApiCall(() async {
      final payload = <String, dynamic>{
        'name': name.trim(),
        'strength': _nullIfBlank(strength),
        'instructions': _nullIfBlank(instructions),
      };
      final response = await _dio.put<Map<String, dynamic>>(
        '/medicines/$medicineId',
        data: payload,
      );
      return WalletMedicine.fromJson(requireJsonMap(response.data));
    });
  }

  /// `PUT /medicines/{medicine_id}/confirm` — marks an `Unreviewed` medicine `Confirmed`.
  Future<WalletMedicine> confirmMedicine(String medicineId) async {
    return guardApiCall(() async {
      final response = await _dio.put<Map<String, dynamic>>(
        '/medicines/$medicineId/confirm',
      );
      return WalletMedicine.fromJson(requireJsonMap(response.data));
    });
  }

  /// `POST /medicines/{medicine_id}/schedule` — sets reminder times and repeat
  /// (`times`: 1..12 `HH:MM`, `repeat`: `daily` or `days:1,3,5`).
  ///
  /// Backend requires `status == Confirmed`; returns `409 not_confirmed` otherwise.
  Future<WalletMedicine> setSchedule({
    required String medicineId,
    required List<String> times,
    required String repeat,
  }) async {
    final normalizedTimes = ScheduleValidator.normalizeTimes(times);
    if (!ScheduleValidator.isValidRepeat(repeat)) {
      throw FormatException(
        'repeat must be daily or days:1,3,5: $repeat',
      );
    }

    return guardApiCall(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/medicines/$medicineId/schedule',
        data: <String, dynamic>{
          'times': normalizedTimes,
          'repeat': repeat.trim(),
        },
      );
      return WalletMedicine.fromJson(requireJsonMap(response.data));
    });
  }

  static String? _nullIfBlank(String? value) {
    if (value == null) {
      return null;
    }
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

final medicinesRepositoryProvider = Provider<MedicinesRepository>((ref) {
  return MedicinesRepository(ref.watch(dioProvider));
});
