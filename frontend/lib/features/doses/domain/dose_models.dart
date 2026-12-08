import 'package:flutter/foundation.dart';

/// Dose response values defined by the backend (`DoseStatus`).
enum DoseResponseType {
  taken('Taken', 'Taken'),
  skipped('Skipped', 'Skipped'),
  notConfirmed('NotConfirmed', 'Not Confirmed');

  const DoseResponseType(this.apiValue, this.label);

  final String apiValue;
  final String label;

  /// Only `Taken` and `Skipped` may ever be sent by the patient phone.
  bool get isPatientAnswer => this == taken || this == skipped;

  static DoseResponseType? fromApiNullable(String? value) {
    if (value == null) {
      return null;
    }
    for (final item in DoseResponseType.values) {
      if (item.apiValue == value) {
        return item;
      }
    }
    throw FormatException('Unknown dose status: $value');
  }
}

/// Dose record returned by `GET /doses` and `GET /patients/{patient_id}/doses` (`DoseOut`).
@immutable
class DoseItem {
  const DoseItem({
    required this.doseId,
    required this.scheduleId,
    required this.medicineId,
    required this.medicineName,
    required this.scheduledTime,
    required this.late,
    this.strength,
    this.instructions,
    this.response,
  });

  final String doseId;
  final String scheduleId;
  final String medicineId;
  final String medicineName;
  final String? strength;
  final String? instructions;
  final DateTime scheduledTime;
  final DoseResponseType? response;
  final bool late;

  DoseItem copyWith({
    DoseResponseType? response,
    bool clearResponse = false,
    bool? late,
  }) {
    return DoseItem(
      doseId: doseId,
      scheduleId: scheduleId,
      medicineId: medicineId,
      medicineName: medicineName,
      strength: strength,
      instructions: instructions,
      scheduledTime: scheduledTime,
      response: clearResponse ? null : (response ?? this.response),
      late: late ?? this.late,
    );
  }

  factory DoseItem.fromJson(Map<String, dynamic> json) {
    final rawTime = (json['scheduled_time'] as String?) ?? '';
    return DoseItem(
      doseId: (json['dose_id'] as String?) ?? '',
      scheduleId: (json['schedule_id'] as String?) ?? '',
      medicineId: (json['medicine_id'] as String?) ?? '',
      medicineName: (json['medicine_name'] as String?) ?? '',
      strength: json['strength'] as String?,
      instructions: json['instructions'] as String?,
      scheduledTime: DateTime.parse(rawTime).toUtc(),
      response: DoseResponseType.fromApiNullable(json['response'] as String?),
      late: (json['late'] as bool?) ?? false,
    );
  }
}

/// Queue item status in SQLite (`pending_dose_responses`).
enum PendingSyncStatus {
  pending('pending'),
  blockedTooEarly('blocked_too_early'),
  blockedFutureTime('blocked_future_time');

  const PendingSyncStatus(this.storageValue);

  final String storageValue;

  static PendingSyncStatus fromStorage(String? value) {
    for (final status in PendingSyncStatus.values) {
      if (status.storageValue == value) {
        return status;
      }
    }
    return PendingSyncStatus.pending;
  }
}

/// Offline queued answer stored in Drift SQLite (`dose_id`, `response`, `responded_at`).
@immutable
class PendingDoseResponse {
  const PendingDoseResponse({
    required this.doseId,
    required this.patientId,
    required this.response,
    required this.respondedAtUtc,
    required this.status,
    required this.createdAtUtc,
    this.errorMessage,
  });

  final String doseId;
  final String patientId;
  final DoseResponseType response;
  final DateTime respondedAtUtc;
  final PendingSyncStatus status;
  final String? errorMessage;
  final DateTime createdAtUtc;
}
