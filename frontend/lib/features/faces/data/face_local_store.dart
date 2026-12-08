import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/domain/dose_sync_policy.dart';
import 'package:medi_vision/features/faces/domain/face_models.dart';

/// Drift-backed SQLite store for enrolled people's 128-float face signatures
/// and offline-queued `DELETE /enrolments/{id}` removals.
class FaceLocalStore {
  FaceLocalStore(this._db);

  final ElderlyDatabase _db;

  Future<List<FaceEnrolment>> getEnrolments(String patientId) async {
    final rows = await _db.customSelect(
      '''
      SELECT enrolment_id, patient_id, name, relationship_or_role,
             consent_time_utc, signature_json
      FROM cached_face_enrolments
      WHERE patient_id = ?
        AND enrolment_id NOT IN (
          SELECT enrolment_id FROM pending_face_deletions WHERE patient_id = ?
        )
      ORDER BY consent_time_utc DESC, name ASC
      ''',
      variables: <Variable<Object>>[
        Variable.withString(patientId),
        Variable.withString(patientId),
      ],
    ).get();

    return rows.map(_mapEnrolmentRow).toList(growable: false);
  }

  Future<void> upsertEnrolment(FaceEnrolment enrolment) async {
    final encodedSig =
        enrolment.signature == null ? null : jsonEncode(enrolment.signature);
    if (encodedSig != null) {
      await _db.customInsert(
        '''
        INSERT OR REPLACE INTO cached_face_enrolments (
          enrolment_id, patient_id, name, relationship_or_role,
          consent_time_utc, signature_json
        ) VALUES (?, ?, ?, ?, ?, ?)
        ''',
        variables: <Variable<Object>>[
          Variable.withString(enrolment.enrolmentId),
          Variable.withString(enrolment.patientId),
          Variable.withString(enrolment.name),
          Variable.withString(enrolment.relationshipOrRole),
          Variable.withString(formatUtcIso8601(enrolment.consentTime)),
          Variable.withString(encodedSig),
        ],
      );
      return;
    }

    await _db.customInsert(
      '''
      INSERT INTO cached_face_enrolments (
        enrolment_id, patient_id, name, relationship_or_role,
        consent_time_utc, signature_json
      ) VALUES (?, ?, ?, ?, ?, NULL)
      ON CONFLICT(enrolment_id) DO UPDATE SET
        patient_id = excluded.patient_id,
        name = excluded.name,
        relationship_or_role = excluded.relationship_or_role,
        consent_time_utc = excluded.consent_time_utc
      ''',
      variables: <Variable<Object>>[
        Variable.withString(enrolment.enrolmentId),
        Variable.withString(enrolment.patientId),
        Variable.withString(enrolment.name),
        Variable.withString(enrolment.relationshipOrRole),
        Variable.withString(formatUtcIso8601(enrolment.consentTime)),
      ],
    );
  }

  Future<void> saveSignature(
    String enrolmentId,
    List<double> signature,
  ) async {
    await _db.customUpdate(
      '''
      UPDATE cached_face_enrolments
      SET signature_json = ?
      WHERE enrolment_id = ?
      ''',
      variables: <Variable<Object>>[
        Variable.withString(jsonEncode(signature)),
        Variable.withString(enrolmentId),
      ],
    );
  }

  Future<void> deleteLocalEnrolment(String enrolmentId) async {
    await _db.customUpdate(
      'DELETE FROM cached_face_enrolments WHERE enrolment_id = ?',
      variables: <Variable<Object>>[Variable.withString(enrolmentId)],
    );
  }

  /// Purges local SQLite rows for [patientId] whose `enrolment_id` is no longer in [activeIds].
  Future<void> deleteMissingEnrolments(
    String patientId,
    Set<String> activeIds,
  ) async {
    await _db.transaction(() async {
      final rows = await _db.customSelect(
        'SELECT enrolment_id FROM cached_face_enrolments WHERE patient_id = ?',
        variables: <Variable<Object>>[Variable.withString(patientId)],
      ).get();

      for (final row in rows) {
        final id = row.read<String>('enrolment_id');
        if (!activeIds.contains(id)) {
          await _db.customUpdate(
            'DELETE FROM cached_face_enrolments WHERE enrolment_id = ?',
            variables: <Variable<Object>>[Variable.withString(id)],
          );
        }
      }
    });
  }

  Future<void> enqueuePendingDeletion({
    required String enrolmentId,
    required String patientId,
  }) async {
    final createdUtc = formatUtcIso8601(DateTime.now().toUtc());
    await _db.customInsert(
      '''
      INSERT OR REPLACE INTO pending_face_deletions (
        enrolment_id, patient_id, created_at_utc
      ) VALUES (?, ?, ?)
      ''',
      variables: <Variable<Object>>[
        Variable.withString(enrolmentId),
        Variable.withString(patientId),
        Variable.withString(createdUtc),
      ],
    );
  }

  Future<List<PendingFaceDeletion>> getPendingDeletions(String patientId) async {
    final rows = await _db.customSelect(
      '''
      SELECT enrolment_id, patient_id, created_at_utc
      FROM pending_face_deletions
      WHERE patient_id = ?
      ORDER BY created_at_utc ASC
      ''',
      variables: <Variable<Object>>[Variable.withString(patientId)],
    ).get();

    return rows
        .map(
          (QueryRow row) => PendingFaceDeletion(
            enrolmentId: row.read<String>('enrolment_id'),
            patientId: row.read<String>('patient_id'),
            createdAtUtc:
                DateTime.parse(row.read<String>('created_at_utc')).toUtc(),
          ),
        )
        .toList(growable: false);
  }

  Future<void> removePendingDeletion(String enrolmentId) async {
    await _db.customUpdate(
      'DELETE FROM pending_face_deletions WHERE enrolment_id = ?',
      variables: <Variable<Object>>[Variable.withString(enrolmentId)],
    );
  }

  FaceEnrolment _mapEnrolmentRow(QueryRow row) {
    final rawSigJson = row.readNullable<String>('signature_json');
    List<double>? signature;
    if (rawSigJson != null && rawSigJson.isNotEmpty) {
      final decoded = jsonDecode(rawSigJson);
      if (decoded is List<dynamic>) {
        signature = decoded
            .map((dynamic value) => (value as num).toDouble())
            .toList(growable: false);
      }
    }

    return FaceEnrolment(
      enrolmentId: row.read<String>('enrolment_id'),
      patientId: row.read<String>('patient_id'),
      name: row.read<String>('name'),
      relationshipOrRole: row.read<String>('relationship_or_role'),
      consentTime:
          DateTime.parse(row.read<String>('consent_time_utc')).toUtc(),
      signature: signature,
    );
  }
}

final faceLocalStoreProvider = Provider<FaceLocalStore>((ref) {
  return FaceLocalStore(ref.watch(elderlyDatabaseProvider));
});
