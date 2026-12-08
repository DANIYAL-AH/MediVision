import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import 'package:medi_vision/features/doses/data/dose_local_store.dart';
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/domain/dose_sync_policy.dart';
import 'package:medi_vision/features/medicines/domain/schedule_validator.dart';

DoseItem _makeDose({
  String doseId = 'dose-1',
  String medicineName = 'Metformin',
  DateTime? scheduledTime,
  DoseResponseType? response,
  bool late = false,
}) {
  return DoseItem(
    doseId: doseId,
    scheduleId: 'sched-1',
    medicineId: 'med-1',
    medicineName: medicineName,
    strength: '500 mg',
    instructions: 'After breakfast',
    scheduledTime: scheduledTime ?? DateTime.utc(2026, 12, 7, 8, 0),
    response: response,
    late: late,
  );
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('UC-10 Pure Sync Decisions (dose_sync_policy)', () {
    test('200 OK (including idempotent already Taken/Skipped) removes from queue', () {
      final takenDose = _makeDose(response: DoseResponseType.taken);
      final decision = decideDoseSyncOutcome(
        statusCode: 200,
        updatedDose: takenDose,
      );

      expect(decision.action, DoseSyncAction.removeFromQueue);
      expect(decision.shouldRetry, isFalse);
      expect(decision.shouldRefreshDoses, isFalse);
      expect(decision.updatedDose, takenDose);
    });

    test('409 too_early shows "This dose is not due yet." and does not retry', () {
      final decision = decideDoseSyncOutcome(
        statusCode: 409,
        errorCode: 'too_early',
        errorMessage: 'Too early from API',
      );

      expect(decision.action, DoseSyncAction.holdDoNotRetry);
      expect(decision.shouldRetry, isFalse);
      expect(decision.shouldRefreshDoses, isFalse);
      expect(decision.message, 'This dose is not due yet.');
      expect(decision.blockedStatus, PendingSyncStatus.blockedTooEarly);
    });

    test('409 too_late drops queued answer and refreshes GET /doses', () {
      final decision = decideDoseSyncOutcome(
        statusCode: 409,
        errorCode: 'too_late',
        errorMessage: 'Next dose is already due.',
      );

      expect(decision.action, DoseSyncAction.dropAndRefresh);
      expect(decision.shouldRetry, isFalse);
      expect(decision.shouldRefreshDoses, isTrue);
      expect(decision.message, 'Next dose is already due.');
    });

    test('422 future_time shows the API message and does not loop forever', () {
      final decision = decideDoseSyncOutcome(
        statusCode: 422,
        errorCode: 'future_time',
        errorMessage: 'responded_at cannot be more than 5 minutes in the future.',
      );

      expect(decision.action, DoseSyncAction.holdDoNotRetry);
      expect(decision.shouldRetry, isFalse);
      expect(decision.shouldRefreshDoses, isFalse);
      expect(
        decision.message,
        'responded_at cannot be more than 5 minutes in the future.',
      );
      expect(decision.blockedStatus, PendingSyncStatus.blockedFutureTime);
    });

    test('422 window_open removes invalid NotConfirmed item and never retries', () {
      expect(isValidOutgoingDoseResponse(DoseResponseType.taken), isTrue);
      expect(isValidOutgoingDoseResponse(DoseResponseType.skipped), isTrue);
      expect(
        isValidOutgoingDoseResponse(DoseResponseType.notConfirmed),
        isFalse,
      );

      final decision = decideDoseSyncOutcome(
        statusCode: 422,
        errorCode: 'window_open',
        errorMessage: 'Cannot send NotConfirmed while window is open.',
      );

      expect(decision.action, DoseSyncAction.removeFromQueue);
      expect(decision.shouldRetry, isFalse);
      expect(decision.shouldRefreshDoses, isFalse);
    });

    test('network_error, timeout, and 5xx stay pending and retry when online', () {
      for (final outcome in <DoseSyncDecision>[
        decideDoseSyncOutcome(statusCode: null, errorCode: 'network_error'),
        decideDoseSyncOutcome(statusCode: null, errorCode: 'timeout'),
        decideDoseSyncOutcome(statusCode: 503, errorCode: 'server_error'),
      ]) {
        expect(outcome.action, DoseSyncAction.keepPending);
        expect(outcome.shouldRetry, isTrue);
        expect(outcome.shouldRefreshDoses, isFalse);
      }
    });

    test('401/403 stay pending without tight retry loop', () {
      for (final code in const <int>[401, 403]) {
        final outcome = decideDoseSyncOutcome(
          statusCode: code,
          errorCode: 'not_authenticated',
        );
        expect(outcome.action, DoseSyncAction.keepPending);
        expect(outcome.shouldRetry, isFalse);
      }
    });

    test('formatUtcIso8601 always emits UTC ISO-8601 with Z timezone', () {
      final localTime = DateTime(2026, 12, 7, 13, 30);
      final formatted = formatUtcIso8601(localTime);
      expect(formatted.endsWith('Z'), isTrue);
      expect(DateTime.parse(formatted).isUtc, isTrue);
    });
  });

  group('UC-10 Dose Display Status Rules', () {
    test('shows late Taken and late Skipped with isLate = true', () {
      final lateTaken = describeDoseStatus(
        _makeDose(response: DoseResponseType.taken, late: true),
      );
      expect(lateTaken.label, 'Taken');
      expect(lateTaken.isLate, isTrue);
      expect(lateTaken.canAnswer, isFalse);

      final lateSkipped = describeDoseStatus(
        _makeDose(response: DoseResponseType.skipped, late: true),
      );
      expect(lateSkipped.label, 'Skipped');
      expect(lateSkipped.isLate, isTrue);
      expect(lateSkipped.canAnswer, isFalse);
    });

    test('NotConfirmed is always shown as Not Confirmed, never Taken', () {
      final notConfirmed = describeDoseStatus(
        _makeDose(response: DoseResponseType.notConfirmed, late: true),
      );
      expect(notConfirmed.label, 'Not Confirmed');
      expect(notConfirmed.label, isNot('Taken'));
      expect(notConfirmed.isLate, isFalse);
      expect(notConfirmed.canAnswer, isTrue);
    });

    test('readOnly hides answering on Scheduled and Not Confirmed doses', () {
      final scheduledReadOnly = describeDoseStatus(_makeDose(), readOnly: true);
      expect(scheduledReadOnly.label, 'Scheduled');
      expect(scheduledReadOnly.canAnswer, isFalse);

      final notConfirmedReadOnly = describeDoseStatus(
        _makeDose(response: DoseResponseType.notConfirmed),
        readOnly: true,
      );
      expect(notConfirmedReadOnly.label, 'Not Confirmed');
      expect(notConfirmedReadOnly.canAnswer, isFalse);
    });

    test('pending offline response shows pending sync over null or NotConfirmed', () {
      final pending = PendingDoseResponse(
        doseId: 'dose-1',
        patientId: 'pt-1',
        response: DoseResponseType.taken,
        respondedAtUtc: DateTime.utc(2026, 12, 7, 8, 5),
        status: PendingSyncStatus.pending,
        createdAtUtc: DateTime.utc(2026, 12, 7, 8, 5),
      );

      final display = describeDoseStatus(
        _makeDose(response: DoseResponseType.notConfirmed),
        pending: pending,
      );
      expect(display.label, 'Taken');
      expect(display.isPendingSync, isTrue);
      expect(display.canAnswer, isFalse);
    });

    test('blockedTooEarly shows error message and allows answering later', () {
      final blocked = PendingDoseResponse(
        doseId: 'dose-1',
        patientId: 'pt-1',
        response: DoseResponseType.taken,
        respondedAtUtc: DateTime.utc(2026, 12, 7, 7, 0),
        status: PendingSyncStatus.blockedTooEarly,
        errorMessage: 'This dose is not due yet.',
        createdAtUtc: DateTime.utc(2026, 12, 7, 7, 0),
      );

      final display = describeDoseStatus(_makeDose(), pending: blocked);
      expect(display.label, 'Scheduled');
      expect(display.isPendingSync, isFalse);
      expect(display.canAnswer, isTrue);
      expect(display.errorMessage, 'This dose is not due yet.');
    });
  });

  group('UC-09 ScheduleValidator', () {
    test('validates 24-hour HH:MM times, 1..12 items, daily and days:1,3,5', () {
      expect(ScheduleValidator.isValidTime('08:00'), isTrue);
      expect(ScheduleValidator.isValidTime('23:59'), isTrue);
      expect(ScheduleValidator.isValidTime('8:00'), isFalse);
      expect(ScheduleValidator.isValidTime('24:00'), isFalse);

      expect(
        ScheduleValidator.normalizeTimes(<String>['20:00', '08:00', '08:00']),
        <String>['08:00', '20:00'],
      );
      expect(
        () => ScheduleValidator.normalizeTimes(const <String>[]),
        throwsFormatException,
      );
      expect(
        () => ScheduleValidator.normalizeTimes(
          List<String>.generate(13, (int i) => '${i.toString().padLeft(2, '0')}:00'),
        ),
        throwsFormatException,
      );

      expect(ScheduleValidator.isValidRepeat('daily'), isTrue);
      expect(ScheduleValidator.isValidRepeat('days:1,3,5'), isTrue);
      expect(ScheduleValidator.isValidRepeat('days:0,8'), isFalse);
      expect(ScheduleValidator.buildDaysRepeat(<int>[5, 1, 3]), 'days:1,3,5');
      expect(
        ScheduleValidator.buildDaysRepeat(<int>[1, 2, 3, 4, 5, 6, 7]),
        'daily',
      );
    });
  });

  group('Drift DoseLocalStore (in-memory SQLite)', () {
    late ElderlyDatabase db;
    late DoseLocalStore store;

    setUp(() {
      db = ElderlyDatabase.inMemory();
      store = DoseLocalStore(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('caches doses, queues Taken/Skipped, rejects NotConfirmed, and separates blocked rows', () async {
      final dose1 = _makeDose(doseId: 'd1');
      final dose2 = _makeDose(
        doseId: 'd2',
        scheduledTime: DateTime.utc(2026, 12, 7, 20, 0),
      );

      await store.replaceCachedDoses('pt-1', <DoseItem>[dose2, dose1]);
      final cached = await store.getCachedDoses('pt-1');
      expect(cached.map((DoseItem d) => d.doseId), <String>['d1', 'd2']);

      expect(
        () => store.enqueueResponse(
          doseId: 'd1',
          patientId: 'pt-1',
          response: DoseResponseType.notConfirmed,
          respondedAt: DateTime.utc(2026, 12, 7, 8, 5),
        ),
        throwsArgumentError,
      );

      await store.enqueueResponse(
        doseId: 'd1',
        patientId: 'pt-1',
        response: DoseResponseType.taken,
        respondedAt: DateTime.utc(2026, 12, 7, 8, 5),
      );
      await store.enqueueResponse(
        doseId: 'd2',
        patientId: 'pt-1',
        response: DoseResponseType.skipped,
        respondedAt: DateTime.utc(2026, 12, 7, 18, 0),
      );

      var retryable = await store.getRetryablePendingResponses('pt-1');
      expect(retryable.length, 2);

      await store.markPendingBlocked(
        doseId: 'd2',
        status: PendingSyncStatus.blockedTooEarly,
        errorMessage: 'This dose is not due yet.',
      );

      retryable = await store.getRetryablePendingResponses('pt-1');
      expect(retryable.map((PendingDoseResponse p) => p.doseId), <String>['d1']);

      final allPending = await store.getPendingResponses('pt-1');
      expect(allPending.length, 2);

      await store.removePendingResponse('d1');
      retryable = await store.getRetryablePendingResponses('pt-1');
      expect(retryable, isEmpty);
    });
  });
}
