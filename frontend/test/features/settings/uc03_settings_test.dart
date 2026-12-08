import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/core/theme/elderly_theme.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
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
  _InMemoryDisplaySettingsStorage({DisplaySettings? initial})
      : _stored = initial;

  DisplaySettings? _stored;
  final List<DisplaySettings> savedHistory = <DisplaySettings>[];

  @override
  Future<DisplaySettings?> read() async => _stored;

  @override
  Future<void> save(DisplaySettings settings) async {
    _stored = settings;
    savedHistory.add(settings);
  }

  @override
  Future<void> clear() async {
    _stored = null;
  }

  bool _isPaired = false;

  @override
  Future<bool> readIsPaired() async => _isPaired;

  @override
  Future<void> saveIsPaired(bool isPaired) async {
    _isPaired = isPaired;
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
  String? email = 'amina@example.com',
  int textSize = 100,
  bool highContrast = false,
  String? dateOfBirth,
  String timezone = 'Asia/Karachi',
  Map<String, bool>? features,
}) {
  return <String, dynamic>{
    'account_id': '11111111-1111-1111-1111-111111111111',
    'name': name,
    'email': email,
    'role': role,
    'text_size': textSize,
    'high_contrast': highContrast,
    'date_of_birth': dateOfBirth,
    'timezone': timezone,
    'features': features,
  };
}

Map<String, dynamic> _tokenOutJson({required Map<String, dynamic> user}) {
  return <String, dynamic>{
    'access_token': 'access-token-1',
    'refresh_token': 'refresh-token-1',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': user,
  };
}

double _relativeLuminance(Color color) {
  double linearize(double channel) {
    return channel <= 0.03928
        ? channel / 12.92
        : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * linearize(color.r) +
      0.7152 * linearize(color.g) +
      0.0722 * linearize(color.b);
}

double _contrastRatio(Color foreground, Color background) {
  final l1 = _relativeLuminance(foreground);
  final l2 = _relativeLuminance(background);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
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
  group('UC-03 Text-scale mapping & contrast', () {
    test('maps textSize 100..200 percent linearly to 1.0..2.0 and clamps', () {
      expect(const DisplaySettings(textSize: 100).textScaleFactor, 1.0);
      expect(const DisplaySettings(textSize: 125).textScaleFactor, 1.25);
      expect(const DisplaySettings(textSize: 150).textScaleFactor, 1.5);
      expect(const DisplaySettings(textSize: 200).textScaleFactor, 2.0);
      expect(const DisplaySettings(textSize: 50).textScaleFactor, 1.0);
      expect(const DisplaySettings(textSize: 260).textScaleFactor, 2.0);
    });

    test('high-contrast theme meets >= 4.5:1 contrast for body text and actions', () {
      final hc = ElderlyTheme.highContrast();
      final bodyLargeColor = hc.textTheme.bodyLarge!.color!;
      final bodyMediumColor = hc.textTheme.bodyMedium!.color!;
      final surface = hc.colorScheme.surface;
      final scaffoldBg = hc.scaffoldBackgroundColor;

      expect(_contrastRatio(bodyLargeColor, surface), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(bodyMediumColor, scaffoldBg), greaterThanOrEqualTo(4.5));
      expect(
        _contrastRatio(hc.colorScheme.onPrimary, hc.colorScheme.primary),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(hc.colorScheme.onError, hc.colorScheme.error),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('UC-03 Settings screen & Profile lifecycle', () {
    testWidgets(
      'hides profile edit when role is Caregiver and saves display settings',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-old',
          initialRefreshToken: 'refresh-old',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final displayPayloads = <Map<String, dynamic>>[];

        var caregiverUser = _userJson(
          role: 'Caregiver',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
          textSize: 100,
          highContrast: false,
        );

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(user: caregiverUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'PUT' && options.path == '/display-settings') {
              final body = options.data as Map<String, dynamic>;
              displayPayloads.add(body);
              caregiverUser = _userJson(
                role: 'Caregiver',
                name: 'Tariq Mahmood',
                email: 'tariq@example.com',
                textSize: (body['text_size'] as num).toInt(),
                highContrast: body['high_contrast'] as bool,
              );
              return _jsonResponse(200, caregiverUser);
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
        expect(find.byKey(const Key('settings_profile_section')), findsNothing);
        expect(find.byKey(const Key('settings_display_section')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('settings_high_contrast_switch')),
        );
        await tester.tap(find.byKey(const Key('settings_high_contrast_switch')));
        await tester.pumpAndSettle();

        expect(displayPayloads, hasLength(1));
        expect(displayPayloads.first['high_contrast'], isTrue);
        expect(container.read(displaySettingsProvider).highContrast, isTrue);
        expect(
          settingsStorage.savedHistory.any((s) => s.highContrast),
          isTrue,
        );
      },
    );

    testWidgets(
      'hides profile edit for passwordless paired patient phone',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-old',
          initialRefreshToken: 'refresh-old',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();

        final pairedUser = _userJson(
          role: 'Patient',
          name: 'Paired Patient',
          email: null,
          features: <String, bool>{
            'PersonalHealthWallet': true,
            'MedicineReminders': true,
            'FaceRecognition': false,
          },
        );

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(user: pairedUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, pairedUser);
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

        expect(find.byKey(const Key('settings_profile_section')), findsNothing);
        expect(find.byKey(const Key('settings_display_section')), findsOneWidget);
      },
    );

    testWidgets(
      'patient-managed patient can edit profile, sees invalid_timezone error, and scrolls at 200% text size',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-old',
          initialRefreshToken: 'refresh-old',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();

        var patientUser = _userJson(
          role: 'Patient',
          name: 'Amina Bibi',
          email: 'amina@example.com',
          textSize: 200,
          highContrast: false,
          dateOfBirth: '1952-03-14',
          timezone: 'Asia/Karachi',
        );

        var putProfileCalls = 0;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, _tokenOutJson(user: patientUser));
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'PUT' && options.path == '/profile') {
              putProfileCalls++;
              final body = options.data as Map<String, dynamic>;
              if (body['timezone'] == 'Mars/Olympus') {
                return _jsonResponse(422, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'invalid_timezone',
                    'message': 'This time zone is not known.',
                  },
                });
              }
              patientUser = _userJson(
                role: 'Patient',
                name: body['name'] as String,
                email: 'amina@example.com',
                textSize: 200,
                highContrast: false,
                dateOfBirth: body['date_of_birth'] as String?,
                timezone: body['timezone'] as String,
              );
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

        await tester.ensureVisible(
          find.byKey(const Key('home_settings_button')),
        );
        await tester.tap(find.byKey(const Key('home_settings_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('settings_profile_section')), findsOneWidget);
        expect(find.text('Text size: 200%'), findsOneWidget);

        // At 200% text scale, verify text scaler is 2.0 and Sign Out can still scroll into view.
        final scaledContext = tester.element(
          find.byKey(const Key('settings_text_size_value')),
        );
        expect(MediaQuery.textScalerOf(scaledContext).scale(14), 28.0);

        await tester.enterText(
          find.byKey(const Key('settings_timezone_field')),
          'Mars/Olympus',
        );
        await tester.ensureVisible(
          find.byKey(const Key('settings_save_profile_button')),
        );
        await tester.tap(find.byKey(const Key('settings_save_profile_button')));
        await tester.pumpAndSettle();

        expect(find.text('This time zone is not known.'), findsAtLeastNWidgets(1));

        await tester.enterText(
          find.byKey(const Key('settings_name_field')),
          'Amina Khan',
        );
        await tester.enterText(
          find.byKey(const Key('settings_timezone_field')),
          'Europe/London',
        );
        await tester.ensureVisible(
          find.byKey(const Key('settings_save_profile_button')),
        );
        await tester.tap(find.byKey(const Key('settings_save_profile_button')));
        await tester.pumpAndSettle();

        expect(putProfileCalls, 2);
        expect(find.text('Profile updated.'), findsOneWidget);
        expect(container.read(authControllerProvider).user?.name, 'Amina Khan');
        expect(
          container.read(displaySettingsProvider).timezone,
          'Europe/London',
        );

        await tester.ensureVisible(
          find.byKey(const Key('settings_sign_out_button')),
        );
        expect(
          find.byKey(const Key('settings_sign_out_button')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'calls GET /profile on launch after refresh and when app resumes',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-old',
          initialRefreshToken: 'refresh-old',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();

        var getProfileCalls = 0;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(
                200,
                _tokenOutJson(
                  user: _userJson(
                    role: 'Patient',
                    name: 'Amina Initial',
                    textSize: 100,
                    highContrast: false,
                  ),
                ),
              );
            }
            if (options.method == 'GET' && options.path == '/profile') {
              getProfileCalls++;
              return _jsonResponse(
                200,
                _userJson(
                  role: 'Patient',
                  name: getProfileCalls == 1 ? 'Amina Launch' : 'Amina Resumed',
                  textSize: getProfileCalls == 1 ? 120 : 160,
                  highContrast: getProfileCalls > 1,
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

        expect(getProfileCalls, 1);
        expect(container.read(authControllerProvider).user?.name, 'Amina Launch');
        expect(container.read(displaySettingsProvider).textSize, 120);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(getProfileCalls, 2);
        expect(container.read(authControllerProvider).user?.name, 'Amina Resumed');
        expect(container.read(displaySettingsProvider).textSize, 160);
        expect(container.read(displaySettingsProvider).highContrast, isTrue);
      },
    );
  });
}
