import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/linked_patients_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';
import 'package:medi_vision/features/wallet/presentation/screens/wallet_overview_screen.dart';
import 'package:medi_vision/features/wallet/presentation/screens/wallet_section_screen.dart';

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

class _FakePrescriptionImagePicker implements PrescriptionImagePicker {
  _FakePrescriptionImagePicker({this.nextResult});

  PickedImageData? nextResult;
  Exception? nextError;
  final List<ImageSource> requestedSources = <ImageSource>[];

  @override
  Future<PickedImageData?> pickImage(ImageSource source) async {
    requestedSources.add(source);
    if (nextError != null) {
      throw nextError!;
    }
    return nextResult;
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

ResponseBody _bytesResponse(Uint8List bytes, {String contentType = 'image/png'}) {
  return ResponseBody.fromBytes(
    bytes,
    200,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[contentType],
    },
  );
}

ResponseBody _emptyResponse(int statusCode) {
  return ResponseBody.fromString('', statusCode);
}

// Valid 1x1 transparent PNG bytes.
final Uint8List _validPngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

Map<String, dynamic> _userJson({
  required String role,
  String accountId = '11111111-1111-1111-1111-111111111111',
  String name = 'Amina Bibi',
  String? email = 'amina@example.com',
  Map<String, bool>? features,
}) {
  return <String, dynamic>{
    'account_id': accountId,
    'name': name,
    'email': email,
    'role': role,
    'text_size': 100,
    'high_contrast': false,
    'date_of_birth': null,
    'timezone': 'Asia/Karachi',
    'features': features,
  };
}

ProviderContainer _createTestContainer({
  required _InMemoryTokenStorage tokenStorage,
  required _InMemoryDisplaySettingsStorage settingsStorage,
  required _AdapterHandler handler,
  _FakePrescriptionImagePicker? picker,
}) {
  return ProviderContainer(
    overrides: <Override>[
      tokenStorageProvider.overrideWithValue(tokenStorage),
      displaySettingsStorageProvider.overrideWithValue(settingsStorage),
      if (picker != null)
        prescriptionImagePickerProvider.overrideWithValue(picker),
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
  group('Wallet section permissions visibility', () {
    test('PatientManaged permissions show only can_view sections and gate edits by can_edit', () {
      const patient = PatientSummary(
        patientId: 'p-1',
        name: 'Amina Bibi',
        arrangement: 'PatientManaged',
        linkId: 'link-1',
        permissions: <SectionPermission>[
          SectionPermission(
            section: WalletSection.myMedicines,
            canView: true,
            canEdit: false,
          ),
          SectionPermission(
            section: WalletSection.allergies,
            canView: true,
            canEdit: false,
          ),
          SectionPermission(
            section: WalletSection.appointments,
            canView: true,
            canEdit: true,
          ),
          SectionPermission(
            section: WalletSection.healthHistory,
            canView: false,
            canEdit: false,
          ),
        ],
      );

      expect(patient.viewableSections, <WalletSection>[
        WalletSection.myMedicines,
        WalletSection.allergies,
        WalletSection.appointments,
      ]);
      expect(patient.canEditSection(WalletSection.allergies), isFalse);
      expect(patient.canEditSection(WalletSection.appointments), isTrue);
      expect(patient.canViewSection(WalletSection.healthHistory), isFalse);
      expect(patient.canViewSection(WalletSection.emergencyProfile), isFalse);
      expect(patient.canViewSection(WalletSection.prescriptionImages), isFalse);
    });

    test('CaregiverCreated patient allows viewing and editing every section', () {
      const created = PatientSummary(
        patientId: 'p-2',
        name: 'Dada Jan',
        arrangement: 'CaregiverCreated',
        linkId: 'link-2',
      );

      expect(created.viewableSections, WalletSection.values);
      for (final section in WalletSection.values) {
        expect(created.canViewSection(section), isTrue);
        expect(created.canEditSection(section), isTrue);
      }
    });

    testWidgets(
      'caregiver sees only permitted PatientManaged sections, hides edit on View-only, shows edit on Edit-permitted, and refreshes GET /patients on resume',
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

        var patientsCalls = 0;
        var currentPermissions = <Map<String, dynamic>>[
          <String, dynamic>{
            'section': 'MyMedicines',
            'can_view': true,
            'can_edit': false,
          },
          <String, dynamic>{
            'section': 'Allergies',
            'can_view': true,
            'can_edit': false,
          },
          <String, dynamic>{
            'section': 'Appointments',
            'can_view': true,
            'can_edit': true,
          },
          <String, dynamic>{
            'section': 'HealthHistory',
            'can_view': false,
            'can_edit': false,
          },
        ];

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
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
              patientsCalls++;
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'patient_id': 'patient-1',
                  'name': 'Amina Bibi',
                  'arrangement': 'PatientManaged',
                  'link_id': 'link-1',
                  'permissions': currentPermissions,
                  'features': null,
                },
                <String, dynamic>{
                  'patient_id': 'patient-2',
                  'name': 'Dada Jan',
                  'arrangement': 'CaregiverCreated',
                  'link_id': 'link-2',
                  'permissions': <Map<String, dynamic>>[],
                  'features': <String, bool>{
                    'PersonalHealthWallet': true,
                    'MedicineReminders': false,
                    'FaceRecognition': false,
                  },
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/patients/patient-1/wallet/Allergies') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'record_id': 'alg-1',
                  'section': 'Allergies',
                  'details': <String, dynamic>{'description': 'Penicillin'},
                  'has_file': false,
                  'created_at': '2026-12-01T10:00:00Z',
                },
              ]);
            }
            if (options.method == 'GET' &&
                options.path == '/patients/patient-1/wallet/Appointments') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'record_id': 'apt-1',
                  'section': 'Appointments',
                  'details': <String, dynamic>{
                    'date_time': '2026-12-10 09:00',
                    'doctor': 'Dr. Khan',
                  },
                  'has_file': false,
                  'created_at': '2026-12-01T10:00:00Z',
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

        expect(find.byType(LinkedPatientsScreen), findsOneWidget);
        expect(patientsCalls, 1);

        // Open PatientManaged patient wallet.
        await tester.tap(
          find.byKey(const Key('linked_patient_open_wallet_patient-1')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(WalletOverviewScreen), findsOneWidget);
        expect(
          find.byKey(const Key('wallet_section_card_MyMedicines')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_section_card_Allergies')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_section_card_Appointments')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_section_card_HealthHistory')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('wallet_section_card_EmergencyProfile')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('wallet_section_card_PrescriptionImages')),
          findsNothing,
        );

        // Open Allergies (View-only) -> Add button MUST be hidden.
        await tester.tap(find.byKey(const Key('wallet_section_card_Allergies')));
        await tester.pumpAndSettle();
        expect(find.byType(WalletSectionScreen), findsOneWidget);
        expect(find.text('Penicillin'), findsOneWidget);
        expect(find.byKey(const Key('wallet_add_button')), findsNothing);

        // Go back and open Appointments (Edit permitted) -> Add & Edit buttons visible.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_section_card_Appointments')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('wallet_add_button')), findsOneWidget);
        expect(
          find.byKey(const Key('wallet_edit_button_apt-1')),
          findsOneWidget,
        );

        // Simulate app resume after patient changed permissions -> GET /patients refreshes
        // and Edit on Appointments is immediately removed.
        currentPermissions = <Map<String, dynamic>>[
          <String, dynamic>{
            'section': 'Appointments',
            'can_view': true,
            'can_edit': false,
          },
        ];
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(patientsCalls, 2);
        expect(find.byKey(const Key('wallet_add_button')), findsNothing);
        expect(find.byKey(const Key('wallet_edit_button_apt-1')), findsNothing);

        // Back to Overview -> only Appointments remains visible.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('wallet_section_card_Appointments')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('wallet_section_card_Allergies')),
          findsNothing,
        );
      },
    );
  });

  group('Patient & Caregiver Wallet CRUD, Images, and Error Handling', () {
    testWidgets(
      'patient lists MyMedicines status-only, adds Allergies/HealthHistory without in-place edit, adds+updates Appointments, omits record_id on EmergencyProfile, and handles 413/403',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final patientUser = _userJson(role: 'Patient');

        final requestedPaths = <String>[];
        Map<String, dynamic>? lastEmergencyPut;
        Map<String, dynamic>? lastAppointmentPut;

        final allergies = <Map<String, dynamic>>[];
        final appointments = <Map<String, dynamic>>[
          <String, dynamic>{
            'record_id': 'apt-1',
            'section': 'Appointments',
            'details': <String, dynamic>{
              'date_time': '2026-12-10 09:00',
              'doctor': 'Dr. Ali',
            },
            'has_file': false,
            'created_at': '2026-12-01T10:00:00Z',
          },
        ];
        final emergencyProfiles = <Map<String, dynamic>>[];

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            requestedPaths.add('${options.method} ${options.path}');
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
            if (options.method == 'GET' && options.path == '/wallet/MyMedicines') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'medicine_id': 'med-1',
                  'patient_id': '11111111-1111-1111-1111-111111111111',
                  'name': 'Metformin',
                  'strength': '500mg',
                  'instructions': 'After breakfast',
                  'source': 'OCR',
                  'status': 'Unreviewed',
                  'schedule': null,
                },
                <String, dynamic>{
                  'medicine_id': 'med-2',
                  'patient_id': '11111111-1111-1111-1111-111111111111',
                  'name': 'Amlodipine',
                  'strength': '5mg',
                  'instructions': 'Once daily',
                  'source': 'Manual',
                  'status': 'Confirmed',
                  'schedule': <String, dynamic>{
                    'schedule_id': 'sch-1',
                    'times': <String>['08:00'],
                    'repeat': 'daily',
                    'paused': false,
                  },
                },
              ]);
            }
            if (options.method == 'GET' && options.path == '/wallet/Allergies') {
              return _jsonResponse(200, allergies);
            }
            if (options.method == 'PUT' && options.path == '/wallet/Allergies') {
              final body = options.data as Map<String, dynamic>;
              final details = body['details'] as Map<String, dynamic>;
              if ((details['description'] as String) == 'TOO_LONG') {
                return _jsonResponse(413, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'too_large',
                    'message': 'These details are too long.',
                  },
                });
              }
              final created = <String, dynamic>{
                'record_id': 'alg-new',
                'section': 'Allergies',
                'details': details,
                'has_file': false,
                'created_at': '2026-12-06T12:00:00Z',
              };
              allergies.add(created);
              return _jsonResponse(200, created);
            }
            if (options.method == 'GET' &&
                options.path == '/wallet/Appointments') {
              return _jsonResponse(200, appointments);
            }
            if (options.method == 'PUT' &&
                options.path == '/wallet/Appointments') {
              lastAppointmentPut = options.data as Map<String, dynamic>;
              final updated = <String, dynamic>{
                'record_id': 'apt-1',
                'section': 'Appointments',
                'details': lastAppointmentPut!['details'],
                'has_file': false,
                'created_at': '2026-12-01T10:00:00Z',
              };
              appointments[0] = updated;
              return _jsonResponse(200, updated);
            }
            if (options.method == 'GET' &&
                options.path == '/wallet/EmergencyProfile') {
              return _jsonResponse(200, emergencyProfiles);
            }
            if (options.method == 'PUT' &&
                options.path == '/wallet/EmergencyProfile') {
              lastEmergencyPut = options.data as Map<String, dynamic>;
              final saved = <String, dynamic>{
                'record_id': 'emg-1',
                'section': 'EmergencyProfile',
                'details': lastEmergencyPut!['details'],
                'has_file': false,
                'created_at': '2026-12-06T12:00:00Z',
              };
              if (emergencyProfiles.isEmpty) {
                emergencyProfiles.add(saved);
              } else {
                emergencyProfiles[0] = saved;
              }
              return _jsonResponse(200, saved);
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
        await tester.tap(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(WalletOverviewScreen), findsOneWidget);

        // 1. MyMedicines: list & status only.
        await tester.tap(
          find.byKey(const Key('wallet_section_card_MyMedicines')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Metformin'), findsOneWidget);
        expect(find.text('Unreviewed'), findsOneWidget);
        expect(find.text('Amlodipine'), findsOneWidget);
        expect(find.text('Confirmed'), findsOneWidget);
        expect(find.byKey(const Key('wallet_add_button')), findsNothing);

        // 2. Allergies: 413 too_large shown, then add succeeds with NO in-place Edit button.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('wallet_section_card_Allergies')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('wallet_add_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('wallet_field_description')),
          'TOO_LONG',
        );
        await tester.tap(find.byKey(const Key('wallet_dialog_save_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('wallet_dialog_error_banner')),
          findsOneWidget,
        );
        expect(find.text('These details are too long.'), findsAtLeastNWidgets(1));

        await tester.enterText(
          find.byKey(const Key('wallet_field_description')),
          'Peanuts',
        );
        await tester.tap(find.byKey(const Key('wallet_dialog_save_button')));
        await tester.pumpAndSettle();
        expect(find.text('Peanuts'), findsOneWidget);
        expect(
          find.byKey(const Key('wallet_edit_button_alg-new')),
          findsNothing,
        );

        // 3. Appointments: can be updated in place sending record_id.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_section_card_Appointments')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('wallet_edit_button_apt-1')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('wallet_field_date_time')),
          '2026-12-12 11:30',
        );
        await tester.tap(find.byKey(const Key('wallet_dialog_save_button')));
        await tester.pumpAndSettle();
        expect(lastAppointmentPut, isNotNull);
        expect(lastAppointmentPut!['record_id'], 'apt-1');
        expect(find.text('2026-12-12 11:30'), findsOneWidget);

        // 4. EmergencyProfile: omits record_id on PUT.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('wallet_section_card_EmergencyProfile')),
        );
        await tester.tap(
          find.byKey(const Key('wallet_section_card_EmergencyProfile')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_emergency_edit_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('wallet_field_emergency_contact')),
          '+92-300-1234567',
        );
        await tester.tap(find.byKey(const Key('wallet_dialog_save_button')));
        await tester.pumpAndSettle();

        expect(lastEmergencyPut, isNotNull);
        expect(lastEmergencyPut!.containsKey('record_id'), isFalse);
        expect(find.text('+92-300-1234567'), findsOneWidget);

        // Never called /ocr, /medicines, /doses, or PUT on MyMedicines/PrescriptionImages.
        expect(
          requestedPaths.any(
            (p) =>
                p.contains('/ocr') ||
                p.contains('/medicines') ||
                p.contains('/doses') ||
                p == 'PUT /wallet/MyMedicines',
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'PrescriptionImages requests permission before picking, uploads multipart, downloads bytes for Image.memory, handles 413/422/403, and confirms before DELETE',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final patientUser = _userJson(role: 'Patient');
        final fakePicker = _FakePrescriptionImagePicker(
          nextResult: PickedImageData(
            bytes: _validPngBytes,
            filename: 'rx.png',
          ),
        );

        final images = <Map<String, dynamic>>[
          <String, dynamic>{
            'record_id': 'img-1',
            'section': 'PrescriptionImages',
            'details': <String, dynamic>{
              'content_type': 'image/png',
              'origin': 'upload',
            },
            'has_file': true,
            'created_at': '2026-12-06T09:00:00Z',
          },
        ];
        var deleteCalls = 0;
        var uploadAttempt = 0;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          picker: fakePicker,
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
                options.path == '/wallet/PrescriptionImages') {
              return _jsonResponse(200, images);
            }
            if (options.method == 'GET' &&
                options.path == '/wallet/PrescriptionImages/img-1/file') {
              return _bytesResponse(_validPngBytes);
            }
            if (options.method == 'GET' &&
                options.path == '/wallet/PrescriptionImages/img-2/file') {
              return _bytesResponse(_validPngBytes);
            }
            if (options.method == 'PUT' &&
                options.path == '/wallet/PrescriptionImages') {
              uploadAttempt++;
              expect(options.data, isA<FormData>());
              final formData = options.data as FormData;
              expect(formData.files.first.key, 'file');
              if (uploadAttempt == 1) {
                return _jsonResponse(413, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'file_too_large',
                    'message': 'The file is larger than 10 MB.',
                  },
                });
              }
              if (uploadAttempt == 2) {
                return _jsonResponse(422, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'invalid_image',
                    'message': 'Please upload a JPEG or PNG image.',
                  },
                });
              }
              images.add(<String, dynamic>{
                'record_id': 'img-2',
                'section': 'PrescriptionImages',
                'details': <String, dynamic>{'content_type': 'image/png'},
                'has_file': true,
                'created_at': '2026-12-06T12:00:00Z',
              });
              return _jsonResponse(200, <String, dynamic>{
                'record_id': 'img-2',
                'section': 'PrescriptionImages',
              });
            }
            if (options.method == 'DELETE' &&
                options.path == '/wallet/PrescriptionImages/img-1') {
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

        await tester.tap(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('wallet_section_card_PrescriptionImages')),
        );
        await tester.tap(
          find.byKey(const Key('wallet_section_card_PrescriptionImages')),
        );
        await tester.pumpAndSettle();

        // Downloaded bytes rendered as Image.memory.
        expect(
          find.byKey(const Key('wallet_image_memory_img-1')),
          findsOneWidget,
        );

        // 0. Permission denied before picking surfaces error without calling API.
        fakePicker.nextError = const ImagePickPermissionException(
          'Camera permission is required to take a prescription photo.',
        );
        await tester.tap(find.byKey(const Key('wallet_upload_camera_button')));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Camera permission is required to take a prescription photo.',
          ),
          findsOneWidget,
        );
        fakePicker.nextError = null;
        fakePicker.requestedSources.clear();

        // 1. 413 file_too_large surfaces API error.
        await tester.tap(find.byKey(const Key('wallet_upload_gallery_button')));
        await tester.pumpAndSettle();
        expect(fakePicker.requestedSources, <ImageSource>[ImageSource.gallery]);
        expect(find.text('The file is larger than 10 MB.'), findsOneWidget);

        // 2. 422 invalid_image surfaces API error.
        await tester.tap(find.byKey(const Key('wallet_upload_camera_button')));
        await tester.pumpAndSettle();
        expect(
          fakePicker.requestedSources,
          <ImageSource>[ImageSource.gallery, ImageSource.camera],
        );
        expect(find.text('Please upload a JPEG or PNG image.'), findsOneWidget);

        // 3. Successful upload adds img-2 and downloads its bytes.
        await tester.tap(find.byKey(const Key('wallet_upload_gallery_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('wallet_image_memory_img-2')),
          findsOneWidget,
        );

        // 4. Delete confirms before calling DELETE.
        await tester.ensureVisible(
          find.byKey(const Key('wallet_delete_image_button_img-1')),
        );
        await tester.tap(
          find.byKey(const Key('wallet_delete_image_button_img-1')),
        );
        await tester.pumpAndSettle();
        expect(deleteCalls, 0);
        await tester.tap(
          find.byKey(const Key('wallet_delete_image_confirm_button')),
        );
        await tester.pumpAndSettle();
        expect(deleteCalls, 1);
        expect(find.byKey(const Key('wallet_record_card_img-1')), findsNothing);
      },
    );

    testWidgets(
      'paired phone with PersonalHealthWallet=false cannot open /wallet; 403 access_denied shows API message',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'paired-access',
          initialRefreshToken: 'paired-refresh',
        );
        final settingsStorage =
            _InMemoryDisplaySettingsStorage(initialIsPaired: true);

        final pairedUserDisabled = _userJson(
          role: 'Patient',
          name: 'Paired Patient',
          email: null,
          features: <String, bool>{
            'PersonalHealthWallet': false,
            'MedicineReminders': true,
            'FaceRecognition': false,
          },
        );

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'paired-live',
                'refresh_token': 'paired-refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': pairedUserDisabled,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, pairedUserDisabled);
            }
            return _jsonResponse(403, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'access_denied',
                'message': 'You do not have access to this information.',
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

        expect(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
          findsNothing,
        );

        // Router blocks /wallet when PersonalHealthWallet is false.
        container.read(routerProvider).go(AppRoutes.wallet);
        await tester.pumpAndSettle();
        expect(find.byType(WalletOverviewScreen), findsNothing);
        expect(find.byType(PatientHomeScreen), findsOneWidget);
      },
    );

    testWidgets(
      '403 access_denied on Wallet section displays the API message',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final patientUser = _userJson(role: 'Patient');

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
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
            if (options.method == 'GET' && options.path == '/wallet/Allergies') {
              return _jsonResponse(403, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'access_denied',
                  'message': 'You do not have access to this information.',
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

        await tester.tap(
          find.byKey(const Key('patient_feature_PersonalHealthWallet')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('wallet_section_card_Allergies')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('wallet_section_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text('You do not have access to this information.'),
          findsOneWidget,
        );
      },
    );
  });
}
