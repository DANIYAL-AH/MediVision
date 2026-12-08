import 'package:flutter/foundation.dart';

import 'package:medi_vision/features/doses/domain/dose_models.dart';

/// Push notification `data["type"]` values defined in `docs/FCM_SETUP.md`.
enum PushMessageType {
  doseUpdate('dose_update'),
  invitation('invitation'),
  scheduleSync('schedule_sync');

  const PushMessageType(this.apiValue);

  final String apiValue;

  static PushMessageType? fromData(Map<String, dynamic> data) {
    final raw = data['type'];
    if (raw is! String) {
      return null;
    }
    for (final value in PushMessageType.values) {
      if (value.apiValue == raw) {
        return value;
      }
    }
    return null;
  }
}

/// Platform-agnostic FCM message payload for foreground/background/tap handling.
@immutable
class PushMessagePayload {
  const PushMessagePayload({
    this.data = const <String, dynamic>{},
    this.title,
    this.body,
  });

  final Map<String, dynamic> data;
  final String? title;
  final String? body;

  PushMessageType? get type => PushMessageType.fromData(data);

  String? get medicineId {
    final raw = data['medicine_id'];
    return raw is String && raw.trim().isNotEmpty ? raw.trim() : null;
  }

  String? get patientId {
    final raw = data['patient_id'];
    return raw is String && raw.trim().isNotEmpty ? raw.trim() : null;
  }
}

/// In-app caregiver notification item returned by `GET /notifications`.
@immutable
class CaregiverNotificationItem {
  const CaregiverNotificationItem({
    required this.notificationId,
    required this.text,
    required this.createdAt,
    required this.patientId,
    required this.doseId,
    required this.late,
    this.status,
  });

  final String notificationId;
  final String text;
  final DateTime createdAt;
  final String patientId;
  final String doseId;
  final DoseResponseType? status;
  final bool late;

  factory CaregiverNotificationItem.fromJson(Map<String, dynamic> json) {
    final rawCreated = (json['created_at'] as String?) ?? '';
    return CaregiverNotificationItem(
      notificationId: (json['notification_id'] as String?) ?? '',
      text: (json['text'] as String?) ?? '',
      createdAt: DateTime.parse(rawCreated).toUtc(),
      patientId: (json['patient_id'] as String?) ?? '',
      doseId: (json['dose_id'] as String?) ?? '',
      status: DoseResponseType.fromApiNullable(json['status'] as String?),
      late: (json['late'] as bool?) ?? false,
    );
  }
}

/// Response returned by `PUT /notification-settings`.
@immutable
class NotificationSettingResult {
  const NotificationSettingResult({
    required this.linkId,
    required this.enabled,
  });

  final String linkId;
  final bool enabled;

  factory NotificationSettingResult.fromJson(Map<String, dynamic> json) {
    return NotificationSettingResult(
      linkId: (json['link_id'] as String?) ?? '',
      enabled: (json['enabled'] as bool?) ?? false,
    );
  }
}
