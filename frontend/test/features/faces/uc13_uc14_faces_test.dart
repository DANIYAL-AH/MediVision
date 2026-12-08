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
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';
import 'package:medi_vision/features/faces/data/face_camera_picker.dart';
import 'package:medi_vision/features/faces/data/face_local_store.dart';
import 'package:medi_vision/features/faces/domain/face_matcher.dart';
import 'package:medi_vision/features/faces/domain/face_models.dart';
import 'package:medi_vision/features/faces/presentation/screens/face_recognise_screen.dart';
import 'package:medi_vision/features/faces/presentation/screens/faces_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';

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
  _FakeFaceCameraPicker({this.nextPhoto});

  PickedImageData? nextPhoto;
  int captureCalls = 0;

  @override
  Future<PickedImageData?> captureFacePhoto() async {
    captureCalls += 1;
    return nextPhoto;
  }
}

class _ConfigurableFaceMatcher implements FaceMatcher {
  _ConfigurableFaceMatcher(this._onMatch);

  final FaceMatchResult Function(
    Uint8List imageBytes,
    List<FaceEnrolment> enrolledFaces,
  ) _onMatch;

  @override
  Future<FaceMatchResult> match({
    required Uint8List imageBytes,
    required List<FaceEnrolment> enrolledFaces,
  }) async {
    return _onMatch(imageBytes, enrolledFaces);
  }
}

class _TestMobileFaceNetMatcher extends MobileFaceNetMatcherBase {
  const _TestMobileFaceNetMatcher(this._probe);

  final List<double>? _probe;

  @override
  Future<List<double>?> extractEmbedding112x112(Uint8List imageBytes) async {
    return _probe;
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

List<double> _sampleSignature(double seed) {
  return List<double>.generate(128, (int i) => (seed + i * 0.001));
}

Map<String, dynamic> _userJson({
  required String role,
  String accountId = 'pat-1',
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
    'access_token': 'access-1',
    'refresh_token': 'refresh-1',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': user,
  };
}

ProviderContainer _createTestContainer({
  required _AdapterHandler handler,
  required ElderlyDatabase database,
  _FakeFaceCameraPicker? cameraPicker,
  FaceMatcher? faceMatcher,
}) {
  final tokenStorage = _InMemoryTokenStorage(
    initialAccessToken: 'access-1',
    initialRefreshToken: 'refresh-1',
  );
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

  group('FaceMatcher & Preprocessing Seam Unit Tests', () {
    test('DevelopmentFaceMatcher never claims a real identity', () async {
      const matcher = DevelopmentFaceMatcher();
      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final enrolled = <FaceEnrolment>[
        FaceEnrolment(
          enrolmentId: 'enr-1',
          patientId: 'pat-1',
          name: 'Tariq',
          relationshipOrRole: 'Son',
          consentTime: DateTime.utc(2026, 12, 1),
          signature: FacePreprocessingSpec.l2Normalize(_sampleSignature(0.2)),
        ),
      ];

      final res = await matcher.match(
        imageBytes: bytes,
        enrolledFaces: enrolled,
      );
      expect(res.outcome, FaceMatchOutcomeType.unableToRecognise);
      expect(res.matchedEnrolment, isNull);
    });

    test('FacePreprocessingSpec normalizes 112x112 RGB and matches with L2 cosine threshold', () async {
      expect(
        FacePreprocessingSpec.normalizeChannel(0),
        closeTo(-127.5 / 128.0, 1e-6),
      );
      expect(
        FacePreprocessingSpec.normalizeChannel(255),
        closeTo(127.5 / 128.0, 1e-6),
      );
      final rgb = List<int>.filled(112 * 112 * 3, 128);
      final tensor = FacePreprocessingSpec.normalizeRgb112x112(rgb);
      expect(tensor.length, 112 * 112 * 3);
      expect(tensor.first, closeTo(0.5 / 128.0, 1e-6));

      final storedVec = FacePreprocessingSpec.l2Normalize(
        List<double>.generate(128, (int i) => i == 0 ? 1.0 : 0.0),
      );
      final orthoVec = FacePreprocessingSpec.l2Normalize(
        List<double>.generate(128, (int i) => i == 1 ? 1.0 : 0.0),
      );
      final enrolled = <FaceEnrolment>[
        FaceEnrolment(
          enrolmentId: 'enr-1',
          patientId: 'pat-1',
          name: 'Sana',
          relationshipOrRole: 'Daughter',
          consentTime: DateTime.utc(2026, 12, 1),
          signature: storedVec,
        ),
      ];

      final matched = await _TestMobileFaceNetMatcher(storedVec).match(
        imageBytes: Uint8List.fromList(<int>[1, 2, 3]),
        enrolledFaces: enrolled,
      );
      expect(matched.outcome, FaceMatchOutcomeType.possibleMatch);
      expect(matched.matchedEnrolment?.name, 'Sana');
      expect(matched.similarityScore, greaterThanOrEqualTo(kFaceMatchSimilarityThreshold));

      final notMatched = await _TestMobileFaceNetMatcher(orthoVec).match(
        imageBytes: Uint8List.fromList(<int>[1, 2, 3]),
        enrolledFaces: enrolled,
      );
      expect(notMatched.outcome, FaceMatchOutcomeType.notRecognised);
      expect(notMatched.matchedEnrolment, isNull);

      final unable = await const _TestMobileFaceNetMatcher(null).match(
        imageBytes: Uint8List.fromList(<int>[1, 2, 3]),
        enrolledFaces: enrolled,
      );
      expect(unable.outcome, FaceMatchOutcomeType.unableToRecognise);
    });
  });

  group('UC-13 & UC-14 Face Enrolment and On-Phone Recognition UI', () {
    testWidgets(
      'consent false returns 422 consent_required and does not open the camera flow; consent true uploads and stores 128 floats in SQLite',
      (WidgetTester tester) async {
        final db = ElderlyDatabase.inMemory();
        final cameraPicker = _FakeFaceCameraPicker(
          nextPhoto: PickedImageData(
            bytes: Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0]),
            filename: 'tariq.jpg',
          ),
        );
        final patientUser = _userJson(role: 'Patient', accountId: 'pat-1');

        final enrolPayloads = <Map<String, dynamic>>[];
        var faceUploadAttempt = 0;
        var storedOnServer = false;

        final container = _createTestContainer(
          database: db,
          cameraPicker: cameraPicker,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' && options.path == '/enrolments') {
              if (!storedOnServer) {
                return _jsonResponse(200, const <dynamic>[]);
              }
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'enrolment_id': 'enr-101',
                  'patient_id': 'pat-1',
                  'name': 'Tariq Mahmood',
                  'relationship_or_role': 'Son',
                  'consent_time': '2026-12-07T10:00:00Z',
                },
              ]);
            }
            if (options.method == 'POST' && options.path == '/enrolments') {
              final body = Map<String, dynamic>.from(
                options.data as Map<String, dynamic>,
              );
              enrolPayloads.add(body);
              if (body['consent_given'] != true) {
                return _jsonResponse(422, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'consent_required',
                    'message':
                        'The person must agree before a face image is captured.',
                  },
                });
              }
              return _jsonResponse(201, <String, dynamic>{
                'enrolment_id': 'enr-101',
                'patient_id': 'pat-1',
                'name': body['name'],
                'relationship_or_role': body['relationship_or_role'],
                'consent_time': '2026-12-07T10:00:00Z',
              });
            }
            if (options.method == 'POST' &&
                options.path == '/enrolments/enr-101/face') {
              faceUploadAttempt += 1;
              if (faceUploadAttempt == 1) {
                return _jsonResponse(422, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'no_usable_face',
                    'message':
                        'No clear face was found. Please try again in better light.',
                  },
                });
              }
              storedOnServer = true;
              return _jsonResponse(200, <String, dynamic>{
                'enrolment_id': 'enr-101',
                'signature': _sampleSignature(0.1),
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

        expect(find.byType(PatientHomeScreen), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('patient_feature_FaceRecognition')),
        );
        await tester.tap(
          find.byKey(const Key('patient_feature_FaceRecognition')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FacesScreen), findsOneWidget);
        await tester.tap(find.byKey(const Key('faces_add_button')));
        await tester.pumpAndSettle();

        // Consent notice is visible and camera step is NOT shown yet.
        expect(find.byKey(const Key('face_enrol_consent_notice')), findsOneWidget);
        expect(find.byKey(const Key('face_enrol_camera_step_card')), findsNothing);
        expect(find.byKey(const Key('face_enrol_take_photo_button')), findsNothing);

        await tester.enterText(
          find.byKey(const Key('face_enrol_name_field')),
          'Tariq Mahmood',
        );
        await tester.enterText(
          find.byKey(const Key('face_enrol_relationship_field')),
          'Son',
        );

        // Submit WITHOUT tapping "I agree" (consent_given: false).
        await tester.ensureVisible(
          find.byKey(const Key('face_enrol_consent_submit_button')),
        );
        await tester.tap(
          find.byKey(const Key('face_enrol_consent_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(enrolPayloads, hasLength(1));
        expect(enrolPayloads.first['consent_given'], isFalse);
        expect(enrolPayloads.first['patient_id'], isNull);
        expect(
          find.text('The person must agree before a face image is captured.'),
          findsOneWidget,
        );
        // Camera flow MUST NOT have opened.
        expect(cameraPicker.captureCalls, 0);
        expect(find.byKey(const Key('face_enrol_camera_step_card')), findsNothing);
        expect(find.byKey(const Key('face_enrol_take_photo_button')), findsNothing);

        // Tap "I agree" and continue -> camera step opens.
        await tester.ensureVisible(
          find.byKey(const Key('face_enrol_consent_checkbox')),
        );
        await tester.tap(find.byKey(const Key('face_enrol_consent_checkbox')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('face_enrol_consent_submit_button')),
        );
        await tester.tap(
          find.byKey(const Key('face_enrol_consent_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(enrolPayloads, hasLength(2));
        expect(enrolPayloads.last['consent_given'], isTrue);
        expect(
          find.byKey(const Key('face_enrol_camera_step_card')),
          findsOneWidget,
        );

        // First upload returns 422 no_usable_face; user can retry.
        await tester.tap(find.byKey(const Key('face_enrol_take_photo_button')));
        await tester.pumpAndSettle();
        expect(cameraPicker.captureCalls, 1);
        expect(
          find.text('No clear face was found. Please try again in better light.'),
          findsOneWidget,
        );

        // Second upload succeeds -> returns to FacesScreen with signature cached in SQLite.
        await tester.tap(find.byKey(const Key('face_enrol_take_photo_button')));
        await tester.pumpAndSettle();
        expect(cameraPicker.captureCalls, 2);
        expect(find.byType(FacesScreen), findsOneWidget);
        expect(find.text('Tariq Mahmood'), findsOneWidget);
        expect(find.text('Ready offline'), findsOneWidget);

        final cached = await FaceLocalStore(db).getEnrolments('pat-1');
        expect(cached, hasLength(1));
        expect(cached.first.hasSignature, isTrue);
      },
    );

    testWidgets(
      'paired session hides Add and Remove, syncs missing signatures on resume, and deletes local rows removed from server',
      (WidgetTester tester) async {
        final db = ElderlyDatabase.inMemory();
        // Pre-seed one stale local row that is no longer on the server.
        await FaceLocalStore(db).upsertEnrolment(
          FaceEnrolment(
            enrolmentId: 'enr-stale',
            patientId: 'pat-paired',
            name: 'Removed Person',
            relationshipOrRole: 'Neighbour',
            consentTime: DateTime.utc(2026, 11, 1),
            signature: _sampleSignature(0.9),
          ),
        );

        final pairedUser = _userJson(
          role: 'Patient',
          accountId: 'pat-paired',
          name: 'Nani Amma',
          email: null,
          features: <String, bool>{
            'PersonalHealthWallet': true,
            'MedicineReminders': false,
            'FaceRecognition': true,
          },
        );

        var resumePhase = false;
        var signatureDownloads = 0;

        final container = _createTestContainer(
          database: db,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(pairedUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, pairedUser);
            }
            if (options.method == 'GET' && options.path == '/enrolments') {
              if (!resumePhase) {
                return _jsonResponse(200, <Map<String, dynamic>>[
                  <String, dynamic>{
                    'enrolment_id': 'enr-1',
                    'patient_id': 'pat-paired',
                    'name': 'Bilal Khan',
                    'relationship_or_role': 'Son',
                    'consent_time': '2026-12-07T09:00:00Z',
                  },
                ]);
              }
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'enrolment_id': 'enr-2',
                  'patient_id': 'pat-paired',
                  'name': 'Sana Bibi',
                  'relationship_or_role': 'Daughter',
                  'consent_time': '2026-12-07T11:00:00Z',
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/enrolments/enr-1/signature') {
              signatureDownloads += 1;
              return _jsonResponse(200, <String, dynamic>{
                'enrolment_id': 'enr-1',
                'signature': _sampleSignature(0.3),
              });
            }
            if (options.method == 'GET' &&
                options.path == '/enrolments/enr-2/signature') {
              signatureDownloads += 1;
              return _jsonResponse(200, <String, dynamic>{
                'enrolment_id': 'enr-2',
                'signature': _sampleSignature(0.5),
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

        await tester.tap(
          find.byKey(const Key('patient_feature_FaceRecognition')),
        );
        await tester.pumpAndSettle();

        // Paired phone: Add and Remove are hidden, Recognise is shown.
        expect(find.byType(FacesScreen), findsOneWidget);
        expect(find.byKey(const Key('faces_add_button')), findsNothing);
        expect(find.byKey(const Key('face_remove_button_enr-1')), findsNothing);
        expect(find.text('Remove'), findsNothing);
        expect(find.byKey(const Key('faces_recognise_button')), findsOneWidget);

        // Stale row purged, enr-1 downloaded.
        expect(find.text('Bilal Khan'), findsOneWidget);
        expect(find.text('Removed Person'), findsNothing);
        expect(signatureDownloads, 1);

        var cached = await FaceLocalStore(db).getEnrolments('pat-paired');
        expect(cached.map((FaceEnrolment e) => e.enrolmentId), <String>['enr-1']);

        // Paired phone cannot navigate to /faces/enrol directly.
        container.read(routerProvider).go(AppRoutes.facesEnrol);
        await tester.pumpAndSettle();
        expect(find.byType(PatientHomeScreen), findsOneWidget);

        // On app resume: downloads missing enr-2 and removes enr-1 no longer listed.
        resumePhase = true;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(signatureDownloads, 2);
        cached = await FaceLocalStore(db).getEnrolments('pat-paired');
        expect(cached.map((FaceEnrolment e) => e.enrolmentId), <String>['enr-2']);
        expect(cached.first.hasSignature, isTrue);
      },
    );

    testWidgets(
      'result page shows only the three outcomes, has no link into health records or sign-in, and never calls a recognise endpoint',
      (WidgetTester tester) async {
        final db = ElderlyDatabase.inMemory();
        await FaceLocalStore(db).upsertEnrolment(
          FaceEnrolment(
            enrolmentId: 'enr-1',
            patientId: 'pat-1',
            name: 'Sana Bibi',
            relationshipOrRole: 'Daughter',
            consentTime: DateTime.utc(2026, 12, 7),
            signature: _sampleSignature(0.2),
          ),
        );

        final cameraPicker = _FakeFaceCameraPicker(
          nextPhoto: PickedImageData(
            bytes: Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0]),
            filename: 'probe.jpg',
          ),
        );

        var mode = 0;
        final matcher = _ConfigurableFaceMatcher((
          Uint8List bytes,
          List<FaceEnrolment> enrolledFaces,
        ) {
          if (mode == 0) {
            return FaceMatchResult.possibleMatch(
              enrolment: enrolledFaces.first,
              score: 0.91,
            );
          }
          if (mode == 1) {
            return const FaceMatchResult.notRecognised();
          }
          return const FaceMatchResult.unableToRecognise();
        });

        final patientUser = _userJson(
          role: 'Patient',
          accountId: 'pat-1',
          textSize: 200,
        );
        final requestedPaths = <String>[];

        final container = _createTestContainer(
          database: db,
          cameraPicker: cameraPicker,
          faceMatcher: matcher,
          handler: (RequestOptions options) async {
            requestedPaths.add('${options.method} ${options.path}');
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' && options.path == '/enrolments') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'enrolment_id': 'enr-1',
                  'patient_id': 'pat-1',
                  'name': 'Sana Bibi',
                  'relationship_or_role': 'Daughter',
                  'consent_time': '2026-12-07T00:00:00Z',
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
        expect(find.byType(FaceRecogniseScreen), findsOneWidget);

        // Outcome 1: possible match with name & relationship.
        await tester.ensureVisible(
          find.byKey(const Key('face_recognise_capture_button')),
        );
        await tester.tap(find.byKey(const Key('face_recognise_capture_button')));
        await tester.pumpAndSettle();
        expect(find.text('possible match'), findsOneWidget);
        expect(find.text('Sana Bibi'), findsOneWidget);
        expect(find.text('Daughter'), findsOneWidget);

        // No link into health records / wallet or sign-in.
        expect(find.textContaining('Wallet'), findsNothing);
        expect(find.textContaining('Health'), findsNothing);
        expect(find.textContaining('Sign In'), findsNothing);

        // Outcome 2: Not Recognised (must not say unsafe).
        mode = 1;
        await tester.ensureVisible(
          find.byKey(const Key('face_result_try_again_button')),
        );
        await tester.tap(find.byKey(const Key('face_result_try_again_button')));
        await tester.pumpAndSettle();
        expect(find.text('Not Recognised'), findsOneWidget);
        expect(find.textContaining('unsafe'), findsNothing);
        expect(find.textContaining('danger'), findsNothing);
        expect(find.textContaining('Wallet'), findsNothing);
        expect(find.textContaining('Sign In'), findsNothing);

        // Outcome 3: Unable to Recognise.
        mode = 2;
        await tester.ensureVisible(
          find.byKey(const Key('face_result_try_again_button')),
        );
        await tester.tap(find.byKey(const Key('face_result_try_again_button')));
        await tester.pumpAndSettle();
        expect(find.text('Unable to Recognise'), findsOneWidget);
        expect(find.textContaining('Wallet'), findsNothing);
        expect(find.textContaining('Sign In'), findsNothing);

        // Confirm no /recognise endpoint was ever called.
        expect(
          requestedPaths.where((String p) => p.contains('recognise')),
          isEmpty,
        );
      },
    );

    testWidgets(
      'caregiver sees face management only for CaregiverCreated profiles and offline DELETE retries when online',
      (WidgetTester tester) async {
        final db = ElderlyDatabase.inMemory();
        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: 'cg-1',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
        );

        var isOffline = true;
        var deleteCalls = 0;

        final container = _createTestContainer(
          database: db,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(caregiverUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'GET' && options.path == '/patients') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'patient_id': 'pat-managed',
                  'name': 'Linked Managed Patient',
                  'arrangement': 'PatientManaged',
                  'link_id': 'link-pm',
                  'permissions': const <dynamic>[],
                  'features': null,
                },
                <String, dynamic>{
                  'patient_id': 'pat-created',
                  'name': 'Created Patient',
                  'arrangement': 'CaregiverCreated',
                  'link_id': 'link-cc',
                  'permissions': const <dynamic>[],
                  'features': <String, bool>{
                    'PersonalHealthWallet': true,
                    'MedicineReminders': true,
                    'FaceRecognition': true,
                  },
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/enrolments' &&
                options.queryParameters['patient_id'] == 'pat-created') {
              if (deleteCalls > 0) {
                return _jsonResponse(200, const <dynamic>[]);
              }
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'enrolment_id': 'enr-cc-1',
                  'patient_id': 'pat-created',
                  'name': 'Helper Ali',
                  'relationship_or_role': 'Helper',
                  'consent_time': '2026-12-07T08:00:00Z',
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/enrolments/enr-cc-1/signature') {
              return _jsonResponse(200, <String, dynamic>{
                'enrolment_id': 'enr-cc-1',
                'signature': _sampleSignature(0.4),
              });
            }
            if (options.method == 'DELETE' &&
                options.path == '/enrolments/enr-cc-1') {
              if (isOffline) {
                throw DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                );
              }
              deleteCalls += 1;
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

        await tester.tap(
          find.byKey(const Key('caregiver_linked_patients_button')),
        );
        await tester.pumpAndSettle();

        // PatientManaged linked patient has NO Manage Faces button; CaregiverCreated does.
        expect(
          find.byKey(const Key('linked_patient_manage_faces_pat-managed')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('linked_patient_manage_faces_pat-created')),
          findsOneWidget,
        );

        // Even if routed directly to PatientManaged faces screen, access is blocked.
        unawaited(
          container.read(routerProvider).push(AppRoutes.patientFacesPath('pat-managed')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('faces_access_blocked_card')),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Open CaregiverCreated faces screen.
        await tester.ensureVisible(
          find.byKey(const Key('linked_patient_manage_faces_pat-created')),
        );
        await tester.tap(
          find.byKey(const Key('linked_patient_manage_faces_pat-created')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Helper Ali'), findsOneWidget);

        // Remove while offline -> deletes local SQLite row now and queues DELETE.
        await tester.tap(find.byKey(const Key('face_remove_button_enr-cc-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('face_remove_confirm_button')));
        await tester.pumpAndSettle();

        expect(deleteCalls, 0);
        expect(find.text('Helper Ali'), findsNothing);
        expect(
          await FaceLocalStore(db).getEnrolments('pat-created'),
          isEmpty,
        );
        expect(
          await FaceLocalStore(db).getPendingDeletions('pat-created'),
          hasLength(1),
        );

        // Come back online and sync -> replays DELETE /enrolments/enr-cc-1 and clears queue.
        isOffline = false;
        await tester.tap(find.byKey(const Key('faces_refresh_button')));
        await tester.pumpAndSettle();

        expect(deleteCalls, 1);
        expect(
          await FaceLocalStore(db).getPendingDeletions('pat-created'),
          isEmpty,
        );
      },
    );
  });
}
