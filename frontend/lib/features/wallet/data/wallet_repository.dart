import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// Repository for patient (`/wallet/...`) and caregiver (`/patients/{id}/wallet/...`)
/// Personal Health Wallet endpoints.
class WalletRepository {
  WalletRepository(this._dio);

  final Dio _dio;

  /// `GET /wallet/{section}` or `GET /patients/{patient_id}/wallet/{section}`
  /// for non-medicine sections.
  Future<List<WalletRecord>> listSectionRecords({
    required WalletTarget target,
    required WalletSection section,
  }) async {
    assert(section != WalletSection.myMedicines);
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>(
        '${target.basePath}/${section.apiValue}',
      );
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(WalletRecord.fromJson)
          .toList(growable: false);
    });
  }

  /// `GET /wallet/MyMedicines` or `GET /patients/{patient_id}/wallet/MyMedicines`.
  Future<List<WalletMedicine>> listMedicines({
    required WalletTarget target,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>(
        '${target.basePath}/${WalletSection.myMedicines.apiValue}',
      );
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(WalletMedicine.fromJson)
          .toList(growable: false);
    });
  }

  /// `PUT /wallet/{section}` or `PUT /patients/{patient_id}/wallet/{section}`.
  ///
  /// Never calls `PUT` for `MyMedicines` or `PrescriptionImages` (`400 wrong_route`).
  /// For `EmergencyProfile`, `record_id` is omitted so the API updates the single profile.
  Future<WalletRecord> putSectionRecord({
    required WalletTarget target,
    required WalletSection section,
    String? recordId,
    required Map<String, dynamic> details,
  }) async {
    if (section == WalletSection.myMedicines ||
        section == WalletSection.prescriptionImages) {
      throw ArgumentError.value(
        section,
        'section',
        'PUT is not allowed for MyMedicines or PrescriptionImages.',
      );
    }

    return guardApiCall(() async {
      final payload = <String, dynamic>{
        if (!section.isEmergencyProfile) 'record_id': recordId,
        'details': details,
      };
      final response = await _dio.put<Map<String, dynamic>>(
        '${target.basePath}/${section.apiValue}',
        data: payload,
      );
      return WalletRecord.fromJson(requireJsonMap(response.data));
    });
  }

  /// `PUT /wallet/PrescriptionImages` or `PUT /patients/{patient_id}/wallet/PrescriptionImages`.
  Future<String> uploadPrescriptionImage({
    required WalletTarget target,
    required Uint8List bytes,
    required String filename,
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
      });
      final response = await _dio.put<Map<String, dynamic>>(
        '${target.basePath}/${WalletSection.prescriptionImages.apiValue}',
        data: formData,
      );
      final map = requireJsonMap(response.data);
      return (map['record_id'] as String?) ?? '';
    });
  }

  /// `GET .../PrescriptionImages/{record_id}/file` — downloads protected image bytes.
  Future<Uint8List> downloadPrescriptionImageBytes({
    required WalletTarget target,
    required String recordId,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.get<List<int>>(
        '${target.basePath}/${WalletSection.prescriptionImages.apiValue}/$recordId/file',
        options: Options(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (data == null) {
        throw const ApiError(
          code: 'invalid_response',
          message: 'Unexpected empty file response from server.',
        );
      }
      return Uint8List.fromList(data);
    });
  }

  /// `DELETE .../PrescriptionImages/{record_id}` — deletes one prescription image.
  Future<void> deletePrescriptionImage({
    required WalletTarget target,
    required String recordId,
  }) async {
    await guardApiCall<void>(() async {
      await _dio.delete<void>(
        '${target.basePath}/${WalletSection.prescriptionImages.apiValue}/$recordId',
      );
    });
  }
}

final walletRepositoryProvider = Provider<WalletRepository>((ref) {
  return WalletRepository(ref.watch(dioProvider));
});
