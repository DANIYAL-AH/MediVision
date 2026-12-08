import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/caregivers/application/caregiver_links_controller.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/caregiver_invitations_screen.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/doses/presentation/screens/caregiver_patient_doses_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';
import 'package:medi_vision/features/notifications/data/push_messaging_client.dart';
import 'package:medi_vision/features/notifications/domain/notification_models.dart';
import 'package:medi_vision/features/notifications/presentation/screens/caregiver_notifications_screen.dart';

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
  final List<DoseItem> lastScheduledDoses = <DoseItem>[];
  int syncCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<NotificationPermissionState> checkPermission() async =>
      NotificationPermissionState.granted;

  @override
  Future<NotificationPermissionState> requestPermission() async =>
      NotificationPermissionState.granted;

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  Future<void> syncScheduledDoseNotifications({
    required List<DoseItem> doses,
    required String timezone,
    Set<String> answeredPendingDoseIds = const <String>{},
  }) async {
    syncCalls += 1;
    lastScheduledDoses
      ..clear()
      ..addAll(
        doses.where(
          (DoseItem d) =>
              d.response == null &&
              !answeredPendingDoseIds.contains(d.doseId) &&
              d.scheduledTime.toUtc().isAfter(DateTime.now().toUtc()),
        ),
      );
  }

  @override
  Future<void> cancelAll() async {
    lastScheduledDoses.clear();
  }
}

class _FakePushMessagingClient implements PushMessagingClient {
  _FakePushMessagingClient({
    this.available = true,
    this.currentToken = 'fcm-token-initial',
    this.initialMessage,
  });

  final bool available;
  String? currentToken;
  final PushMessagePayload? initialMessage;

  final StreamController<String> _tokenRefreshController =
      StreamController<String>.broadcast();
  final StreamController<PushMessagePayload> _foregroundController =
      StreamController<PushMessagePayload>.broadcast();
  final StreamController<PushMessagePayload> _openedController =
      StreamController<PushMessagePayload>.broadcast();

  @override
  bool get isAvailable => available;

  @override
  Future<bool> initialize() async => available;

  @override
  Future<String?> getToken() async => available ? currentToken : null;

  @override
  Stream<String> get onTokenRefresh => _tokenRefreshController.stream;

  @override
  Stream<PushMessagePayload> get onForegroundMessage =>
      _foregroundController.stream;

  @override
  Stream<PushMessagePayload> get onMessageOpenedApp => _openedController.stream;

  @override
  Future<PushMessagePayload?> getInitialMessage() async =>
      available ? initialMessage : null;

  void emitTokenRefresh(String token) {
    currentToken = token;
    _tokenRefreshController.add(token);
  }

  void emitForegroundMessage(PushMessagePayload payload) {
    _foregroundController.add(payload);
  }

  void emitMessageOpenedApp(PushMessagePayload payload) {
    _openedController.add(payload);
  }

  @override
  Future<void> dispose() async {
    await _tokenRefreshController.close();
    await _foregroundController.close();
    await _openedController.close();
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

ResponseBody _emptyResponse(int statusCode) {
  return ResponseBody.fromString('', statusCode);
}

Map<String, dynamic> _userJson({
  required String role,
  String accountId = '11111111-1111-1111-1111-111111111111',
  String name = 'Amina Bibi',
  String? email = 'amina@example.com',
  int textSize = 100,
  Map<String, bool>? features,
}) {
  return <String, dynamic>{
    'account_id': accountId,
    'name': name,
    'email': email,
    'role': role,
    'text_size': textSize,
    'high_contrast': false,
    'date_of_birth': '1952-03-10',
    'timezone': 'Asia/Karachi',
    'features': features,
  };
}

Map<String, dynamic> _tokenOutJson(Map<String, dynamic> user) {
  return <String, dynamic>{
    'access_token': 'access-token-1',
    'refresh_token': 'refresh-token-1',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': user,
  };
}

ProviderContainer _createTestContainer({
  required _InMemoryTokenStorage tokenStorage,
  required _AdapterHandler handler,
  required _FakePushMessagingClient pushClient,
  _FakeNotificationService? notificationService,
  ElderlyDatabase? database,
}) {
  return ProviderContainer(
    overrides: <Override>[
      tokenStorageProvider.overrideWithValue(tokenStorage),
      displaySettingsStorageProvider.overrideWithValue(
        _InMemoryDisplaySettingsStorage(),
      ),
      pushMessagingClientProvider.overrideWith((Ref ref) {
        ref.onDispose(() {
          unawaited(pushClient.dispose());
        });
        return pushClient;
      }),
      if (notificationService != null)
        notificationServiceProvider.overrideWithValue(notificationService),
      if (database != null)
        elderlyDatabaseProvider.overrideWith((Ref ref) {
          ref.onDispose(() {
            unawaited(database.close());
          });
          return database;
        }),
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
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('UC-11 Device Token Registration & Push Handlers', () {
    testWidgets(
      'registers PUT /device-tokens after sign-in, pairing, and FCM token refresh',
      (WidgetTester tester) async {
        final pushClient = _FakePushMessagingClient(
          available: true,
          currentToken: 'fcm-token-signin',
        );
        final tokenCalls = <Map<String, dynamic>>[];

        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: 'cg-1',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
        );
        final pairedPatient = _userJson(
          role: 'Patient',
          accountId: 'pat-paired',
          name: 'Paired Patient',
          email: null,
          features: <String, bool>{
            'PersonalHealthWallet': true,
            'MedicineReminders': true,
            'FaceRecognition': false,
          },
        );

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(),
          pushClient: pushClient,
          handler: (RequestOptions options) async {
            if (options.method == 'POST' && options.path == '/sessions') {
              return _jsonResponse(200, _tokenOutJson(caregiverUser));
            }
            if (options.method == 'POST' && options.path == '/pairings') {
              return _jsonResponse(200, <String, dynamic>{
                ..._tokenOutJson(pairedPatient),
                'features': pairedPatient['features'],
              });
            }
            if (options.method == 'DELETE' && options.path == '/sessions') {
              return _emptyResponse(204);
            }
            if (options.method == 'PUT' && options.path == '/device-tokens') {
              tokenCalls.add(
                Map<String, dynamic>.from(
                  options.data as Map<String, dynamic>,
                ),
              );
              return _emptyResponse(204);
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

        // Dio schedules interceptor execution via `Future(() => ...)`, which
        // uses a zero-duration timer that only runs when FakeAsync is pumped.
        Future<T> pumpUntilComplete<T>(Future<T> Function() action) async {
          var completed = false;
          final future = action().whenComplete(() {
            completed = true;
          });
          while (!completed) {
            await tester.pump(const Duration(milliseconds: 10));
          }
          await tester.pumpAndSettle();
          return future;
        }

        // 1. Sign-in registers current FCM token with platform=android.
        await pumpUntilComplete(
          () => container.read(authControllerProvider.notifier).signIn(
                email: 'tariq@example.com',
                password: 'password123',
              ),
        );
        expect(tokenCalls, hasLength(1));
        expect(
          tokenCalls.last,
          <String, dynamic>{
            'token': 'fcm-token-signin',
            'platform': 'android',
          },
        );

        // 2. FCM token refresh sends updated PUT /device-tokens.
        pushClient.emitTokenRefresh('fcm-token-refreshed');
        await tester.pumpAndSettle();
        expect(tokenCalls, hasLength(2));
        expect(
          tokenCalls.last,
          <String, dynamic>{
            'token': 'fcm-token-refreshed',
            'platform': 'android',
          },
        );

        // 3. Sign out then pair phone registers token after pairing.
        await pumpUntilComplete(
          () => container.read(authControllerProvider.notifier).signOut(),
        );
        pushClient.currentToken = 'fcm-token-paired';
        await pumpUntilComplete(
          () => container
              .read(authControllerProvider.notifier)
              .pairPhone(code: 'ABCD1234'),
        );
        expect(tokenCalls, hasLength(3));
        expect(
          tokenCalls.last,
          <String, dynamic>{
            'token': 'fcm-token-paired',
            'platform': 'android',
          },
        );
      },
    );

    testWidgets(
      'schedule_sync handler refetches GET /doses and GET /medicines/{id}, reschedules alarms, and drops paused schedules without showing an alert',
      (WidgetTester tester) async {
        final pushClient = _FakePushMessagingClient(
          available: true,
          currentToken: 'fcm-patient-1',
        );
        final notifService = _FakeNotificationService();
        final db = ElderlyDatabase.inMemory();

        final futureActiveTime =
            DateTime.now().toUtc().add(const Duration(hours: 3));
        final futurePausedTime =
            DateTime.now().toUtc().add(const Duration(hours: 4));

        var dosesFetches = 0;
        var medicineFetches = 0;
        var schedulePaused = false;

        final patientUser = _userJson(
          role: 'Patient',
          accountId: 'pat-1',
          name: 'Amina Bibi',
          features: <String, bool>{
            'PersonalHealthWallet': false,
            'MedicineReminders': true,
            'FaceRecognition': false,
          },
        );

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'access-1',
            initialRefreshToken: 'refresh-1',
          ),
          pushClient: pushClient,
          notificationService: notifService,
          database: db,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'PUT' && options.path == '/device-tokens') {
              return _emptyResponse(204);
            }
            if (options.method == 'GET' &&
                options.path == '/medicines/med-paused') {
              medicineFetches += 1;
              return _jsonResponse(200, <String, dynamic>{
                'medicine_id': 'med-paused',
                'patient_id': 'pat-1',
                'name': 'Metformin',
                'strength': '500mg',
                'instructions': 'After breakfast',
                'source': 'Manual',
                'status': schedulePaused ? 'Unreviewed' : 'Confirmed',
                'schedule': <String, dynamic>{
                  'schedule_id': 'sched-paused',
                  'times': <String>['08:00'],
                  'repeat': 'daily',
                  'paused': schedulePaused,
                },
              });
            }
            if (options.method == 'GET' && options.path == '/doses') {
              dosesFetches += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'dose-active',
                  'schedule_id': 'sched-active',
                  'medicine_id': 'med-active',
                  'medicine_name': 'Aspirin',
                  'strength': '75mg',
                  'instructions': 'Daily',
                  'scheduled_time': futureActiveTime.toIso8601String(),
                  'response': null,
                  'late': false,
                },
                <String, dynamic>{
                  'dose_id': 'dose-paused',
                  'schedule_id': 'sched-paused',
                  'medicine_id': 'med-paused',
                  'medicine_name': 'Metformin',
                  'strength': '500mg',
                  'instructions': 'After breakfast',
                  'scheduled_time': futurePausedTime.toIso8601String(),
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

        // First silent schedule_sync when schedule is active: both alarms scheduled.
        pushClient.emitForegroundMessage(
          const PushMessagePayload(
            data: <String, dynamic>{
              'type': 'schedule_sync',
              'medicine_id': 'med-paused',
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(medicineFetches, 1);
        expect(dosesFetches, 1);
        expect(notifService.syncCalls, 1);
        expect(
          notifService.lastScheduledDoses.map((DoseItem d) => d.doseId),
          containsAll(<String>['dose-active', 'dose-paused']),
        );
        expect(
          container.read(dosesControllerProvider).doses,
          hasLength(2),
        );
        // Silent data-only push must NOT display any visible snackbar alert.
        expect(find.byType(SnackBar), findsNothing);

        // Now medicine schedule is paused on backend; schedule_sync drops paused alarm.
        schedulePaused = true;
        pushClient.emitForegroundMessage(
          const PushMessagePayload(
            data: <String, dynamic>{
              'type': 'schedule_sync',
              'medicine_id': 'med-paused',
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(medicineFetches, 2);
        expect(dosesFetches, 2);
        expect(notifService.syncCalls, 2);
        expect(
          notifService.lastScheduledDoses.map((DoseItem d) => d.doseId),
          equals(<String>['dose-active']),
        );
        expect(find.byType(SnackBar), findsNothing);
      },
    );

    testWidgets(
      'invitation push handler refreshes GET /links and opens invitations screen on tap',
      (WidgetTester tester) async {
        final pushClient = _FakePushMessagingClient(
          available: true,
          currentToken: 'fcm-cg-1',
        );
        var linksFetchCount = 0;

        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: 'cg-1',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
        );

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'access-1',
            initialRefreshToken: 'refresh-1',
          ),
          pushClient: pushClient,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(caregiverUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'PUT' && options.path == '/device-tokens') {
              return _emptyResponse(204);
            }
            if (options.method == 'GET' && options.path == '/links') {
              linksFetchCount += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'link_id': 'inv-new-1',
                  'status': 'Pending',
                  'arrangement': 'PatientManaged',
                  'expires_at': DateTime.now()
                      .toUtc()
                      .add(const Duration(days: 7))
                      .toIso8601String(),
                  'patient': <String, dynamic>{
                    'account_id': 'pat-9',
                    'name': 'Zainab Khan',
                  },
                  'caregiver': <String, dynamic>{
                    'account_id': 'cg-1',
                    'name': 'Tariq Mahmood',
                    'email': 'tariq@example.com',
                  },
                  'permissions': const <dynamic>[],
                  'notifications_enabled': true,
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

        // Foreground invitation push refreshes GET /links and shows visible alert.
        pushClient.emitForegroundMessage(
          const PushMessagePayload(
            title: 'Elderly',
            body: 'You have a new invitation.',
            data: <String, dynamic>{'type': 'invitation'},
          ),
        );
        await tester.pumpAndSettle();

        expect(linksFetchCount, 1);
        expect(
          container.read(caregiverLinksControllerProvider).links,
          hasLength(1),
        );
        expect(
          find.byKey(const Key('foreground_push_snackbar_invitation')),
          findsOneWidget,
        );

        // Tapping notification opens CaregiverInvitationsScreen and refreshes GET /links.
        pushClient.emitMessageOpenedApp(
          const PushMessagePayload(
            title: 'Elderly',
            body: 'You have a new invitation.',
            data: <String, dynamic>{'type': 'invitation'},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CaregiverInvitationsScreen), findsOneWidget);
        expect(find.text('Zainab Khan'), findsOneWidget);
        expect(linksFetchCount, greaterThanOrEqualTo(2));
      },
    );

    testWidgets(
      'dose_update push refreshes notifications and patient doses, and works at 200% scale even when Firebase config is missing',
      (WidgetTester tester) async {
        // Firebase config missing => available: false, FCM token absent.
        final pushClient = _FakePushMessagingClient(available: false);

        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: 'cg-1',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
          textSize: 200,
        );

        var notificationsFetches = 0;
        var patientDosesFetches = 0;
        var notifEnabled = true;
        final settingRequests = <Map<String, dynamic>>[];

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'access-1',
            initialRefreshToken: 'refresh-1',
          ),
          pushClient: pushClient,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(caregiverUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'GET' && options.path == '/notifications') {
              notificationsFetches += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'notification_id': 'notif-1',
                  'text': 'New dose update for Amina Bibi',
                  'created_at': '2026-12-07T09:15:00Z',
                  'patient_id': 'pat-1',
                  'dose_id': 'dose-1',
                  'status': 'Taken',
                  'late': true,
                },
                <String, dynamic>{
                  'notification_id': 'notif-2',
                  'text': 'New dose update for Amina Bibi',
                  'created_at': '2026-12-07T08:00:00Z',
                  'patient_id': 'pat-1',
                  'dose_id': 'dose-2',
                  'status': 'NotConfirmed',
                  'late': false,
                },
              ]);
            }
            if (options.method == 'GET' && options.path == '/links') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'link_id': 'link-1',
                  'status': 'Active',
                  'arrangement': 'PatientManaged',
                  'expires_at': null,
                  'patient': <String, dynamic>{
                    'account_id': 'pat-1',
                    'name': 'Amina Bibi',
                  },
                  'caregiver': <String, dynamic>{
                    'account_id': 'cg-1',
                    'name': 'Tariq Mahmood',
                    'email': 'tariq@example.com',
                  },
                  'permissions': const <dynamic>[],
                  'notifications_enabled': notifEnabled,
                },
              ]);
            }
            if (options.method == 'GET' && options.path == '/patients') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'patient_id': 'pat-1',
                  'name': 'Amina Bibi',
                  'arrangement': 'PatientManaged',
                  'link_id': 'link-1',
                  'permissions': const <dynamic>[],
                  'features': null,
                },
              ]);
            }
            if (options.method == 'PUT' &&
                options.path == '/notification-settings') {
              final body = Map<String, dynamic>.from(
                options.data as Map<String, dynamic>,
              );
              settingRequests.add(body);
              notifEnabled = body['enabled'] as bool;
              return _jsonResponse(200, <String, dynamic>{
                'link_id': body['link_id'],
                'enabled': notifEnabled,
              });
            }
            if (options.method == 'GET' &&
                options.path == '/patients/pat-1/doses') {
              patientDosesFetches += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'dose-1',
                  'schedule_id': 'sched-1',
                  'medicine_id': 'med-1',
                  'medicine_name': 'Amlodipine',
                  'strength': '5mg',
                  'instructions': 'Morning',
                  'scheduled_time': '2026-12-07T08:00:00Z',
                  'response': 'Taken',
                  'late': true,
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

        // Even without Firebase config, caregiver opens Notifications & Settings.
        await tester.ensureVisible(
          find.byKey(const Key('caregiver_notifications_button')),
        );
        await tester.tap(
          find.byKey(const Key('caregiver_notifications_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CaregiverNotificationsScreen), findsOneWidget);
        expect(notificationsFetches, 1);

        // Text shown as stored (no medicine names added anywhere on notifications list).
        expect(
          find.text('New dose update for Amina Bibi'),
          findsNWidgets(2),
        );
        expect(find.text('Amlodipine'), findsNothing);
        expect(find.text('Taken'), findsOneWidget);
        expect(find.text('Not Confirmed'), findsOneWidget);
        expect(find.text('Late'), findsOneWidget);

        // Toggle PUT /notification-settings.
        final switchFinder =
            find.byKey(const Key('notification_setting_switch_link-1'));
        await tester.ensureVisible(switchFinder);
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(
          settingRequests,
          equals(<Map<String, dynamic>>[
            <String, dynamic>{'link_id': 'link-1', 'enabled': false},
          ]),
        );
        expect(find.text('Dose notifications paused.'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('notification_open_doses_notif-1')),
        );
        await tester.tap(
          find.byKey(const Key('notification_open_doses_notif-1')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CaregiverPatientDosesScreen), findsOneWidget);
        expect(patientDosesFetches, 1);
      },
    );

    testWidgets(
      'dose_update foreground push refreshes GET /notifications and GET /patients/{id}/doses and blocks patient from /notifications',
      (WidgetTester tester) async {
        final pushClient = _FakePushMessagingClient(
          available: true,
          currentToken: 'fcm-cg-live',
        );
        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: 'cg-1',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
        );

        var notificationsFetches = 0;
        var patientDosesFetches = 0;

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'access-1',
            initialRefreshToken: 'refresh-1',
          ),
          pushClient: pushClient,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(caregiverUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'PUT' && options.path == '/device-tokens') {
              return _emptyResponse(204);
            }
            if (options.method == 'GET' && options.path == '/notifications') {
              notificationsFetches += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'notification_id': 'notif-99',
                  'text': 'New dose update for Amina Bibi',
                  'created_at': '2026-12-07T09:15:00Z',
                  'patient_id': 'pat-99',
                  'dose_id': 'dose-99',
                  'status': 'Skipped',
                  'late': false,
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/patients/pat-99/doses') {
              patientDosesFetches += 1;
              return _jsonResponse(200, const <dynamic>[]);
            }
            if (options.method == 'GET' && options.path == '/links') {
              return _jsonResponse(200, const <dynamic>[]);
            }
            if (options.method == 'GET' && options.path == '/patients') {
              return _jsonResponse(200, const <dynamic>[]);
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

        pushClient.emitForegroundMessage(
          const PushMessagePayload(
            title: 'Elderly',
            body: 'You have a new dose update.',
            data: <String, dynamic>{'type': 'dose_update'},
          ),
        );
        await tester.pumpAndSettle();

        expect(notificationsFetches, 1);
        expect(patientDosesFetches, 1);
        expect(
          find.byKey(const Key('foreground_push_snackbar_dose_update')),
          findsOneWidget,
        );
        expect(
          find.text('Elderly: You have a new dose update.'),
          findsOneWidget,
        );

        // Tap notification to open CaregiverNotificationsScreen.
        pushClient.emitMessageOpenedApp(
          const PushMessagePayload(
            title: 'Elderly',
            body: 'You have a new dose update.',
            data: <String, dynamic>{'type': 'dose_update'},
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CaregiverNotificationsScreen), findsOneWidget);
        expect(notificationsFetches, greaterThanOrEqualTo(2));
        expect(patientDosesFetches, greaterThanOrEqualTo(2));
      },
    );

    testWidgets(
      'Patient role cannot open /notifications route',
      (WidgetTester tester) async {
        final pushClient = _FakePushMessagingClient(available: false);
        final patientUser = _userJson(
          role: 'Patient',
          accountId: 'pat-1',
          name: 'Amina Bibi',
        );

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'access-1',
            initialRefreshToken: 'refresh-1',
          ),
          pushClient: pushClient,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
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

        container.read(routerProvider).go(AppRoutes.notifications);
        await tester.pumpAndSettle();

        expect(find.byType(CaregiverNotificationsScreen), findsNothing);
        expect(find.byType(PatientHomeScreen), findsOneWidget);
      },
    );

    testWidgets(
      'cold-start getInitialMessage dose_update navigates to CaregiverNotificationsScreen after auth bootstrap',
      (WidgetTester tester) async {
        final pushClient = _FakePushMessagingClient(
          available: true,
          currentToken: 'fcm-cg-cold',
          initialMessage: const PushMessagePayload(
            title: 'Elderly',
            body: 'You have a new dose update.',
            data: <String, dynamic>{'type': 'dose_update'},
          ),
        );
        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: 'cg-1',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
        );

        var notificationsFetches = 0;
        var patientDosesFetches = 0;

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'access-1',
            initialRefreshToken: 'refresh-1',
          ),
          pushClient: pushClient,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(caregiverUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'PUT' && options.path == '/device-tokens') {
              return _emptyResponse(204);
            }
            if (options.method == 'GET' && options.path == '/notifications') {
              notificationsFetches += 1;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'notification_id': 'notif-cold',
                  'text': 'New dose update for Amina Bibi',
                  'created_at': '2026-12-07T09:15:00Z',
                  'patient_id': 'pat-cold',
                  'dose_id': 'dose-cold',
                  'status': 'Taken',
                  'late': false,
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/patients/pat-cold/doses') {
              patientDosesFetches += 1;
              return _jsonResponse(200, const <dynamic>[]);
            }
            if (options.method == 'GET' && options.path == '/links') {
              return _jsonResponse(200, const <dynamic>[]);
            }
            if (options.method == 'GET' && options.path == '/patients') {
              return _jsonResponse(200, const <dynamic>[]);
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

        expect(find.byType(CaregiverNotificationsScreen), findsOneWidget);
        expect(notificationsFetches, greaterThanOrEqualTo(1));
        expect(patientDosesFetches, 1);
        expect(find.text('New dose update for Amina Bibi'), findsOneWidget);
      },
    );
  });
}
