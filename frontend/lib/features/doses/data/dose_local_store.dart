import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/domain/dose_sync_policy.dart';

/// Drift-backed local cache for upcoming/recent doses and offline response queue.
class DoseLocalStore {
  DoseLocalStore(this._db);

  final ElderlyDatabase _db;

  Future<void> replaceCachedDoses(
    String patientId,
    List<DoseItem> doses,
  ) async {
    await _db.transaction(() async {
      await _db.customUpdate(
        'DELETE FROM cached_doses WHERE patient_id = ?',
        variables: <Variable<Object>>[Variable.withString(patientId)],
      );
      for (final dose in doses) {
        await _insertOrReplaceDose(patientId, dose);
      }
    });
  }

  Future<void> upsertCachedDose(String patientId, DoseItem dose) async {
    await _insertOrReplaceDose(patientId, dose);
  }

  Future<void> _insertOrReplaceDose(String patientId, DoseItem dose) async {
    await _db.customInsert(
      '''
      INSERT OR REPLACE INTO cached_doses (
        dose_id, patient_id, schedule_id, medicine_id, medicine_name,
        strength, instructions, scheduled_time_utc, response, late
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      variables: <Variable<Object>>[
        Variable.withString(dose.doseId),
        Variable.withString(patientId),
        Variable.withString(dose.scheduleId),
        Variable.withString(dose.medicineId),
        Variable.withString(dose.medicineName),
        Variable<String>(dose.strength),
        Variable<String>(dose.instructions),
        Variable.withString(formatUtcIso8601(dose.scheduledTime)),
        Variable<String>(dose.response?.apiValue),
        Variable.withInt(dose.late ? 1 : 0),
      ],
    );
  }

  Future<List<DoseItem>> getCachedDoses(String patientId) async {
    final rows = await _db.customSelect(
      '''
      SELECT dose_id, schedule_id, medicine_id, medicine_name,
             strength, instructions, scheduled_time_utc, response, late
      FROM cached_doses
      WHERE patient_id = ?
      ORDER BY scheduled_time_utc ASC
      ''',
      variables: <Variable<Object>>[Variable.withString(patientId)],
    ).get();

    return rows.map(_mapDoseRow).toList(growable: false);
  }

  Future<void> enqueueResponse({
    required String doseId,
    required String patientId,
    required DoseResponseType response,
    required DateTime respondedAt,
  }) async {
    if (!isValidOutgoingDoseResponse(response)) {
      throw ArgumentError.value(
        response,
        'response',
        'Only Taken or Skipped may be queued by the patient phone.',
      );
    }

    final respondedUtc = formatUtcIso8601(respondedAt);
    final createdUtc = formatUtcIso8601(DateTime.now().toUtc());

    await _db.customInsert(
      '''
      INSERT OR REPLACE INTO pending_dose_responses (
        dose_id, patient_id, response, responded_at_utc, status, error_message, created_at_utc
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      variables: <Variable<Object>>[
        Variable.withString(doseId),
        Variable.withString(patientId),
        Variable.withString(response.apiValue),
        Variable.withString(respondedUtc),
        Variable.withString(PendingSyncStatus.pending.storageValue),
        const Variable<String>(null),
        Variable.withString(createdUtc),
      ],
    );
  }

  Future<List<PendingDoseResponse>> getPendingResponses(
    String patientId,
  ) async {
    final rows = await _db.customSelect(
      '''
      SELECT dose_id, patient_id, response, responded_at_utc, status, error_message, created_at_utc
      FROM pending_dose_responses
      WHERE patient_id = ?
      ORDER BY created_at_utc ASC
      ''',
      variables: <Variable<Object>>[Variable.withString(patientId)],
    ).get();

    return rows.map(_mapPendingRow).toList(growable: false);
  }

  Future<List<PendingDoseResponse>> getRetryablePendingResponses(
    String patientId,
  ) async {
    final rows = await _db.customSelect(
      '''
      SELECT dose_id, patient_id, response, responded_at_utc, status, error_message, created_at_utc
      FROM pending_dose_responses
      WHERE patient_id = ? AND status = ?
      ORDER BY created_at_utc ASC
      ''',
      variables: <Variable<Object>>[
        Variable.withString(patientId),
        Variable.withString(PendingSyncStatus.pending.storageValue),
      ],
    ).get();

    return rows.map(_mapPendingRow).toList(growable: false);
  }

  Future<void> markPendingBlocked({
    required String doseId,
    required PendingSyncStatus status,
    required String errorMessage,
  }) async {
    await _db.customUpdate(
      '''
      UPDATE pending_dose_responses
      SET status = ?, error_message = ?
      WHERE dose_id = ?
      ''',
      variables: <Variable<Object>>[
        Variable.withString(status.storageValue),
        Variable.withString(errorMessage),
        Variable.withString(doseId),
      ],
    );
  }

  Future<void> removePendingResponse(String doseId) async {
    await _db.customUpdate(
      'DELETE FROM pending_dose_responses WHERE dose_id = ?',
      variables: <Variable<Object>>[Variable.withString(doseId)],
    );
  }

  DoseItem _mapDoseRow(QueryRow row) {
    return DoseItem(
      doseId: row.read<String>('dose_id'),
      scheduleId: row.read<String>('schedule_id'),
      medicineId: row.read<String>('medicine_id'),
      medicineName: row.read<String>('medicine_name'),
      strength: row.readNullable<String>('strength'),
      instructions: row.readNullable<String>('instructions'),
      scheduledTime:
          DateTime.parse(row.read<String>('scheduled_time_utc')).toUtc(),
      response: DoseResponseType.fromApiNullable(
        row.readNullable<String>('response'),
      ),
      late: row.read<int>('late') == 1,
    );
  }

  PendingDoseResponse _mapPendingRow(QueryRow row) {
    final rawResponse = row.read<String>('response');
    final parsedResponse =
        DoseResponseType.fromApiNullable(rawResponse) ?? DoseResponseType.taken;
    return PendingDoseResponse(
      doseId: row.read<String>('dose_id'),
      patientId: row.read<String>('patient_id'),
      response: parsedResponse,
      respondedAtUtc:
          DateTime.parse(row.read<String>('responded_at_utc')).toUtc(),
      status: PendingSyncStatus.fromStorage(row.read<String>('status')),
      errorMessage: row.readNullable<String>('error_message'),
      createdAtUtc:
          DateTime.parse(row.read<String>('created_at_utc')).toUtc(),
    );
  }
}

final doseLocalStoreProvider = Provider<DoseLocalStore>((ref) {
  return DoseLocalStore(ref.watch(elderlyDatabaseProvider));
});
