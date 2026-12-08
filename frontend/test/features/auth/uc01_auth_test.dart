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
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/home/caregiver_home_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';

class _InMemoryTokenStorage implements TokenStorage {
  _InMemoryTokenStorage({
    String? initialAccessToken,
    String? initialRefreshToken,
  })  : _accessToken = initialAccessToken,
        _refreshToken = initialRefreshToken;

  String? _accessToken;
  String? _refreshToken;
  int clearCalls = 0;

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
    clearCalls++;
    _accessToken = null;
    _refreshToken = null;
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

ResponseBody _jsonResponse(int statusCode, Map<String, dynamic> body) {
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
  String name = 'Amina Bibi',
  String email = 'amina@example.com',
  int textSize = 100,
  bool highContrast = false,
}) {
  return <String, dynamic>{
    'account_id': '11111111-1111-1111-1111-111111111111',
    'name': name,
    'email': email,
    'role': role,
    'text_size': textSize,
    'high_contrast': highContrast,
    'date_of_birth': null,
    'timezone': 'Asia/Karachi',
    'features': null,
  };
}

Map<String, dynamic> _tokenOutJson({
  required String role,
  String accessToken = 'access-token-1',
  String refreshToken = 'refresh-token-1',
  String name = 'Amina Bibi',
  String email = 'amina@example.com',
  int textSize = 100,
  bool highContrast = false,
}) {
  return <String, dynamic>{
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': _userJson(
      role: role,
      name: name,
      email: email,
      textSize: textSize,
      highContrast: highContrast,
    ),
  };
}

class _InMemoryDisplaySettingsStorage implements DisplaySettingsStorage {
  DisplaySettings? _settings;

  @override
  Future<DisplaySettings?> read() async => _settings;

  @override
  Future<void> save(DisplaySettings settings) async {
    _settings = settings;
  }

  @override
  Future<void> clear() async {
    _settings = null;
  }

  bool _isPaired = false;

  @override
  Future<bool> readIsPaired() async => _isPaired;

  @override
  Future<void> saveIsPaired(bool isPaired) async {
    _isPaired = isPaired;
  }
}

ProviderContainer _createTestContainer({
  required _InMemoryTokenStorage storage,
  required _AdapterHandler handler,
}) {
  return ProviderContainer(
    overrides: <Override>[
      tokenStorageProvider.overrideWithValue(storage),
      displaySettingsStorageProvider.overrideWithValue(
        _InMemoryDisplaySettingsStorage(),
      ),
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
          tokenStorage: storage,
          onSessionExpired: sessionExpiration.markExpired,
          httpClientAdapter: _FakeHttpClientAdapter(handler),
        );
      }),
    ],
  );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('UC-01 Authentication & Role Shells', () {
    testWidgets(
      'displays wrong-password error message on 401 invalid_credentials',
      (WidgetTester tester) async {
        final storage = _InMemoryTokenStorage();
        final container = _createTestContainer(
          storage: storage,
          handler: (RequestOptions options) async {
            expect(options.method, 'POST');
            expect(options.path, '/sessions');
            return _jsonResponse(401, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'invalid_credentials',
                'message': 'The email or password is not correct.',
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

        await tester.tap(find.byKey(const Key('welcome_sign_in_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('sign_in_email_field')),
          'amina@example.com',
        );
        await tester.enterText(
          find.byKey(const Key('sign_in_password_field')),
          'wrongpass123',
        );

        await tester.ensureVisible(
          find.byKey(const Key('sign_in_submit_button')),
        );
        await tester.tap(find.byKey(const Key('sign_in_submit_button')));
        await tester.pumpAndSettle();

        expect(
          find.text('The email or password is not correct.'),
          findsOneWidget,
        );
        expect(await storage.readAccessToken(), isNull);
        expect(await storage.readRefreshToken(), isNull);
      },
    );

    testWidgets(
      'displays email-taken message on 409 email_taken during registration',
      (WidgetTester tester) async {
        final storage = _InMemoryTokenStorage();
        final container = _createTestContainer(
          storage: storage,
          handler: (RequestOptions options) async {
            expect(options.method, 'POST');
            expect(options.path, '/accounts');
            final body = options.data as Map<String, dynamic>;
            expect(body['role'], 'Caregiver');
            return _jsonResponse(409, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'email_taken',
                'message': 'An account with this email already exists.',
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

        await tester.tap(find.byKey(const Key('welcome_register_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('role_option_caregiver')));
        await tester.enterText(
          find.byKey(const Key('register_name_field')),
          'Tariq Mahmood',
        );
        await tester.enterText(
          find.byKey(const Key('register_email_field')),
          'tariq@example.com',
        );
        await tester.enterText(
          find.byKey(const Key('register_password_field')),
          'strongpass123',
        );

        await tester.ensureVisible(
          find.byKey(const Key('register_submit_button')),
        );
        await tester.tap(find.byKey(const Key('register_submit_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('register_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text('An account with this email already exists.'),
          findsAtLeastNWidgets(1),
        );
      },
    );

    testWidgets(
      'displays 422 validation_error field messages on registration',
      (WidgetTester tester) async {
        final storage = _InMemoryTokenStorage();
        final container = _createTestContainer(
          storage: storage,
          handler: (RequestOptions options) async {
            return _jsonResponse(422, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'validation_error',
                'message': 'Some details are not valid.',
                'fields': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'field': 'password',
                    'message':
                        'Value error, Password must have at least 8 characters',
                  },
                ],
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

        await tester.tap(find.byKey(const Key('welcome_register_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('register_name_field')),
          'Amina Bibi',
        );
        await tester.enterText(
          find.byKey(const Key('register_email_field')),
          'amina@example.com',
        );
        await tester.enterText(
          find.byKey(const Key('register_password_field')),
          'validpass123',
        );

        await tester.ensureVisible(
          find.byKey(const Key('register_submit_button')),
        );
        await tester.tap(find.byKey(const Key('register_submit_button')));
        await tester.pumpAndSettle();

        expect(find.text('Some details are not valid.'), findsOneWidget);
        expect(
          find.text('Password must have at least 8 characters'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'sign-out calls DELETE /sessions with Bearer token and clears local tokens even on failure',
      (WidgetTester tester) async {
        final storage = _InMemoryTokenStorage(
          initialAccessToken: 'access-old',
          initialRefreshToken: 'refresh-old',
        );
        String? signOutAuthHeader;
        var deleteSessionsCalled = false;

        final container = _createTestContainer(
          storage: storage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(
                200,
                _tokenOutJson(
                  role: 'Patient',
                  accessToken: 'access-live',
                  refreshToken: 'refresh-live',
                ),
              );
            }
            if (options.method == 'DELETE' && options.path == '/sessions') {
              deleteSessionsCalled = true;
              signOutAuthHeader = options.headers['Authorization'] as String?;
              // Simulate a backend/network failure to verify tokens are still cleared locally.
              return _jsonResponse(500, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'server_error',
                  'message': 'Temporary outage.',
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

        expect(find.byType(PatientHomeScreen), findsOneWidget);
        expect(await storage.readAccessToken(), 'access-live');
        expect(await storage.readRefreshToken(), 'refresh-live');

        await tester.ensureVisible(
          find.byKey(const Key('patient_sign_out_button')),
        );
        await tester.tap(find.byKey(const Key('patient_sign_out_button')));
        await tester.pumpAndSettle();

        expect(deleteSessionsCalled, isTrue);
        expect(signOutAuthHeader, 'Bearer access-live');
        expect(storage.clearCalls, greaterThanOrEqualTo(1));
        expect(await storage.readAccessToken(), isNull);
        expect(await storage.readRefreshToken(), isNull);
        expect(find.text('Sign In'), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'routes Caregiver user to separate CaregiverHomeScreen on sign-in and applies display settings',
      (WidgetTester tester) async {
        final storage = _InMemoryTokenStorage();
        final container = _createTestContainer(
          storage: storage,
          handler: (RequestOptions options) async {
            expect(options.path, '/sessions');
            return _jsonResponse(
              200,
              _tokenOutJson(
                role: 'Caregiver',
                name: 'Tariq Mahmood',
                email: 'tariq@example.com',
                textSize: 150,
                highContrast: true,
              ),
            );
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

        await tester.tap(find.byKey(const Key('welcome_sign_in_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('sign_in_email_field')),
          'tariq@example.com',
        );
        await tester.enterText(
          find.byKey(const Key('sign_in_password_field')),
          'correctpass123',
        );

        await tester.ensureVisible(
          find.byKey(const Key('sign_in_submit_button')),
        );
        await tester.tap(find.byKey(const Key('sign_in_submit_button')));
        await tester.pumpAndSettle();

        expect(find.byType(CaregiverHomeScreen), findsOneWidget);
        expect(find.byType(PatientHomeScreen), findsNothing);
        expect(find.text('Caregiver Home'), findsOneWidget);
        expect(container.read(displaySettingsProvider).textSize, 150);
        expect(container.read(displaySettingsProvider).highContrast, isTrue);
      },
    );

    testWidgets(
      'launch refresh failure opens SignInScreen and clears tokens',
      (WidgetTester tester) async {
        final storage = _InMemoryTokenStorage(
          initialAccessToken: 'access-stale',
          initialRefreshToken: 'refresh-expired',
        );
        final container = _createTestContainer(
          storage: storage,
          handler: (RequestOptions options) async {
            expect(options.path, '/sessions/refresh');
            expect(options.headers.containsKey('Authorization'), isFalse);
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

        expect(find.byKey(const Key('sign_in_email_field')), findsOneWidget);
        expect(
          find.text('Your session has ended. Please sign in again.'),
          findsOneWidget,
        );
        expect(await storage.readAccessToken(), isNull);
        expect(await storage.readRefreshToken(), isNull);
      },
    );

    testWidgets(
      'password reset shows neutral message and handles 400 invalid_code',
      (WidgetTester tester) async {
        final storage = _InMemoryTokenStorage();
        final container = _createTestContainer(
          storage: storage,
          handler: (RequestOptions options) async {
            if (options.method == 'POST' && options.path == '/password-resets') {
              return ResponseBody.fromString(
                jsonEncode(<String, dynamic>{
                  'message': 'If this email is registered, a code has been sent.',
                }),
                202,
                headers: <String, List<String>>{
                  Headers.contentTypeHeader: <String>[Headers.jsonContentType],
                },
              );
            }
            if (options.method == 'PUT' && options.path == '/password-resets') {
              return _jsonResponse(400, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'invalid_code',
                  'message': 'The code is wrong or has expired.',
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

        await tester.tap(find.byKey(const Key('welcome_sign_in_button')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('sign_in_forgot_password_button')),
        );
        await tester.tap(find.byKey(const Key('sign_in_forgot_password_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('forgot_password_email_field')),
          'amina@example.com',
        );
        await tester.ensureVisible(
          find.byKey(const Key('forgot_password_submit_button')),
        );
        await tester.tap(find.byKey(const Key('forgot_password_submit_button')));
        await tester.pumpAndSettle();

        expect(
          find.text(AuthController.neutralResetSentMessage),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const Key('forgot_password_enter_code_button')),
        );
        await tester.tap(
          find.byKey(const Key('forgot_password_enter_code_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('reset_password_code_field')),
          '123456',
        );
        await tester.enterText(
          find.byKey(const Key('reset_password_new_password_field')),
          'newpass1234',
        );

        await tester.ensureVisible(
          find.byKey(const Key('reset_password_submit_button')),
        );
        await tester.tap(find.byKey(const Key('reset_password_submit_button')));
        await tester.pumpAndSettle();

        expect(
          find.text('The code is wrong or has expired.'),
          findsAtLeastNWidgets(1),
        );
      },
    );
  });
}
