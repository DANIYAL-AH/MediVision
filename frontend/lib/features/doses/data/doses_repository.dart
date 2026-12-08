import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/domain/dose_sync_policy.dart';

/// Repository for UC-10 patient doses (`GET /doses`, `POST /doses/{id}/status`)
/// and caregiver dose viewing (`GET /patients/{patient_id}/doses`).
class DosesRepository {
  DosesRepository(this._dio);

  final Dio _dio;

  /// `GET /doses?days=2` for the signed-in patient phone (`days` clamped `1..14`).
  Future<List<DoseItem>> listOwnDoses({int days = 2}) async {
    final clampedDays = days.clamp(1, 14);
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>(
        '/doses',
        queryParameters: <String, dynamic>{'days': clampedDays},
      );
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(DoseItem.fromJson)
          .toList(growable: false);
    });
  }

  /// `GET /patients/{patient_id}/doses?days=2` for a caregiver with View on MyMedicines
  /// or creator (`days` clamped `1..14`).
  Future<List<DoseItem>> listPatientDoses({
    required String patientId,
    int days = 2,
  }) async {
    final clampedDays = days.clamp(1, 14);
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>(
        '/patients/$patientId/doses',
        queryParameters: <String, dynamic>{'days': clampedDays},
      );
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(DoseItem.fromJson)
          .toList(growable: false);
    });
  }

  /// `POST /doses/{dose_id}/status` — patient phone only.
  ///
  /// Only `Taken` or `Skipped` may be sent; `responded_at` is formatted in UTC ISO-8601.
  Future<DoseItem> recordDoseStatus({
    required String doseId,
    required DoseResponseType response,
    required DateTime respondedAt,
  }) async {
    if (!isValidOutgoingDoseResponse(response)) {
      throw ArgumentError.value(
        response,
        'response',
        'The phone must not send NotConfirmed.',
      );
    }

    return guardApiCall(() async {
      final result = await _dio.post<Map<String, dynamic>>(
        '/doses/$doseId/status',
        data: <String, dynamic>{
          'response': response.apiValue,
          'responded_at': formatUtcIso8601(respondedAt),
        },
      );
      return DoseItem.fromJson(requireJsonMap(result.data));
    });
  }
}

final dosesRepositoryProvider = Provider<DosesRepository>((ref) {
  return DosesRepository(ref.watch(dioProvider));
});
