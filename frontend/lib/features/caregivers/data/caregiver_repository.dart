import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// Repository for UC-04 and UC-05 caregiver link and permission endpoints.
class CaregiverRepository {
  CaregiverRepository(this._dio);

  final Dio _dio;

  /// `GET /links` — returns Pending, Active, and Expired links for the current user.
  Future<List<CaregiverLink>> listLinks() async {
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>('/links');
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(CaregiverLink.fromJson)
          .toList(growable: false);
    });
  }

  /// `POST /links` — invites a registered caregiver by email.
  Future<CaregiverLink> inviteCaregiver({
    required String caregiverEmail,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/links',
        data: <String, dynamic>{
          'caregiver_email': caregiverEmail.trim(),
        },
      );
      return CaregiverLink.fromJson(requireJsonMap(response.data));
    });
  }

  /// `PUT /links/{link_id}` — updates link status (`Cancelled`, `Revoked`, `Active`, `Declined`).
  Future<CaregiverLink> updateLinkStatus({
    required String linkId,
    required LinkStatus status,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.put<Map<String, dynamic>>(
        '/links/$linkId',
        data: <String, dynamic>{
          'status': status.apiValue,
        },
      );
      return CaregiverLink.fromJson(requireJsonMap(response.data));
    });
  }

  /// `PUT /links/{link_id}/permissions` — updates per-section view/edit permissions.
  ///
  /// Enforces Edit-implies-View (`can_view: true` whenever `can_edit: true`).
  Future<CaregiverLink> updatePermissions({
    required String linkId,
    required List<SectionPermission> permissions,
  }) async {
    return guardApiCall(() async {
      final normalizedPayload = permissions
          .map((SectionPermission item) => item.toJson())
          .toList(growable: false);

      final response = await _dio.put<Map<String, dynamic>>(
        '/links/$linkId/permissions',
        data: <String, dynamic>{
          'permissions': normalizedPayload,
        },
      );
      return CaregiverLink.fromJson(requireJsonMap(response.data));
    });
  }

  /// `GET /patients` — lists active linked patients and caregiver-created profiles.
  Future<List<PatientSummary>> listPatients() async {
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>('/patients');
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(PatientSummary.fromListJson)
          .toList(growable: false);
    });
  }

  /// `POST /patient-profiles` — creates a caregiver-managed patient profile.
  Future<PatientSummary> createPatientProfile({
    required String name,
    String? dateOfBirth,
    required List<AppFeature> features,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/patient-profiles',
        data: <String, dynamic>{
          'name': name.trim(),
          'date_of_birth': dateOfBirth,
          'features': features
              .map((AppFeature f) => f.apiValue)
              .toList(growable: false),
        },
      );
      return PatientSummary.fromCreatedJson(requireJsonMap(response.data));
    });
  }

  /// `PUT /patient-profiles/{patient_id}/features` — updates enabled modules.
  Future<Map<String, bool>> updatePatientFeatures({
    required String patientId,
    required List<AppFeature> features,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.put<Map<String, dynamic>>(
        '/patient-profiles/$patientId/features',
        data: <String, dynamic>{
          'features': features
              .map((AppFeature f) => f.apiValue)
              .toList(growable: false),
        },
      );
      final data = requireJsonMap(response.data);
      return <String, bool>{
        for (final entry in data.entries)
          if (entry.value is bool) entry.key: entry.value as bool,
      };
    });
  }

  /// `PUT /patients/{patient_id}/profile` — updates a created patient's details.
  Future<AuthUser> updateCreatedPatientProfile({
    required String patientId,
    String? name,
    String? dateOfBirth,
    String? timezone,
  }) async {
    return guardApiCall(() async {
      final payload = <String, dynamic>{};
      if (name != null) {
        payload['name'] = name.trim();
      }
      if (dateOfBirth != null) {
        payload['date_of_birth'] = dateOfBirth;
      }
      if (timezone != null) {
        payload['timezone'] = timezone.trim();
      }
      final response = await _dio.put<Map<String, dynamic>>(
        '/patients/$patientId/profile',
        data: payload,
      );
      return AuthUser.fromJson(requireJsonMap(response.data));
    });
  }

  /// `DELETE /patient-profiles/{patient_id}` — permanently removes a created profile.
  Future<void> deletePatientProfile({
    required String patientId,
  }) async {
    await guardApiCall<void>(() async {
      await _dio.delete<void>('/patient-profiles/$patientId');
    });
  }

  /// `POST /pairing-codes` — generates a one-time 10-minute pairing code.
  Future<PairingCodeInfo> createPairingCode({
    required String patientId,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/pairing-codes',
        data: <String, dynamic>{
          'patient_id': patientId,
        },
      );
      return PairingCodeInfo.fromJson(requireJsonMap(response.data));
    });
  }
}

final caregiverRepositoryProvider = Provider<CaregiverRepository>((ref) {
  return CaregiverRepository(ref.watch(dioProvider));
});
