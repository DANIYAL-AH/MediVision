import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/faces/domain/face_models.dart';

/// Repository for UC-13 / UC-14 face enrolment and signature backup endpoints.
///
/// Recognition runs exclusively on the phone (`FR-37`, `SEC-07`); there is no
/// `/recognise` endpoint here.
class FacesRepository {
  FacesRepository(this._dio);

  final Dio _dio;

  /// `POST /enrolments` — records explicit consent before any face photo is captured (`FR-33`).
  Future<FaceEnrolment> createEnrolment({
    String? patientId,
    required String name,
    required String relationshipOrRole,
    required bool consentGiven,
    String? consentedBy,
  }) async {
    return guardApiCall(() async {
      final trimmedConsentedBy = consentedBy?.trim();
      final response = await _dio.post<Map<String, dynamic>>(
        '/enrolments',
        data: <String, dynamic>{
          'patient_id': patientId,
          'name': name.trim(),
          'relationship_or_role': relationshipOrRole.trim(),
          'consent_given': consentGiven,
          'consented_by': (trimmedConsentedBy == null || trimmedConsentedBy.isEmpty)
              ? null
              : trimmedConsentedBy,
        },
      );
      return FaceEnrolment.fromJson(requireJsonMap(response.data));
    });
  }

  /// `POST /enrolments/{enrolment_id}/face` — uploads JPEG/PNG bytes and returns the 128-float signature.
  Future<FaceSignaturePayload> uploadFace({
    required String enrolmentId,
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
      final response = await _dio.post<Map<String, dynamic>>(
        '/enrolments/$enrolmentId/face',
        data: formData,
      );
      return FaceSignaturePayload.fromJson(requireJsonMap(response.data));
    });
  }

  /// `GET /enrolments` — lists completed face enrolments for the patient or caregiver-created profile.
  Future<List<FaceEnrolment>> listEnrolments({String? patientId}) async {
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>(
        '/enrolments',
        queryParameters: (patientId != null && patientId.isNotEmpty)
            ? <String, dynamic>{'patient_id': patientId}
            : null,
      );
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(FaceEnrolment.fromJson)
          .toList(growable: false);
    });
  }

  /// `GET /enrolments/{enrolment_id}/signature` — downloads the 128-float signature backup (`D-17`).
  Future<FaceSignaturePayload> restoreSignature(String enrolmentId) async {
    return guardApiCall(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/enrolments/$enrolmentId/signature',
      );
      return FaceSignaturePayload.fromJson(requireJsonMap(response.data));
    });
  }

  /// `DELETE /enrolments/{enrolment_id}` — idempotent removal of enrolment and encrypted backup (`FR-36`).
  Future<void> deleteEnrolment(String enrolmentId) async {
    await guardApiCall<void>(() async {
      await _dio.delete<void>('/enrolments/$enrolmentId');
    });
  }
}

final facesRepositoryProvider = Provider<FacesRepository>((ref) {
  return FacesRepository(ref.watch(dioProvider));
});
