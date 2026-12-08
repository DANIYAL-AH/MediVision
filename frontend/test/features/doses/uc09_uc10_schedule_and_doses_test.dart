import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/presentation/screens/caregiver_patient_doses_screen.dart';
import 'package:medi_vision/features/doses/presentation/screens/patient_doses_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';
import 'package:medi_vision/features/medicines/presentation/screens/medicine_schedule_screen.dart';

class _InMemoryTokenStorage implements TokenStorage {
  _InMemoryTokenStorage({
    String? initialAccessToken,
    String? initialRefreshToken,
  })  : _accessToken = initialAccessToken,
        _refreshToken = initialRefreshToken;

  String? _accessToken;
  String? _refreshToken;

  @override
  Future<String?> readAccessToken() async => _accessToken;

  @override
  Future<String?> readRefreshToken() async => _refreshToken;

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    _refreshToken = refreshToken;
    _accessToken = accessToken;
  }

  @override
  Future<void> clearTokens() async {
    _accessToken = null;
    _refreshToken = null;
  }
}

class _InMemoryDisplaySettingsStorage implements DisplaySettingsStorage {
  _InMemoryDisplaySettingsStorage({DisplaySettings? initialSettings})
      : _settings = initialSettings;

  DisplaySettings? _settings;
  bool _isPaired = false;

  @override
  Future<DisplaySettings?> read() async => _settings;

  @override
  Future<void> save(DisplaySettings settings) async {
    _settings = settings;
  }

  @override
  Future<bool> readIsPaired() async => _isPaired;

  @override
  Future<void> saveIsPaired(bool isPaired) async {
    _isPaired = isPaired;
  }

  @override
  Future<void> clear() async {
    _settings = null;
    _isPaired = false;
  }
}

class _FakeNotificationService implements NotificationService {
  _FakeNotificationService({
    this.permission = NotificationPermissionState.granted,
  });

  NotificationPermissionState permission;
  int requestCalls = 0;
  int openSettingsCalls = 0;
  int cancelAllCalls = 0;
  final List<DoseItem> lastScheduledDoses = <DoseItem>[];
  String? lastTimezone;

  @override
  Future<void> initialize() async {}

  @override
  Future<NotificationPermissionState> checkPermission() async => permission;

  @override
  Future<NotificationPermissionState> requestPermission() async {
    requestCalls += 1;
    return permission;
  }

  @override
  Future<bool> openSystemSettings() async {
    openSettingsCalls += 1;
    return true;
  }

  @override
  Future<void> syncScheduledDoseNotifications({
    required List<DoseItem> doses,
    required String timezone,
    Set<String> answeredPendingDoseIds = const <String>{},
  }) async {
    lastScheduledDoses.clear();
    lastTimezone = timezone;
    if (permission != NotificationPermissionState.granted) {
      return;
    }
    final nowUtc = DateTime.now().toUtc();
    for (final dose in doses) {
      if (dose.response != null ||
          answeredPendingDoseIds.contains(dose.doseId)) {
        continue;
      }
      if (dose.scheduledTime.toUtc().isAfter(nowUtc)) {
        lastScheduledDoses.add(dose);
      }
    }
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls += 1;
    lastScheduledDoses.clear();
  }
}

typedef _AdapterHandler = Future<ResponseBody> Function(RequestOptions options);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this._handler);

  final _AdapterHandler _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(int statusCode, Object body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

Map<String, dynamic> _userJson({
  required String role,
  String accountId = '11111111-1111-1111-1111-111111111111',
  String name = 'Amina Bibi',
  String? email = 'amina@example.com',
  int textSize = 100,
  bool highContrast = false,
  Map<String, bool>? features,
}) {
  return <String, dynamic>{
    'account_id': accountId,
    'name': name,
    'email': email,
    'role': role,
    'text_size': textSize,
    'high_contrast': highContrast,
    'date_of_birth': null,
    'timezone': 'Asia/Karachi',
    'features': features,
  };
}

ProviderContainer _createTestContainer({
  required _InMemoryTokenStorage tokenStorage,
  required _InMemoryDisplaySettingsStorage settingsStorage,
  required ElderlyDatabase database,
  required _FakeNotificationService notifications,
  required _AdapterHandler handler,
}) {
  return ProviderContainer(
    overrides: <Override>[
      tokenStorageProvider.overrideWithValue(tokenStorage),
      displaySettingsStorageProvider.overrideWithValue(settingsStorage),
      elderlyDatabaseProvider.overrideWithValue(database),
      notificationServiceProvider.overrideWithValue(notifications),
      dioProvider.overrideWith((Ref ref) {
        final sessionExpiration = ref.watch(sessionExpirationProvider);
        return createDioClient(
          config: const AppConfig(apiBaseUrl: 'http://127.0.0.1:8000'),
          tokenStorage: tokenStorage,
          onSessionExpired: sessionExpiration.markExpired,
          httpClientAdapter: _FakeHttpClientAdapter(handler),
        );
      }),
    ],
  );
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('UC-09 Medicine Reminder Scheduling & Notification Permission', () {
    testWidgets(
      'Patient saves schedule for Confirmed medicine, refreshes GET /doses, and schedules local notifications; handles 409 not_confirmed',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final db = ElderlyDatabase.inMemory();
        final notifications = _FakeNotificationService(
          permission: NotificationPermissionState.granted,
        );
        final patientUser = _userJson(role: 'Patient');
        final futureDoseTime = DateTime.now()
            .toUtc()
            .add(const Duration(hours: 3))
            .toIso8601String();

        final medicines = <Map<String, dynamic>>[
          <String, dynamic>{
            'medicine_id': 'med-confirmed',
            'patient_id': '11111111-1111-1111-1111-111111111111',
            'name': 'Metformin',
            'strength': '500 mg',
            'instructions': 'With meals',
            'source': 'Manual',
            'status': 'Confirmed',
            'schedule': null,
          },
          <String, dynamic>{
            'medicine_id': 'med-unreviewed',
            'patient_id': '11111111-1111-1111-1111-111111111111',
            'name': 'Unreviewed Med',
            'strength': null,
            'instructions': null,
            'source': 'OCR',
            'status': 'Unreviewed',
            'schedule': null,
          },
        ];

        Map<String, dynamic>? capturedSchedulePayload;
        var getDosesCalls = 0;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          database: db,
          notifications: notifications,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'pt-live',
                'refresh_token': 'pt-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': patientUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' &&
                options.path == '/wallet/MyMedicines') {
              return _jsonResponse(200, medicines);
            }
            if (options.method == 'POST' &&
                options.path == '/medicines/med-confirmed/schedule') {
              capturedSchedulePayload = options.data as Map<String, dynamic>;
              final updated = <String, dynamic>{
                ...medicines[0],
                'schedule': <String, dynamic>{
                  'schedule_id': 'sched-1',
                  'times': capturedSchedulePayload!['times'],
                  'repeat': capturedSchedulePayload!['repeat'],
                  'paused': false,
                },
              };
              medicines[0] = updated;
              return _jsonResponse(200, updated);
            }
            if (options.method == 'POST' &&
                options.path == '/medicines/med-unreviewed/schedule') {
              return _jsonResponse(409, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'not_confirmed',
                  'message': 'Confirm the medicine before setting a schedule.',
                },
              });
            }
            if (options.method == 'GET' && options.path == '/doses') {
              getDosesCalls += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'dose-future-1',
                  'schedule_id': 'sched-1',
                  'medicine_id': 'med-confirmed',
                  'medicine_name': 'Metformin',
                  'strength': '500 mg',
                  'instructions': 'With meals',
                  'scheduled_time': futureDoseTime,
                  'response': null,
                  'late': false,
                },
              ]);
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_section_card_MyMedicines')),
        );
        await tester.pumpAndSettle();

        // Unreviewed medicine hides Set Schedule.
        expect(
          find.byKey(const Key('medicine_schedule_button_med-unreviewed')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('medicine_schedule_button_med-confirmed')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('medicine_schedule_button_med-confirmed')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(MedicineScheduleScreen), findsOneWidget);

        // Add 20:00 and choose specific days (1,3,5).
        await tester.enterText(
          find.byKey(const Key('schedule_time_input')),
          '20:00',
        );
        await tester.tap(find.byKey(const Key('schedule_add_time_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('schedule_repeat_days')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('schedule_save_button')),
        );
        await tester.tap(find.byKey(const Key('schedule_save_button')));
        await tester.pumpAndSettle();

        expect(capturedSchedulePayload, <String, dynamic>{
          'times': <String>['08:00', '20:00'],
          'repeat': 'days:1,3,5',
        });
        expect(getDosesCalls, greaterThanOrEqualTo(1));
        expect(notifications.lastScheduledDoses.length, 1);
        expect(
          notifications.lastScheduledDoses.first.medicineName,
          'Metformin',
        );

        // If schedule screen is opened directly for Unreviewed med, 409 not_confirmed is displayed.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: MedicineScheduleScreen(medicineId: 'med-unreviewed'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('schedule_save_button')),
        );
        await tester.tap(find.byKey(const Key('schedule_save_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('schedule_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Confirm the medicine before setting a schedule.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Denied notification permission still saves schedule, shows warning + Open Settings, and keeps Patient Home banner until granted on resume',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final db = ElderlyDatabase.inMemory();
        final notifications = _FakeNotificationService(
          permission: NotificationPermissionState.denied,
        );
        final patientUser = _userJson(role: 'Patient');

        var saveScheduleCalls = 0;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          database: db,
          notifications: notifications,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'pt-live',
                'refresh_token': 'pt-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': patientUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' &&
                options.path == '/wallet/MyMedicines') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'medicine_id': 'med-1',
                  'patient_id': '11111111-1111-1111-1111-111111111111',
                  'name': 'Amlodipine',
                  'strength': '5 mg',
                  'instructions': 'Morning',
                  'source': 'Manual',
                  'status': 'Confirmed',
                  'schedule': null,
                },
              ]);
            }
            if (options.method == 'POST' &&
                options.path == '/medicines/med-1/schedule') {
              saveScheduleCalls += 1;
              return _jsonResponse(200, <String, dynamic>{
                'medicine_id': 'med-1',
                'patient_id': '11111111-1111-1111-1111-111111111111',
                'name': 'Amlodipine',
                'strength': '5 mg',
                'instructions': 'Morning',
                'source': 'Manual',
                'status': 'Confirmed',
                'schedule': <String, dynamic>{
                  'schedule_id': 'sched-1',
                  'times': <String>['08:00'],
                  'repeat': 'daily',
                  'paused': false,
                },
              });
            }
            if (options.method == 'GET' && options.path == '/doses') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'dose-1',
                  'schedule_id': 'sched-1',
                  'medicine_id': 'med-1',
                  'medicine_name': 'Amlodipine',
                  'strength': '5 mg',
                  'instructions': 'Morning',
                  'scheduled_time': DateTime.now()
                      .toUtc()
                      .add(const Duration(hours: 2))
                      .toIso8601String(),
                  'response': null,
                  'late': false,
                },
              ]);
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Patient Home already displays the notification denied banner.
        expect(find.byType(PatientHomeScreen), findsOneWidget);
        expect(
          find.byKey(const Key('patient_notification_permission_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('patient_notification_open_settings_button')),
          findsOneWidget,
        );

        // Navigate to MyMedicines -> Set Schedule.
        await tester.tap(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_section_card_MyMedicines')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('medicine_schedule_button_med-1')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('schedule_save_button')),
        );
        await tester.tap(find.byKey(const Key('schedule_save_button')));
        await tester.pumpAndSettle();

        expect(saveScheduleCalls, 1);
        expect(
          find.byKey(const Key('schedule_saved_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('schedule_notification_denied_warning')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('schedule_open_settings_button')),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const Key('schedule_open_settings_button')),
        );
        await tester.tap(find.byKey(const Key('schedule_open_settings_button')));
        await tester.pumpAndSettle();
        expect(notifications.openSettingsCalls, 1);

        // Return to Patient Home; banner remains while permission is still denied.
        await tester.ensureVisible(
          find.byKey(const Key('schedule_back_button')),
        );
        await tester.tap(find.byKey(const Key('schedule_back_button')));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(find.byType(PatientHomeScreen), findsOneWidget);
        expect(
          find.byKey(const Key('patient_notification_permission_banner')),
          findsOneWidget,
        );

        // Grant permission in OS settings and resume the app -> banner disappears and notifications schedule.
        notifications.permission = NotificationPermissionState.granted;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('patient_notification_permission_banner')),
          findsNothing,
        );
        expect(notifications.lastScheduledDoses.length, 1);
        expect(
          notifications.lastScheduledDoses.first.medicineName,
          'Amlodipine',
        );
      },
    );

    testWidgets(
      'Caregiver with Edit on MyMedicines can set schedule without needing local notification permission',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'cg-access',
          initialRefreshToken: 'cg-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage(
          initialSettings: const DisplaySettings(
            textSize: 200,
            highContrast: true,
          ),
        );
        final db = ElderlyDatabase.inMemory();
        final notifications = _FakeNotificationService(
          permission: NotificationPermissionState.denied,
        );
        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: '22222222-2222-2222-2222-222222222222',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
          textSize: 200,
          highContrast: true,
        );
        Map<String, dynamic>? savedSchedule;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          database: db,
          notifications: notifications,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'cg-live',
                'refresh_token': 'cg-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': caregiverUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'GET' && options.path == '/patients') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'patient_id': 'patient-1',
                  'name': 'Amina Bibi',
                  'arrangement': 'PatientManaged',
                  'link_id': 'link-1',
                  'permissions': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'section': 'MyMedicines',
                      'can_view': true,
                      'can_edit': true,
                    },
                  ],
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/patients/patient-1/wallet/MyMedicines') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'medicine_id': 'med-cg-1',
                  'patient_id': 'patient-1',
                  'name': 'Metformin',
                  'strength': '500 mg',
                  'instructions': 'Morning',
                  'source': 'Manual',
                  'status': 'Confirmed',
                  'schedule': null,
                },
              ]);
            }
            if (options.method == 'POST' &&
                options.path == '/medicines/med-cg-1/schedule') {
              savedSchedule = options.data as Map<String, dynamic>;
              return _jsonResponse(200, <String, dynamic>{
                'medicine_id': 'med-cg-1',
                'patient_id': 'patient-1',
                'name': 'Metformin',
                'strength': '500 mg',
                'instructions': 'Morning',
                'source': 'Manual',
                'status': 'Confirmed',
                'schedule': <String, dynamic>{
                  'schedule_id': 'sched-cg-1',
                  'times': savedSchedule!['times'],
                  'repeat': savedSchedule!['repeat'],
                  'paused': false,
                },
              });
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('caregiver_linked_patients_button')),
        );
        await tester.tap(
          find.byKey(const Key('caregiver_linked_patients_button')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('linked_patient_open_wallet_patient-1')),
        );
        await tester.tap(
          find.byKey(const Key('linked_patient_open_wallet_patient-1')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_section_card_MyMedicines')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('medicine_schedule_button_med-cg-1')),
        );
        await tester.tap(
          find.byKey(const Key('medicine_schedule_button_med-cg-1')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('schedule_save_button')),
        );
        await tester.tap(find.byKey(const Key('schedule_save_button')));
        await tester.pumpAndSettle();

        expect(savedSchedule, <String, dynamic>{
          'times': <String>['08:00'],
          'repeat': 'daily',
        });
        expect(notifications.requestCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('UC-10 Patient Doses, Offline Drift Queue, Sync Rules & Caregiver Read-Only', () {
    testWidgets(
      'Patient views doses (Not Confirmed, Late Taken/Skipped), queues offline Taken in SQLite, and syncs UTC on resume',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage(
          initialSettings: const DisplaySettings(
            textSize: 200,
            highContrast: true,
          ),
        );
        final db = ElderlyDatabase.inMemory();
        final notifications = _FakeNotificationService(
          permission: NotificationPermissionState.granted,
        );
        final patientUser = _userJson(
          role: 'Patient',
          textSize: 200,
          highContrast: true,
        );

        var offline = false;
        final requestedDays = <int>[];
        final postedPayloads = <Map<String, dynamic>>[];
        String doseDueStatus = '';
        var doseDueLate = false;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          database: db,
          notifications: notifications,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'pt-live',
                'refresh_token': 'pt-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': patientUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' && options.path == '/doses') {
              requestedDays.add(options.queryParameters['days'] as int);
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'dose-due',
                  'schedule_id': 'sched-1',
                  'medicine_id': 'med-1',
                  'medicine_name': 'Metformin',
                  'strength': '500 mg',
                  'instructions': 'With breakfast',
                  'scheduled_time': '2026-12-07T08:00:00Z',
                  'response': doseDueStatus.isEmpty ? null : doseDueStatus,
                  'late': doseDueLate,
                },
                <String, dynamic>{
                  'dose_id': 'dose-late-taken',
                  'schedule_id': 'sched-1',
                  'medicine_id': 'med-1',
                  'medicine_name': 'Aspirin',
                  'strength': '75 mg',
                  'instructions': null,
                  'scheduled_time': '2026-12-07T06:00:00Z',
                  'response': 'Taken',
                  'late': true,
                },
                <String, dynamic>{
                  'dose_id': 'dose-not-confirmed',
                  'schedule_id': 'sched-2',
                  'medicine_id': 'med-2',
                  'medicine_name': 'Losartan',
                  'strength': '50 mg',
                  'instructions': null,
                  'scheduled_time': '2026-12-06T20:00:00Z',
                  'response': 'NotConfirmed',
                  'late': false,
                },
              ]);
            }
            if (options.method == 'POST' &&
                options.path == '/doses/dose-due/status') {
              if (offline) {
                throw DioException.connectionError(
                  requestOptions: options,
                  reason: 'Offline',
                );
              }
              final payload = options.data as Map<String, dynamic>;
              postedPayloads.add(payload);
              doseDueStatus = payload['response'] as String;
              doseDueLate = true;
              return _jsonResponse(200, <String, dynamic>{
                'dose_id': 'dose-due',
                'schedule_id': 'sched-1',
                'medicine_id': 'med-1',
                'medicine_name': 'Metformin',
                'strength': '500 mg',
                'instructions': 'With breakfast',
                'scheduled_time': '2026-12-07T08:00:00Z',
                'response': doseDueStatus,
                'late': true,
              });
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('patient_feature_MedicineReminders')),
        );
        await tester.tap(
          find.byKey(const Key('patient_feature_MedicineReminders')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(PatientDosesScreen), findsOneWidget);
        expect(requestedDays, contains(2));

        // Verify Late badge on Taken, and Not Confirmed is never shown as Taken.
        expect(find.byKey(const Key('dose_late_dose-late-taken')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('dose_status_dose-not-confirmed')),
            matching: find.text('Not Confirmed'),
          ),
          findsOneWidget,
        );

        // Switch days window to 7 days.
        await tester.ensureVisible(
          find.byKey(const Key('patient_doses_days_7')),
        );
        await tester.tap(find.byKey(const Key('patient_doses_days_7')));
        await tester.pumpAndSettle();
        expect(requestedDays, contains(7));

        // Go offline and tap Taken on dose-due.
        offline = true;
        await tester.ensureVisible(
          find.byKey(const Key('dose_taken_button_dose-due')),
        );
        await tester.tap(find.byKey(const Key('dose_taken_button_dose-due')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('dose_pending_sync_dose-due')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('patient_doses_offline_queue_banner')),
          findsOneWidget,
        );

        // Come back online and resume the app -> queue flushes with UTC timestamp.
        offline = false;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();

        expect(postedPayloads.length, 1);
        expect(postedPayloads.first['response'], 'Taken');
        final respondedAt = postedPayloads.first['responded_at'] as String;
        expect(respondedAt.endsWith('Z'), isTrue);
        expect(DateTime.parse(respondedAt).isUtc, isTrue);

        expect(
          find.byKey(const Key('dose_pending_sync_dose-due')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('patient_doses_offline_queue_banner')),
          findsNothing,
        );
        expect(find.byKey(const Key('dose_late_dose-due')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'DosesController handles 409 too_early, 409 too_late, 422 future_time, and 200 idempotent replay via Drift SQLite',
      () async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final db = ElderlyDatabase.inMemory();
        final notifications = _FakeNotificationService();
        final patientUser = _userJson(role: 'Patient');

        var statusCalls = 0;
        var listDosesCalls = 0;
        late ResponseBody Function(RequestOptions) statusHandler;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          database: db,
          notifications: notifications,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'pt-live',
                'refresh_token': 'pt-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': patientUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' && options.path == '/doses') {
              listDosesCalls += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'd-1',
                  'schedule_id': 's-1',
                  'medicine_id': 'm-1',
                  'medicine_name': 'Metformin',
                  'strength': null,
                  'instructions': null,
                  'scheduled_time': '2026-12-07T08:00:00Z',
                  'response': null,
                  'late': false,
                },
              ]);
            }
            if (options.method == 'POST' && options.path == '/doses/d-1/status') {
              statusCalls += 1;
              return statusHandler(options);
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(() async {
          container.dispose();
          await db.close();
        });

        // Authenticate user in container.
        await container.read(authControllerProvider.notifier).waitForBootstrap();

        final controller = container.read(dosesControllerProvider.notifier);
        await controller.loadAndSync();
        final dose = container.read(dosesControllerProvider).doses.first;

        // 1. 409 too_early -> shows "This dose is not due yet." and does NOT retry.
        statusHandler = (_) => _jsonResponse(409, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'too_early',
                'message': 'Too early',
              },
            });
        await controller.answerDose(dose: dose, response: DoseResponseType.taken);
        expect(statusCalls, 1);
        expect(
          container.read(dosesControllerProvider).syncMessage,
          'This dose is not due yet.',
        );
        await controller.loadAndSync();
        expect(statusCalls, 1); // Did not retry.

        // 2. 422 future_time -> shows API message and does NOT loop on next sync.
        statusHandler = (_) => _jsonResponse(422, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'future_time',
                'message': 'Timestamp cannot be in the future.',
              },
            });
        await controller.answerDose(
          dose: dose,
          response: DoseResponseType.skipped,
        );
        expect(statusCalls, 2);
        expect(
          container.read(dosesControllerProvider).syncMessage,
          'Timestamp cannot be in the future.',
        );
        await controller.loadAndSync();
        expect(statusCalls, 2); // Did not retry.

        // 3. 409 too_late -> drops queued answer and refreshes GET /doses.
        final callsBeforeTooLate = listDosesCalls;
        statusHandler = (_) => _jsonResponse(409, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'too_late',
                'message': 'Next dose is due.',
              },
            });
        await controller.answerDose(dose: dose, response: DoseResponseType.taken);
        expect(statusCalls, 3);
        expect(listDosesCalls, callsBeforeTooLate + 1);
        expect(container.read(dosesControllerProvider).pendingByDoseId, isEmpty);

        // 4. 200 when already Taken -> removes from queue.
        statusHandler = (_) => _jsonResponse(200, <String, dynamic>{
              'dose_id': 'd-1',
              'schedule_id': 's-1',
              'medicine_id': 'm-1',
              'medicine_name': 'Metformin',
              'strength': null,
              'instructions': null,
              'scheduled_time': '2026-12-07T08:00:00Z',
              'response': 'Taken',
              'late': false,
            });
        await controller.answerDose(dose: dose, response: DoseResponseType.taken);
        expect(statusCalls, 4);
        expect(container.read(dosesControllerProvider).pendingByDoseId, isEmpty);
        expect(
          container.read(dosesControllerProvider).doses.first.response,
          DoseResponseType.taken,
        );
      },
    );

    testWidgets(
      'Caregiver with View-only on MyMedicines views GET /patients/{id}/doses read-only and never calls GET /doses or POST status',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'cg-access',
          initialRefreshToken: 'cg-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage(
          initialSettings: const DisplaySettings(
            textSize: 200,
            highContrast: true,
          ),
        );
        final db = ElderlyDatabase.inMemory();
        final notifications = _FakeNotificationService();
        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: '22222222-2222-2222-2222-222222222222',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
          textSize: 200,
          highContrast: true,
        );

        final requestedPaths = <String>[];

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          database: db,
          notifications: notifications,
          handler: (RequestOptions options) async {
            requestedPaths.add('${options.method} ${options.path}');
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'cg-live',
                'refresh_token': 'cg-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': caregiverUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'GET' && options.path == '/patients') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'patient_id': 'patient-view',
                  'name': 'Dada Jan',
                  'arrangement': 'PatientManaged',
                  'link_id': 'link-1',
                  'permissions': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'section': 'MyMedicines',
                      'can_view': true,
                      'can_edit': false,
                    },
                  ],
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/patients/patient-view/wallet/MyMedicines') {
              return _jsonResponse(200, const <Map<String, dynamic>>[]);
            }
            if (options.method == 'GET' &&
                options.path == '/patients/patient-view/doses') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'cg-dose-1',
                  'schedule_id': 'sched-1',
                  'medicine_id': 'med-1',
                  'medicine_name': 'Atorvastatin',
                  'strength': '20 mg',
                  'instructions': 'Bedtime',
                  'scheduled_time': '2026-12-07T16:00:00Z',
                  'response': 'Skipped',
                  'late': true,
                },
                <String, dynamic>{
                  'dose_id': 'cg-dose-2',
                  'schedule_id': 'sched-2',
                  'medicine_id': 'med-2',
                  'medicine_name': 'Aspirin',
                  'strength': '75 mg',
                  'instructions': null,
                  'scheduled_time': '2026-12-07T08:00:00Z',
                  'response': 'NotConfirmed',
                  'late': false,
                },
              ]);
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('caregiver_linked_patients_button')),
        );
        await tester.tap(
          find.byKey(const Key('caregiver_linked_patients_button')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('linked_patient_open_wallet_patient-view')),
        );
        await tester.tap(
          find.byKey(const Key('linked_patient_open_wallet_patient-view')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('wallet_section_card_MyMedicines')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('caregiver_view_doses_button')),
        );
        await tester.tap(find.byKey(const Key('caregiver_view_doses_button')));
        await tester.pumpAndSettle();

        expect(find.byType(CaregiverPatientDosesScreen), findsOneWidget);
        expect(find.text('Atorvastatin'), findsOneWidget);
        expect(find.byKey(const Key('dose_late_cg-dose-1')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('dose_status_cg-dose-2')),
            matching: find.text('Not Confirmed'),
          ),
          findsOneWidget,
        );

        // Caregiver never sees Taken/Skipped buttons and never calls GET /doses or POST status.
        expect(
          find.byKey(const Key('dose_taken_button_cg-dose-1')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('dose_taken_button_cg-dose-2')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('dose_skipped_button_cg-dose-2')),
          findsNothing,
        );
        expect(requestedPaths, contains('GET /patients/patient-view/doses'));
        expect(requestedPaths, isNot(contains('GET /doses')));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
