import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/presentation/screens/pair_phone_screen.dart';
import 'package:medi_vision/features/auth/presentation/screens/sign_in_screen.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/caregivers_screen.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/patient_profiles_screen.dart';
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/home/caregiver_home_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';
import 'package:medi_vision/features/settings/presentation/settings_screen.dart';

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
  _InMemoryDisplaySettingsStorage({bool initialIsPaired = false})
      : _isPaired = initialIsPaired;

  DisplaySettings? _settings;
  bool _isPaired;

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
  String name = 'Paired Patient',
  String? email,
  String? dateOfBirth,
  String timezone = 'Asia/Karachi',
  Map<String, bool>? features,
}) {
  return <String, dynamic>{
    'account_id': accountId,
    'name': name,
    'email': email,
    'role': role,
    'text_size': 100,
    'high_contrast': false,
    'date_of_birth': dateOfBirth,
    'timezone': timezone,
    'features': features,
  };
}

ProviderContainer _createTestContainer({
  required _InMemoryTokenStorage tokenStorage,
  required _InMemoryDisplaySettingsStorage settingsStorage,
  required _AdapterHandler handler,
}) {
  return ProviderContainer(
    overrides: <Override>[
      tokenStorageProvider.overrideWithValue(tokenStorage),
      displaySettingsStorageProvider.overrideWithValue(settingsStorage),
      elderlyDatabaseProvider.overrideWith((Ref ref) {
        final db = ElderlyDatabase.inMemory();
        ref.onDispose(() async {
          await db.close();
        });
        return db;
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

  group('UC-02 Caregiver Patient Profiles & Pairing Codes', () {
    testWidgets(
      'caregiver creates profile, updates features and profile, generates QR+text code, and confirms before deleting',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'cg-access',
          initialRefreshToken: 'cg-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: '22222222-2222-2222-2222-222222222222',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
        );

        final patients = <Map<String, dynamic>>[
          <String, dynamic>{
            'patient_id': 'linked-1',
            'name': 'Linked Patient',
            'arrangement': 'PatientManaged',
            'link_id': 'link-pm-1',
            'permissions': <Map<String, dynamic>>[],
            'features': null,
          },
          <String, dynamic>{
            'patient_id': 'created-1',
            'name': 'Dada Jan',
            'arrangement': 'CaregiverCreated',
            'link_id': 'link-cc-1',
            'permissions': <Map<String, dynamic>>[],
            'features': <String, bool>{
              'PersonalHealthWallet': true,
              'MedicineReminders': false,
              'FaceRecognition': false,
            },
          },
        ];

        Map<String, dynamic>? createdPayload;
        Map<String, dynamic>? updatedFeaturesPayload;
        Map<String, dynamic>? updatedProfilePayload;
        Map<String, dynamic>? pairingCodePayload;
        var deleteCalls = 0;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'cg-access-live',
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
              return _jsonResponse(200, patients);
            }
            if (options.method == 'POST' && options.path == '/patient-profiles') {
              createdPayload = options.data as Map<String, dynamic>;
              final newPatient = <String, dynamic>{
                'patient_id': 'created-2',
                'name': createdPayload!['name'],
                'arrangement': 'CaregiverCreated',
                'link_id': 'link-cc-2',
                'permissions': <Map<String, dynamic>>[],
                'features': <String, bool>{
                  'PersonalHealthWallet': true,
                  'MedicineReminders': true,
                  'FaceRecognition': true,
                },
              };
              patients.add(newPatient);
              return _jsonResponse(201, <String, dynamic>{
                'patient': _userJson(
                  role: 'Patient',
                  accountId: 'created-2',
                  name: createdPayload!['name'] as String,
                  email: null,
                  dateOfBirth: createdPayload!['date_of_birth'] as String?,
                ),
                'link_id': 'link-cc-2',
                'features': newPatient['features'],
              });
            }
            if (options.method == 'PUT' &&
                options.path == '/patient-profiles/created-1/features') {
              updatedFeaturesPayload = options.data as Map<String, dynamic>;
              return _jsonResponse(200, <String, bool>{
                'PersonalHealthWallet': true,
                'MedicineReminders': true,
                'FaceRecognition': false,
              });
            }
            if (options.method == 'PUT' &&
                options.path == '/patients/created-1/profile') {
              updatedProfilePayload = options.data as Map<String, dynamic>;
              return _jsonResponse(
                200,
                _userJson(
                  role: 'Patient',
                  accountId: 'created-1',
                  name: updatedProfilePayload!['name'] as String,
                  email: null,
                  timezone: updatedProfilePayload!['timezone'] as String,
                  features: <String, bool>{
                    'PersonalHealthWallet': true,
                    'MedicineReminders': true,
                    'FaceRecognition': false,
                  },
                ),
              );
            }
            if (options.method == 'POST' && options.path == '/pairing-codes') {
              pairingCodePayload = options.data as Map<String, dynamic>;
              return _jsonResponse(201, <String, dynamic>{
                'code': 'ABCD2345',
                'expires_at': '2026-12-06T14:00:00Z',
              });
            }
            if (options.method == 'DELETE' &&
                options.path == '/patient-profiles/created-1') {
              deleteCalls++;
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

        expect(find.byType(CaregiverHomeScreen), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('caregiver_setup_phone_button')),
        );
        await tester.tap(find.byKey(const Key('caregiver_setup_phone_button')));
        await tester.pumpAndSettle();

        expect(find.byType(PatientProfilesScreen), findsOneWidget);
        // Only CaregiverCreated profile shown, not PatientManaged linked patient.
        expect(
          find.byKey(const Key('patient_profile_card_created-1')),
          findsOneWidget,
        );
        expect(find.text('Linked Patient'), findsNothing);

        // Create a new profile with FaceRecognition enabled too.
        await tester.tap(
          find.byKey(const Key('create_patient_profile_open_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('create_profile_name_field')),
          'Nani Amma',
        );
        await tester.ensureVisible(
          find.byKey(const Key('create_profile_feature_FaceRecognition')),
        );
        await tester.tap(
          find.byKey(const Key('create_profile_feature_FaceRecognition')),
        );
        await tester.tap(find.byKey(const Key('create_profile_submit_button')));
        await tester.pumpAndSettle();

        expect(createdPayload, isNotNull);
        expect(createdPayload!['name'], 'Nani Amma');
        expect(
          createdPayload!['features'],
          <String>[
            'PersonalHealthWallet',
            'MedicineReminders',
            'FaceRecognition',
          ],
        );
        expect(
          find.byKey(const Key('patient_profile_card_created-2')),
          findsOneWidget,
        );

        // Update features for created-1.
        await tester.ensureVisible(
          find.byKey(const Key('edit_features_button_created-1')),
        );
        await tester.tap(
          find.byKey(const Key('edit_features_button_created-1')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('edit_feature_MedicineReminders')),
        );
        await tester.tap(find.byKey(const Key('edit_features_save_button')));
        await tester.pumpAndSettle();

        expect(updatedFeaturesPayload, <String, dynamic>{
          'features': <String>['PersonalHealthWallet', 'MedicineReminders'],
        });

        // Edit profile details for created-1.
        await tester.ensureVisible(
          find.byKey(const Key('edit_profile_button_created-1')),
        );
        await tester.tap(
          find.byKey(const Key('edit_profile_button_created-1')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('edit_profile_name_field')),
          'Dada Jan Updated',
        );
        await tester.enterText(
          find.byKey(const Key('edit_profile_timezone_field')),
          'Europe/London',
        );
        await tester.tap(find.byKey(const Key('edit_profile_save_button')));
        await tester.pumpAndSettle();

        expect(updatedProfilePayload, isNotNull);
        expect(updatedProfilePayload!['name'], 'Dada Jan Updated');
        expect(updatedProfilePayload!['timezone'], 'Europe/London');
        expect(find.text('Dada Jan Updated'), findsOneWidget);

        // Set up phone -> POST /pairing-codes -> shows QR code + text + 10 min notice.
        await tester.ensureVisible(
          find.byKey(const Key('setup_phone_button_created-1')),
        );
        await tester.tap(
          find.byKey(const Key('setup_phone_button_created-1')),
        );
        await tester.pumpAndSettle();

        expect(pairingCodePayload, <String, dynamic>{'patient_id': 'created-1'});
        expect(find.byKey(const Key('pairing_code_dialog')), findsOneWidget);
        expect(find.byType(QrImageView), findsOneWidget);
        expect(find.text('ABCD2345'), findsOneWidget);
        expect(find.textContaining('10 minutes'), findsOneWidget);
        expect(find.textContaining('0, O, 1, and I'), findsOneWidget);

        await tester.tap(find.byKey(const Key('pairing_code_close_button')));
        await tester.pumpAndSettle();

        // Delete requires confirmation before calling DELETE.
        await tester.ensureVisible(
          find.byKey(const Key('delete_profile_button_created-1')),
        );
        await tester.tap(
          find.byKey(const Key('delete_profile_button_created-1')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('delete_profile_confirm_dialog')),
          findsOneWidget,
        );
        expect(deleteCalls, 0);

        await tester.tap(
          find.byKey(const Key('delete_profile_cancel_button')),
        );
        await tester.pumpAndSettle();
        expect(deleteCalls, 0);

        await tester.tap(
          find.byKey(const Key('delete_profile_button_created-1')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('delete_profile_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(deleteCalls, 1);
        expect(
          find.byKey(const Key('patient_profile_card_created-1')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('patient_profile_card_created-2')),
          findsOneWidget,
        );

        // Returning to CaregiverHomeScreen shows created profile + Set up phone action.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('caregiver_home_created_profiles_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('caregiver_home_setup_phone_created-2')),
          findsOneWidget,
        );
      },
    );
  });

  group('UC-02 Public Pairing, Feature Gating & Restrictions', () {
    testWidgets(
      'pairing 400 invalid_code shows API message, camera is not started until Scan QR, and 200 pairs phone without Bearer token',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage();
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        String? capturedAuthHeader;

        final pairedUser = _userJson(
          role: 'Patient',
          accountId: '33333333-3333-3333-3333-333333333333',
          name: 'Nani Amma',
          email: null,
          features: <String, bool>{
            'PersonalHealthWallet': true,
            'MedicineReminders': false,
            'FaceRecognition': true,
          },
        );

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.method == 'POST' && options.path == '/pairings') {
              capturedAuthHeader = options.headers['Authorization'] as String?;
              final body = options.data as Map<String, dynamic>;
              if (body['code'] == 'BAD99999') {
                return _jsonResponse(400, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'invalid_code',
                    'message': 'The code is wrong or has expired.',
                  },
                });
              }
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'paired-access',
                'refresh_token': 'paired-refresh',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': pairedUser,
                'features': pairedUser['features'],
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
          find.byKey(const Key('welcome_pair_phone_button')),
        );
        await tester.tap(find.byKey(const Key('welcome_pair_phone_button')));
        await tester.pumpAndSettle();

        expect(find.byType(PairPhoneScreen), findsOneWidget);
        // Camera scanner widget is not mounted unless user explicitly scans.
        expect(find.byType(MobileScanner), findsNothing);

        // 400 invalid_code shows exact API message.
        await tester.enterText(
          find.byKey(const Key('pair_phone_code_field')),
          'BAD99999',
        );
        await tester.ensureVisible(
          find.byKey(const Key('pair_phone_submit_button')),
        );
        await tester.tap(find.byKey(const Key('pair_phone_submit_button')));
        await tester.pumpAndSettle();

        expect(capturedAuthHeader, isNull);
        expect(
          find.byKey(const Key('pair_phone_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text('The code is wrong or has expired.'),
          findsOneWidget,
        );
        expect(await tokenStorage.readAccessToken(), isNull);
        expect(await settingsStorage.readIsPaired(), isFalse);

        // 200 pairs phone, persists tokens + isPaired=true, routes to PatientHomeScreen.
        await tester.enterText(
          find.byKey(const Key('pair_phone_code_field')),
          'ABCD2345',
        );
        await tester.ensureVisible(
          find.byKey(const Key('pair_phone_submit_button')),
        );
        await tester.tap(find.byKey(const Key('pair_phone_submit_button')));
        await tester.pumpAndSettle();

        expect(capturedAuthHeader, isNull);
        expect(await tokenStorage.readAccessToken(), 'paired-access');
        expect(await tokenStorage.readRefreshToken(), 'paired-refresh');
        expect(await settingsStorage.readIsPaired(), isTrue);
        expect(find.byType(PatientHomeScreen), findsOneWidget);
      },
    );

    testWidgets(
      'feature flags hide all three modules when false, refresh on resume hides newly disabled modules, and paired phone blocks restricted screens',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'paired-access',
          initialRefreshToken: 'paired-refresh',
        );
        final settingsStorage =
            _InMemoryDisplaySettingsStorage(initialIsPaired: true);

        var currentFeatures = <String, bool>{
          'PersonalHealthWallet': true,
          'MedicineReminders': true,
          'FaceRecognition': true,
        };

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'paired-access-live',
                'refresh_token': 'paired-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': _userJson(
                  role: 'Patient',
                  name: 'Nani Amma',
                  email: null,
                  features: currentFeatures,
                ),
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(
                200,
                _userJson(
                  role: 'Patient',
                  name: 'Nani Amma',
                  email: null,
                  features: currentFeatures,
                ),
              );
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
        // Initially all three modules are visible.
        expect(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('patient_feature_MedicineReminders')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('patient_feature_FaceRecognition')),
          findsOneWidget,
        );
        // Caregivers button is absent on paired phone.
        expect(
          find.byKey(const Key('patient_caregivers_button')),
          findsNothing,
        );

        // Resume with PersonalHealthWallet=false, MedicineReminders=false, FaceRecognition=true.
        currentFeatures = <String, bool>{
          'PersonalHealthWallet': false,
          'MedicineReminders': false,
          'FaceRecognition': true,
        };
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('patient_feature_MedicineReminders')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('patient_feature_FaceRecognition')),
          findsOneWidget,
        );

        // Resume again with all three false -> FaceRecognition hides too.
        currentFeatures = <String, bool>{
          'PersonalHealthWallet': false,
          'MedicineReminders': false,
          'FaceRecognition': false,
        };
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('patient_feature_MedicineReminders')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('patient_feature_FaceRecognition')),
          findsNothing,
        );

        // Paired phone user model blocks account deletion, profile edit, caregiver invites.
        final activeUser = container.read(authControllerProvider).user!;
        expect(activeUser.canDeleteAccount, isFalse);
        expect(activeUser.canEditOwnProfile, isFalse);
        expect(activeUser.canInviteCaregivers, isFalse);

        // Direct navigation to /caregivers is blocked.
        container.read(routerProvider).go(AppRoutes.caregivers);
        await tester.pumpAndSettle();
        expect(find.byType(CaregiversScreen), findsNothing);
        expect(find.byType(PatientHomeScreen), findsOneWidget);

        // Settings hides own profile edit and has no account deletion controls.
        await tester.ensureVisible(
          find.byKey(const Key('home_settings_button')),
        );
        await tester.tap(find.byKey(const Key('home_settings_button')));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.byKey(const Key('settings_profile_section')), findsNothing);
        expect(find.textContaining('Delete Account'), findsNothing);
      },
    );

    testWidgets(
      'dead refresh on paired phone returns to PairPhoneScreen, not email SignInScreen',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'paired-access-stale',
          initialRefreshToken: 'paired-refresh-dead',
        );
        final settingsStorage =
            _InMemoryDisplaySettingsStorage(initialIsPaired: true);

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            expect(options.path, '/sessions/refresh');
            return _jsonResponse(401, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'invalid_token',
                'message': 'Your session has ended. Please sign in again.',
              },
            });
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

        expect(find.byType(PairPhoneScreen), findsOneWidget);
        expect(find.byType(SignInScreen), findsNothing);
        expect(find.byKey(const Key('pair_phone_code_field')), findsOneWidget);
        expect(await tokenStorage.readAccessToken(), isNull);
        expect(await tokenStorage.readRefreshToken(), isNull);
      },
    );
  });
}
