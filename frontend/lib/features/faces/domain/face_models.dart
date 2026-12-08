import 'package:flutter/foundation.dart';

/// Face enrolment record (`EnrolmentOut`) plus optional locally stored 128-float signature.
@immutable
class FaceEnrolment {
  const FaceEnrolment({
    required this.enrolmentId,
    required this.patientId,
    required this.name,
    required this.relationshipOrRole,
    required this.consentTime,
    this.signature,
  });

  final String enrolmentId;
  final String patientId;
  final String name;
  final String relationshipOrRole;
  final DateTime consentTime;
  final List<double>? signature;

  bool get hasSignature => signature != null && signature!.length == 128;

  FaceEnrolment copyWith({
    String? name,
    String? relationshipOrRole,
    DateTime? consentTime,
    List<double>? signature,
    bool clearSignature = false,
  }) {
    return FaceEnrolment(
      enrolmentId: enrolmentId,
      patientId: patientId,
      name: name ?? this.name,
      relationshipOrRole: relationshipOrRole ?? this.relationshipOrRole,
      consentTime: consentTime ?? this.consentTime,
      signature: clearSignature ? null : (signature ?? this.signature),
    );
  }

  factory FaceEnrolment.fromJson(Map<String, dynamic> json) {
    final rawConsent = (json['consent_time'] as String?) ?? '';
    return FaceEnrolment(
      enrolmentId: (json['enrolment_id'] as String?) ?? '',
      patientId: (json['patient_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      relationshipOrRole: (json['relationship_or_role'] as String?) ?? '',
      consentTime: DateTime.parse(rawConsent).toUtc(),
    );
  }
}

/// Response returned by `POST /enrolments/{id}/face` and `GET /enrolments/{id}/signature`.
@immutable
class FaceSignaturePayload {
  const FaceSignaturePayload({
    required this.enrolmentId,
    required this.signature,
  });

  final String enrolmentId;
  final List<double> signature;

  factory FaceSignaturePayload.fromJson(Map<String, dynamic> json) {
    final rawSig = json['signature'];
    if (rawSig is! List<dynamic>) {
      throw const FormatException('Missing face signature array.');
    }
    final parsed = rawSig
        .map((dynamic value) => (value as num).toDouble())
        .toList(growable: false);
    if (parsed.length != 128) {
      throw FormatException(
        'Expected 128-float face signature, got ${parsed.length}.',
      );
    }
    return FaceSignaturePayload(
      enrolmentId: (json['enrolment_id'] as String?) ?? '',
      signature: parsed,
    );
  }
}

/// Queued offline `DELETE /enrolments/{id}` entry stored in SQLite.
@immutable
class PendingFaceDeletion {
  const PendingFaceDeletion({
    required this.enrolmentId,
    required this.patientId,
    required this.createdAtUtc,
  });

  final String enrolmentId;
  final String patientId;
  final DateTime createdAtUtc;
}
