import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/presentation/screens/sign_in_screen.dart';
import 'package:medi_vision/features/deletion/data/deletion_repository.dart';
import 'package:medi_vision/features/deletion/domain/deletion_models.dart';
import 'package:medi_vision/features/doses/data/dose_local_store.dart';
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/faces/data/face_camera_picker.dart';
import 'package:medi_vision/features/faces/data/face_local_store.dart';
import 'package:medi_vision/features/faces/domain/face_matcher.dart';
import 'package:medi_vision/features/faces/domain/face_models.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';
import 'package:medi_vision/features/medicines/domain/ocr_models.dart';
import 'package:medi_vision/features/medicines/presentation/screens/medicine_review_screen.dart';
import 'package:medi_vision/features/settings/presentation/settings_screen.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';
import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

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
  }) async {}

  @override
  Future<void> cancelAll() async {}
}

class _FakeFaceCameraPicker implements FaceCameraPicker {
  _FakeFaceCameraPicker(this._photo);

  final PickedImageData _photo;

  @override
  Future<PickedImageData?> captureFacePhoto() async => _photo;
}

class _FakeFaceMatcher implements FaceMatcher {
  _FakeFaceMatcher(this._outcome);

  final FaceMatchOutcomeType _outcome;

  @override
  Future<FaceMatchResult> match({
    required Uint8List imageBytes,
    required List<FaceEnrolment> enrolledFaces,
  }) async {
    switch (_outcome) {
      case FaceMatchOutcomeType.possibleMatch:
        return FaceMatchResult.possibleMatch(
          enrolment: enrolledFaces.first,
          score: 0.9,
        );
      case FaceMatchOutcomeType.notRecognised:
        return const FaceMatchResult.notRecognised();
      case FaceMatchOutcomeType.unableToRecognise:
        return const FaceMatchResult.unableToRecognise();
    }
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
  String accountId = 'pat-1',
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
    'date_of_birth': '1952-03-10',
    'timezone': 'Asia/Karachi',
    'features': features,
  };
}

Map<String, dynamic> _tokenOutJson(Map<String, dynamic> user) {
  return <String, dynamic>{
    'access_token': 'access-1',
    'refresh_token': 'refresh-1',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': user,
  };
}

ProviderContainer _createTestContainer({
  required _InMemoryTokenStorage tokenStorage,
  required ElderlyDatabase database,
  required _AdapterHandler handler,
  FaceCameraPicker? cameraPicker,
  FaceMatcher? faceMatcher,
}) {
  return ProviderContainer(
    overrides: <Override>[
      tokenStorageProvider.overrideWithValue(tokenStorage),
      displaySettingsStorageProvider.overrideWithValue(
        _InMemoryDisplaySettingsStorage(),
      ),
      notificationServiceProvider.overrideWithValue(_FakeNotificationService()),
      elderlyDatabaseProvider.overrideWith((Ref ref) {
        ref.onDispose(() async {
          await database.close();
        });
        return database;
      }),
      if (cameraPicker != null)
        faceCameraPickerProvider.overrideWithValue(cameraPicker),
      if (faceMatcher != null) faceMatcherProvider.overrideWithValue(faceMatcher),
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

  group('UC-15 Account Deletion & Cleanup', () {
    testWidgets(
      'patient schedules deletion after confirmation, cancels via PUT {status: Cancelled}, and handles 409 cannot_cancel',
      (WidgetTester tester) async {
        final db = ElderlyDatabase.inMemory();
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-1',
          initialRefreshToken: 'refresh-1',
        );
        final patientUser = _userJson(role: 'Patient', accountId: 'pat-1');

        final serverRequests = <Map<String, dynamic>>[];
        final putBodies = <Map<String, dynamic>>[];
        var rejectCancelWith409 = false;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          database: db,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' &&
                options.path == '/deletion-requests') {
              return _jsonResponse(200, serverRequests);
            }
            if (options.method == 'POST' &&
                options.path == '/deletion-requests') {
              final item = <String, dynamic>{
                'request_id': 'del-1',
                'status': 'Scheduled',
                'submitted_at': '2026-12-07T10:00:00Z',
                'scheduled_for': '2026-12-14T10:00:00Z',
              };
              serverRequests
                ..clear()
                ..add(item);
              return _jsonResponse(201, item);
            }
            if (options.method == 'PUT' &&
                options.path == '/deletion-requests/del-1') {
              final body = Map<String, dynamic>.from(
                options.data as Map<String, dynamic>,
              );
              putBodies.add(body);
              if (rejectCancelWith409) {
                return _jsonResponse(409, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'cannot_cancel',
                    'message': 'This request can no longer be cancelled.',
                  },
                });
              }
              final updated = <String, dynamic>{
                'request_id': 'del-1',
                'status': 'Cancelled',
                'submitted_at': '2026-12-07T10:00:00Z',
                'scheduled_for': '2026-12-14T10:00:00Z',
              };
              serverRequests
                ..clear()
                ..add(updated);
              return _jsonResponse(200, updated);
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
          find.byKey(const Key('home_settings_button')),
        );
        await tester.tap(find.byKey(const Key('home_settings_button')));
        await tester.pumpAndSettle();

        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(
          find.byKey(const Key('settings_account_deletion_section')),
          findsOneWidget,
        );
        expect(find.textContaining('7 days'), findsWidgets);
        expect(find.textContaining('1 year'), findsOneWidget);

        // Request deletion -> confirmation dialog -> confirm.
        await tester.ensureVisible(
          find.byKey(const Key('deletion_request_button')),
        );
        await tester.tap(find.byKey(const Key('deletion_request_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('deletion_confirm_dialog')), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('deletion_dialog_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Scheduled'), findsOneWidget);
        expect(find.byKey(const Key('deletion_cancel_button')), findsOneWidget);

        // First test 409 cannot_cancel when the 7-day window is over.
        rejectCancelWith409 = true;
        await tester.ensureVisible(
          find.byKey(const Key('deletion_cancel_button')),
        );
        await tester.tap(find.byKey(const Key('deletion_cancel_button')));
        await tester.pumpAndSettle();
        expect(putBodies.last, <String, dynamic>{'status': 'Cancelled'});
        expect(
          find.text('This request can no longer be cancelled.'),
          findsOneWidget,
        );

        // Now cancel within window -> Cancelled.
        rejectCancelWith409 = false;
        await tester.ensureVisible(
          find.byKey(const Key('deletion_cancel_button')),
        );
        await tester.tap(find.byKey(const Key('deletion_cancel_button')));
        await tester.pumpAndSettle();
        expect(find.text('Cancelled'), findsOneWidget);
        expect(
          find.byKey(const Key('deletion_request_button')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'caregiver sees created-profiles warning; paired passwordless phone hides account deletion',
      (WidgetTester tester) async {
        final db = ElderlyDatabase.inMemory();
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
          database: db,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(caregiverUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'GET' &&
                options.path == '/deletion-requests') {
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

        await tester.ensureVisible(
          find.byKey(const Key('home_settings_button')),
        );
        await tester.tap(find.byKey(const Key('home_settings_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('deletion_caregiver_profiles_warning')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('deletion_audit_retention_notice')),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const Key('deletion_request_button')),
        );
        await tester.tap(find.byKey(const Key('deletion_request_button')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('patient profiles you created'),
          findsWidgets,
        );
        await tester.tap(
          find.byKey(const Key('deletion_dialog_cancel_button')),
        );
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'paired phone hides deletion action and dead refresh clears secure storage and local SQLite data',
      (WidgetTester tester) async {
        // Part A: paired passwordless phone hides deletion completely.
        final pairedDb = ElderlyDatabase.inMemory();
        final pairedUser = _userJson(
          role: 'Patient',
          accountId: 'pat-paired',
          name: 'Paired Patient',
          email: null,
          features: <String, bool>{
            'PersonalHealthWallet': false,
            'MedicineReminders': false,
            'FaceRecognition': false,
          },
        );
        var deletionGetCalls = 0;

        final pairedContainer = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'paired-access',
            initialRefreshToken: 'paired-refresh',
          ),
          database: pairedDb,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(pairedUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, pairedUser);
            }
            if (options.path == '/deletion-requests') {
              deletionGetCalls += 1;
              return _jsonResponse(200, const <dynamic>[]);
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(pairedContainer.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: pairedContainer,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('home_settings_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_account_deletion_section')),
          findsNothing,
        );
        expect(find.byKey(const Key('deletion_request_button')), findsNothing);
        expect(deletionGetCalls, 0);

        // Part B: dead refresh after deletion completion clears tokens + SQLite data.
        final completedDb = ElderlyDatabase.inMemory();
        final doseStore = DoseLocalStore(completedDb);
        await doseStore.upsertCachedDose(
          'pat-deleted',
          DoseItem(
            doseId: 'dose-1',
            scheduleId: 'sched-1',
            medicineId: 'med-1',
            medicineName: 'Aspirin',
            scheduledTime: DateTime.utc(2026, 12, 7, 8),
            late: false,
          ),
        );
        await doseStore.enqueueResponse(
          doseId: 'dose-1',
          patientId: 'pat-deleted',
          response: DoseResponseType.taken,
          respondedAt: DateTime.utc(2026, 12, 7, 8, 5),
        );
        final faceStore = FaceLocalStore(completedDb);
        await faceStore.upsertEnrolment(
          FaceEnrolment(
            enrolmentId: 'enr-1',
            patientId: 'pat-deleted',
            name: 'Sana',
            relationshipOrRole: 'Daughter',
            consentTime: DateTime.utc(2026, 12, 1),
            signature: List<double>.filled(128, 0.1),
          ),
        );
        await faceStore.enqueuePendingDeletion(
          enrolmentId: 'enr-2',
          patientId: 'pat-deleted',
        );

        final deadTokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'stale-access',
          initialRefreshToken: 'deleted-refresh',
        );

        final deadContainer = _createTestContainer(
          tokenStorage: deadTokenStorage,
          database: completedDb,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(401, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'invalid_token',
                  'message': 'Your session has ended. Please sign in again.',
                },
              });
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(deadContainer.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: deadContainer,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SignInScreen), findsOneWidget);
        expect(await deadTokenStorage.readAccessToken(), isNull);
        expect(await deadTokenStorage.readRefreshToken(), isNull);
        expect(await doseStore.getCachedDoses('pat-deleted'), isEmpty);
        expect(await doseStore.getPendingResponses('pat-deleted'), isEmpty);
        expect(await faceStore.getEnrolments('pat-deleted'), isEmpty);
        expect(await faceStore.getPendingDeletions('pat-deleted'), isEmpty);
      },
    );

    testWidgets(
      'active-session dead refresh clears secure storage and SQLite data',
      (WidgetTester tester) async {
        // Verify DeletionStatus.submitted and DeletionStatus.completed parsing + error codes.
        final db = ElderlyDatabase.inMemory();
        final doseStore = DoseLocalStore(db);
        final faceStore = FaceLocalStore(db);
        final patientUser = _userJson(role: 'Patient', accountId: 'pat-live');
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'live-access',
          initialRefreshToken: 'live-refresh',
        );
        var accountDeletedOnServer = false;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          database: db,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              if (accountDeletedOnServer) {
                return _jsonResponse(401, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'invalid_token',
                    'message': 'Your session has ended. Please sign in again.',
                  },
                });
              }
              return _jsonResponse(200, _tokenOutJson(patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              if (accountDeletedOnServer) {
                return _jsonResponse(401, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'invalid_token',
                    'message': 'Token expired.',
                  },
                });
              }
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' &&
                options.path == '/deletion-requests') {
              if (accountDeletedOnServer) {
                return _jsonResponse(401, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'invalid_token',
                    'message': 'Token expired.',
                  },
                });
              }
              return _jsonResponse(200, const <dynamic>[]);
            }
            if (options.method == 'POST' &&
                options.path == '/deletion-requests') {
              return _jsonResponse(403, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'account_only',
                  'message':
                      'A caregiver manages this profile and can request its deletion.',
                },
              });
            }
            if (options.method == 'PUT' &&
                options.path == '/deletion-requests/del-1') {
              final body = Map<String, dynamic>.from(
                options.data as Map<String, dynamic>,
              );
              if (body['status'] != 'Cancelled') {
                return _jsonResponse(422, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'invalid_status',
                    'message': 'Only Cancelled can be set by the user.',
                  },
                });
              }
            }
            return _jsonResponse(404, <String, dynamic>{});
          },
        );
        addTearDown(container.dispose);

        // Seed local SQLite while active before mounting ElderlyApp, then simulate
        // completed deletion on server and trigger an authenticated UI request.
        await doseStore.upsertCachedDose(
          'pat-live',
          DoseItem(
            doseId: 'dose-live',
            scheduleId: 'sched-live',
            medicineId: 'med-live',
            medicineName: 'Aspirin',
            scheduledTime: DateTime.utc(2026, 12, 7, 9),
            late: false,
          ),
        );
        await faceStore.upsertEnrolment(
          FaceEnrolment(
            enrolmentId: 'enr-live',
            patientId: 'pat-live',
            name: 'Sana',
            relationshipOrRole: 'Daughter',
            consentTime: DateTime.utc(2026, 12, 1),
            signature: List<double>.filled(128, 0.3),
          ),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(PatientHomeScreen), findsOneWidget);

        accountDeletedOnServer = true;
        // Navigate to Settings so AccountDeletionSection calls GET /deletion-requests -> 401 -> refresh 401.
        await tester.ensureVisible(
          find.byKey(const Key('home_settings_button')),
        );
        await tester.tap(find.byKey(const Key('home_settings_button')));
        await tester.pumpAndSettle();

        expect(find.byType(SignInScreen), findsOneWidget);
        expect(await tokenStorage.readAccessToken(), isNull);
        expect(await tokenStorage.readRefreshToken(), isNull);
        expect(await doseStore.getCachedDoses('pat-live'), isEmpty);
        expect(await faceStore.getEnrolments('pat-live'), isEmpty);
      },
    );

    test(
      'DeletionStatus maps all 4 values and DeletionRepository surfaces 403 account_only and 422 invalid_status',
      () async {
        expect(DeletionStatus.fromApi('Submitted'), DeletionStatus.submitted);
        expect(DeletionStatus.fromApi('Scheduled'), DeletionStatus.scheduled);
        expect(DeletionStatus.fromApi('Cancelled'), DeletionStatus.cancelled);
        expect(DeletionStatus.fromApi('Completed'), DeletionStatus.completed);

        final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:8000'));
        dio.httpClientAdapter = _FakeHttpClientAdapter((
          RequestOptions options,
        ) async {
          if (options.method == 'POST' &&
              options.path == '/deletion-requests') {
            return _jsonResponse(403, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'account_only',
                'message':
                    'A caregiver manages this profile and can request its deletion.',
              },
            });
          }
          if (options.method == 'PUT' &&
              options.path == '/deletion-requests/del-1') {
            final body = Map<String, dynamic>.from(
              options.data as Map<String, dynamic>,
            );
            if (body['status'] != 'Cancelled') {
              return _jsonResponse(422, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'invalid_status',
                  'message': 'Only Cancelled can be set by the user.',
                },
              });
            }
          }
          return _jsonResponse(404, <String, dynamic>{});
        });

        final repo = DeletionRepository(dio);
        await expectLater(
          repo.requestDeletion(),
          throwsA(
            isA<ApiError>()
                .having((ApiError e) => e.statusCode, 'statusCode', 403)
                .having((ApiError e) => e.code, 'code', 'account_only'),
          ),
        );
        await expectLater(
          repo.updateDeletionStatus(
            requestId: 'del-1',
            status: DeletionStatus.completed,
          ),
          throwsA(
            isA<ApiError>()
                .having((ApiError e) => e.statusCode, 'statusCode', 422)
                .having((ApiError e) => e.code, 'code', 'invalid_status'),
          ),
        );
      },
    );
  });

  group('Final Accessibility Pass (200% text size + high contrast)', () {
    testWidgets(
      'Home, OCR Review, Dose Answer, and Face Result screens remain readable and reachable at 200% scale in high contrast with exact status words',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = ElderlyDatabase.inMemory();
        await FaceLocalStore(db).upsertEnrolment(
          FaceEnrolment(
            enrolmentId: 'enr-1',
            patientId: 'pat-1',
            name: 'Sana Bibi',
            relationshipOrRole: 'Daughter',
            consentTime: DateTime.utc(2026, 12, 1),
            signature: List<double>.filled(128, 0.2),
          ),
        );

        final patientUser = _userJson(
          role: 'Patient',
          accountId: 'pat-1',
          textSize: 200,
          highContrast: true,
        );

        final cameraPicker = _FakeFaceCameraPicker(
          PickedImageData(
            bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
            filename: 'probe.jpg',
          ),
        );

        final container = _createTestContainer(
          tokenStorage: _InMemoryTokenStorage(
            initialAccessToken: 'access-1',
            initialRefreshToken: 'refresh-1',
          ),
          database: db,
          cameraPicker: cameraPicker,
          faceMatcher: _FakeFaceMatcher(FaceMatchOutcomeType.possibleMatch),
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' && options.path == '/doses') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'dose_id': 'dose-pending',
                  'schedule_id': 'sched-1',
                  'medicine_id': 'med-1',
                  'medicine_name': 'Metformin',
                  'strength': '500mg',
                  'instructions': 'After meal',
                  'scheduled_time': DateTime.now()
                      .toUtc()
                      .add(const Duration(minutes: 10))
                      .toIso8601String(),
                  'response': null,
                  'late': false,
                },
                <String, dynamic>{
                  'dose_id': 'dose-missed',
                  'schedule_id': 'sched-2',
                  'medicine_id': 'med-2',
                  'medicine_name': 'Amlodipine',
                  'strength': '5mg',
                  'instructions': 'Morning',
                  'scheduled_time': DateTime.now()
                      .toUtc()
                      .subtract(const Duration(hours: 3))
                      .toIso8601String(),
                  'response': 'NotConfirmed',
                  'late': false,
                },
                <String, dynamic>{
                  'dose_id': 'dose-taken',
                  'schedule_id': 'sched-3',
                  'medicine_id': 'med-3',
                  'medicine_name': 'Atorvastatin',
                  'strength': '20mg',
                  'instructions': 'Bedtime',
                  'scheduled_time': DateTime.now()
                      .toUtc()
                      .subtract(const Duration(hours: 2))
                      .toIso8601String(),
                  'response': 'Taken',
                  'late': true,
                },
                <String, dynamic>{
                  'dose_id': 'dose-skipped',
                  'schedule_id': 'sched-4',
                  'medicine_id': 'med-4',
                  'medicine_name': 'Vitamin D',
                  'strength': '1000IU',
                  'instructions': 'With lunch',
                  'scheduled_time': DateTime.now()
                      .toUtc()
                      .subtract(const Duration(hours: 1))
                      .toIso8601String(),
                  'response': 'Skipped',
                  'late': false,
                },
              ]);
            }
            if (options.method == 'GET' && options.path == '/enrolments') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'enrolment_id': 'enr-1',
                  'patient_id': 'pat-1',
                  'name': 'Sana Bibi',
                  'relationship_or_role': 'Daughter',
                  'consent_time': '2026-12-01T00:00:00Z',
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

        // 1. Home screen at 200% + High Contrast.
        expect(find.byType(PatientHomeScreen), findsOneWidget);
        final homeContext = tester.element(find.byType(PatientHomeScreen));
        expect(MediaQuery.of(homeContext).textScaler, const TextScaler.linear(2.0));
        expect(Theme.of(homeContext).colorScheme.primary, const Color(0xFF000000));

        // 2. Dose answer screen at 200% + High Contrast.
        await tester.ensureVisible(
          find.byKey(const Key('patient_feature_MedicineReminders')),
        );
        await tester.tap(
          find.byKey(const Key('patient_feature_MedicineReminders')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dose_status_dose-taken')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('dose_status_dose-taken')),
            matching: find.text('Taken'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('dose_status_dose-skipped')),
            matching: find.text('Skipped'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('dose_status_dose-missed')),
            matching: find.text('Not Confirmed'),
          ),
          findsOneWidget,
        );
        expect(find.text('Late'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('dose_taken_button_dose-pending')),
        );
        await tester.ensureVisible(
          find.byKey(const Key('dose_skipped_button_dose-pending')),
        );

        // 3. Face result screen at 200% + High Contrast.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('patient_feature_FaceRecognition')),
        );
        await tester.tap(
          find.byKey(const Key('patient_feature_FaceRecognition')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('faces_recognise_button')),
        );
        await tester.tap(find.byKey(const Key('faces_recognise_button')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('face_recognise_capture_button')),
        );
        await tester.tap(find.byKey(const Key('face_recognise_capture_button')));
        await tester.pumpAndSettle();

        expect(find.text('possible match'), findsOneWidget);
        expect(find.text('Sana Bibi'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('face_result_try_again_button')),
        );

        // 4. OCR review screen at 200% + High Contrast.
        unawaited(
          container.read(routerProvider).push(
            AppRoutes.ownMedicineReviewPath('med-ocr-1'),
            extra: const MedicineReviewRouteArgs(
              ocrLines: <String>['Metformin 500mg', 'Take after breakfast'],
              ocrMessage: 'Please review the medicine details.',
              processingMs: 120,
              medicine: WalletMedicine(
                medicineId: 'med-ocr-1',
                patientId: 'pat-1',
                name: 'Metformin',
                strength: '500mg',
                instructions: 'After breakfast',
                source: 'OCR',
                status: 'Unreviewed',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MedicineReviewScreen), findsOneWidget);
        expect(find.text('Unreviewed'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('medicine_confirm_button')),
        );
        await tester.ensureVisible(
          find.byKey(const Key('medicine_save_changes_button')),
        );
      },
    );
  });
}
