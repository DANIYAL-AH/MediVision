import 'package:flutter/foundation.dart';

import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// Identifies whether a Wallet request targets the signed-in patient's own
/// `/wallet/...` routes or a caregiver's `/patients/{patientId}/wallet/...` routes.
@immutable
class WalletTarget {
  const WalletTarget.own() : patientId = null;

  const WalletTarget.forPatient(String this.patientId);

  final String? patientId;

  bool get isCaregiverView => patientId != null;

  String get basePath =>
      patientId == null ? '/wallet' : '/patients/$patientId/wallet';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is WalletTarget && other.patientId == patientId;
  }

  @override
  int get hashCode => patientId.hashCode;
}

/// Non-medicine Wallet record returned by `GET /wallet/{section}` and
/// `GET /patients/{patient_id}/wallet/{section}`.
@immutable
class WalletRecord {
  const WalletRecord({
    required this.recordId,
    required this.section,
    required this.details,
    required this.hasFile,
    this.createdAt,
  });

  final String recordId;
  final WalletSection section;
  final Map<String, dynamic> details;
  final bool hasFile;
  final String? createdAt;

  String stringDetail(String key) {
    final value = details[key];
    return value is String ? value : '';
  }

  factory WalletRecord.fromJson(Map<String, dynamic> json) {
    final rawDetails = json['details'];
    return WalletRecord(
      recordId: (json['record_id'] as String?) ?? '',
      section: WalletSection.fromApi(json['section'] as String?),
      details: rawDetails is Map<String, dynamic>
          ? Map<String, dynamic>.from(rawDetails)
          : const <String, dynamic>{},
      hasFile: (json['has_file'] as bool?) ?? false,
      createdAt: json['created_at'] as String?,
    );
  }
}

/// Schedule summary attached to `MedicineOut` (`schedule` or `null`).
@immutable
class MedicineScheduleSummary {
  const MedicineScheduleSummary({
    required this.scheduleId,
    required this.times,
    required this.repeat,
    required this.paused,
  });

  final String scheduleId;
  final List<String> times;
  final String repeat;
  final bool paused;

  factory MedicineScheduleSummary.fromJson(Map<String, dynamic> json) {
    final rawTimes = json['times'];
    return MedicineScheduleSummary(
      scheduleId: (json['schedule_id'] as String?) ?? '',
      times: rawTimes is List<dynamic>
          ? rawTimes.whereType<String>().toList(growable: false)
          : const <String>[],
      repeat: (json['repeat'] as String?) ?? 'daily',
      paused: (json['paused'] as bool?) ?? false,
    );
  }
}

/// Medicine entry returned by `GET /wallet/MyMedicines` and
/// `GET /patients/{patient_id}/wallet/MyMedicines` (`MedicineOut`).
@immutable
class WalletMedicine {
  const WalletMedicine({
    required this.medicineId,
    required this.patientId,
    required this.name,
    required this.source,
    required this.status,
    this.strength,
    this.instructions,
    this.schedule,
  });

  final String medicineId;
  final String patientId;
  final String name;
  final String? strength;
  final String? instructions;
  final String source;
  final String status;
  final MedicineScheduleSummary? schedule;

  factory WalletMedicine.fromJson(Map<String, dynamic> json) {
    final rawSchedule = json['schedule'];
    return WalletMedicine(
      medicineId: (json['medicine_id'] as String?) ?? '',
      patientId: (json['patient_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      strength: json['strength'] as String?,
      instructions: json['instructions'] as String?,
      source: (json['source'] as String?) ?? 'Manual',
      status: (json['status'] as String?) ?? 'Unreviewed',
      schedule: rawSchedule is Map<String, dynamic>
          ? MedicineScheduleSummary.fromJson(rawSchedule)
          : null,
    );
  }
}

/// Per-section capability rules aligned with `SECTION_ACTIONS` in the backend.
extension WalletSectionCapabilities on WalletSection {
  bool get isMedicines => this == WalletSection.myMedicines;

  bool get isPrescriptionImages => this == WalletSection.prescriptionImages;

  bool get isEmergencyProfile => this == WalletSection.emergencyProfile;

  /// Allergies and HealthHistory are add + view only (no in-place edit).
  bool get allowsAdd =>
      this == WalletSection.allergies ||
      this == WalletSection.appointments ||
      this == WalletSection.healthHistory ||
      this == WalletSection.emergencyProfile ||
      this == WalletSection.prescriptionImages;

  bool get allowsEditInPlace =>
      this == WalletSection.appointments ||
      this == WalletSection.emergencyProfile;

  bool get allowsDelete => this == WalletSection.prescriptionImages;

  String? get requiredFieldKey {
    switch (this) {
      case WalletSection.allergies:
        return 'description';
      case WalletSection.appointments:
        return 'date_time';
      case WalletSection.healthHistory:
        return 'details';
      case WalletSection.emergencyProfile:
        return 'emergency_contact';
      case WalletSection.myMedicines:
      case WalletSection.prescriptionImages:
        return null;
    }
  }

  String get requiredFieldLabel {
    switch (this) {
      case WalletSection.allergies:
        return 'Allergy description';
      case WalletSection.appointments:
        return 'Date & time';
      case WalletSection.healthHistory:
        return 'Health history details';
      case WalletSection.emergencyProfile:
        return 'Emergency contact';
      case WalletSection.myMedicines:
      case WalletSection.prescriptionImages:
        return '';
    }
  }
}
