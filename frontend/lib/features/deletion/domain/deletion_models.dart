import 'package:flutter/foundation.dart';

/// Exact backend `DeletionStatus` values (`UC-15`).
enum DeletionStatus {
  submitted('Submitted', 'Submitted'),
  scheduled('Scheduled', 'Scheduled'),
  cancelled('Cancelled', 'Cancelled'),
  completed('Completed', 'Completed');

  const DeletionStatus(this.apiValue, this.label);

  final String apiValue;
  final String label;

  bool get isActiveGracePeriod => this == scheduled || this == submitted;

  static DeletionStatus fromApi(String? value) {
    for (final status in DeletionStatus.values) {
      if (status.apiValue == value) {
        return status;
      }
    }
    throw FormatException('Unknown deletion status: $value');
  }
}

/// Account deletion request payload matching backend `DeletionOut`.
@immutable
class DeletionRequestItem {
  const DeletionRequestItem({
    required this.requestId,
    required this.status,
    required this.submittedAt,
    required this.scheduledFor,
  });

  final String requestId;
  final DeletionStatus status;
  final DateTime submittedAt;
  final DateTime scheduledFor;

  factory DeletionRequestItem.fromJson(Map<String, dynamic> json) {
    final rawSubmitted = (json['submitted_at'] as String?) ?? '';
    final rawScheduled = (json['scheduled_for'] as String?) ?? '';
    return DeletionRequestItem(
      requestId: (json['request_id'] as String?) ?? '',
      status: DeletionStatus.fromApi(json['status'] as String?),
      submittedAt: DateTime.parse(rawSubmitted).toUtc(),
      scheduledFor: DateTime.parse(rawScheduled).toUtc(),
    );
  }
}
