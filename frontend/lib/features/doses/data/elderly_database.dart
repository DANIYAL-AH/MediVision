import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Local SQLite database backed by `drift` for cached doses, offline dose answers,
/// and locally stored face enrolments / 128-float signatures.
class ElderlyDatabase extends GeneratedDatabase {
  ElderlyDatabase(super.executor);

  factory ElderlyDatabase.inMemory() => ElderlyDatabase(NativeDatabase.memory());

  factory ElderlyDatabase.lazyFile() {
    return ElderlyDatabase(
      LazyDatabase(() async {
        try {
          final dir = await getApplicationDocumentsDirectory();
          final file = File('${dir.path}${Platform.pathSeparator}elderly_local.sqlite');
          return NativeDatabase.createInBackground(file);
        } on MissingPluginException {
          return NativeDatabase.memory();
        }
      }),
    );
  }

  @override
  int get schemaVersion => 2;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const <TableInfo<Table, Object?>>[];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await _createDoseTables();
          await _createFaceTables();
        },
        onUpgrade: (Migrator m, int from, int to) async {
          if (from < 2) {
            await _createFaceTables();
          }
        },
      );

  Future<void> _createDoseTables() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS cached_doses (
        dose_id TEXT PRIMARY KEY NOT NULL,
        patient_id TEXT NOT NULL,
        schedule_id TEXT NOT NULL,
        medicine_id TEXT NOT NULL,
        medicine_name TEXT NOT NULL,
        strength TEXT,
        instructions TEXT,
        scheduled_time_utc TEXT NOT NULL,
        response TEXT,
        late INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_cached_doses_patient_time
      ON cached_doses (patient_id, scheduled_time_utc)
    ''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS pending_dose_responses (
        dose_id TEXT PRIMARY KEY NOT NULL,
        patient_id TEXT NOT NULL,
        response TEXT NOT NULL,
        responded_at_utc TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        error_message TEXT,
        created_at_utc TEXT NOT NULL
      )
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_pending_dose_responses_patient
      ON pending_dose_responses (patient_id, created_at_utc)
    ''');
  }

  Future<void> _createFaceTables() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS cached_face_enrolments (
        enrolment_id TEXT PRIMARY KEY NOT NULL,
        patient_id TEXT NOT NULL,
        name TEXT NOT NULL,
        relationship_or_role TEXT NOT NULL,
        consent_time_utc TEXT NOT NULL,
        signature_json TEXT
      )
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_cached_face_enrolments_patient
      ON cached_face_enrolments (patient_id, consent_time_utc)
    ''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS pending_face_deletions (
        enrolment_id TEXT PRIMARY KEY NOT NULL,
        patient_id TEXT NOT NULL,
        created_at_utc TEXT NOT NULL
      )
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_pending_face_deletions_patient
      ON pending_face_deletions (patient_id, created_at_utc)
    ''');
  }

  /// Clears all locally cached doses, offline dose answers, and face signatures/queues.
  Future<void> clearAllData() async {
    await transaction(() async {
      await customUpdate('DELETE FROM cached_doses');
      await customUpdate('DELETE FROM pending_dose_responses');
      await customUpdate('DELETE FROM cached_face_enrolments');
      await customUpdate('DELETE FROM pending_face_deletions');
    });
  }
}

final elderlyDatabaseProvider = Provider<ElderlyDatabase>((ref) {
  final db = ElderlyDatabase.lazyFile();
  ref.onDispose(db.close);
  return db;
});
