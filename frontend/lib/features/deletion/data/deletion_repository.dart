import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/deletion/domain/deletion_models.dart';

/// Repository for UC-15 account deletion endpoints.
class DeletionRepository {
  DeletionRepository(this._dio);

  final Dio _dio;

  /// `GET /deletion-requests` — lists the signed-in user's deletion requests.
  Future<List<DeletionRequestItem>> listDeletionRequests() async {
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>('/deletion-requests');
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(DeletionRequestItem.fromJson)
          .toList(growable: false);
    });
  }

  /// `POST /deletion-requests` — starts the 7-day deletion grace period.
  ///
  /// Returns `403 account_only` for passwordless caregiver-created phones.
  Future<DeletionRequestItem> requestDeletion() async {
    return guardApiCall(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/deletion-requests',
      );
      return DeletionRequestItem.fromJson(requireJsonMap(response.data));
    });
  }

  /// `PUT /deletion-requests/{request_id}` — cancels a `Scheduled` request (`{status: Cancelled}`).
  ///
  /// Backend returns `409 cannot_cancel` if the 7-day window has elapsed, or
  /// `422 invalid_status` for any status other than `Cancelled`.
  Future<DeletionRequestItem> updateDeletionStatus({
    required String requestId,
    DeletionStatus status = DeletionStatus.cancelled,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.put<Map<String, dynamic>>(
        '/deletion-requests/$requestId',
        data: <String, dynamic>{
          'status': status.apiValue,
        },
      );
      return DeletionRequestItem.fromJson(requireJsonMap(response.data));
    });
  }
}

final deletionRepositoryProvider = Provider<DeletionRepository>((ref) {
  return DeletionRepository(ref.watch(dioProvider));
});
