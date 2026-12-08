import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/medicines/presentation/screens/manual_medicine_screen.dart';
import 'package:medi_vision/features/medicines/presentation/screens/medicine_review_screen.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';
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

class _FakePrescriptionImagePicker implements PrescriptionImagePicker {
  _FakePrescriptionImagePicker({this.nextResult});

  PickedImageData? nextResult;
  final List<ImageSource> requestedSources = <ImageSource>[];

  @override
  Future<PickedImageData?> pickImage(ImageSource source) async {
    requestedSources.add(source);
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
  int textSize = 100,
  bool highContrast = false,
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
    'features': null,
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

Future<void> _openPatientMyMedicines(WidgetTester tester) async {
  await tester.tap(
    find.byKey(const Key('patient_feature_PersonalHealthWallet')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('wallet_section_card_MyMedicines')));
  await tester.pumpAndSettle();
}

void main() {
  group('UC-07 & UC-08 Medicine OCR, Review, and Manual Entry', () {
    testWidgets(
      'Unreviewed OCR medicine shows Confirm, blank name does not call confirm, and editing+confirming works without scheduling',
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

        final medicines = <Map<String, dynamic>>[];
        final requestedPaths = <String>[];
        var confirmCalls = 0;
        Map<String, dynamic>? lastUpdatePayload;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          picker: fakePicker,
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
              return _jsonResponse(200, medicines);
            }
            if (options.method == 'POST' && options.path == '/ocr') {
              expect(options.data, isA<FormData>());
              final formData = options.data as FormData;
              expect(formData.files.first.key, 'file');
              // Patient omits patient_id.
              expect(
                formData.fields.any((e) => e.key == 'patient_id'),
                isFalse,
              );
              final med = <String, dynamic>{
                'medicine_id': 'med-ocr-1',
                'patient_id': '11111111-1111-1111-1111-111111111111',
                'name': 'Paracetamol 500 mg',
                'strength': '500 mg',
                'instructions': '1 tablet twice a day after meals',
                'source': 'OCR',
                'status': 'Unreviewed',
                'schedule': null,
              };
              medicines.add(med);
              return _jsonResponse(200, <String, dynamic>{
                'usable': true,
                'message': 'Please check and correct the details, then confirm.',
                'lines': <String>[
                  'Paracetamol 500 mg',
                  '1 tablet twice a day after meals',
                ],
                'processing_ms': 14,
                'medicine': med,
              });
            }
            if (options.method == 'PUT' &&
                options.path == '/medicines/med-ocr-1') {
              lastUpdatePayload = options.data as Map<String, dynamic>;
              medicines[0] = <String, dynamic>{
                'medicine_id': 'med-ocr-1',
                'patient_id': '11111111-1111-1111-1111-111111111111',
                'name': lastUpdatePayload!['name'],
                'strength': lastUpdatePayload!['strength'],
                'instructions': lastUpdatePayload!['instructions'],
                'source': 'OCR',
                'status': 'Unreviewed',
                'schedule': null,
              };
              return _jsonResponse(200, medicines[0]);
            }
            if (options.method == 'PUT' &&
                options.path == '/medicines/med-ocr-1/confirm') {
              confirmCalls++;
              medicines[0] = <String, dynamic>{
                ...medicines[0],
                'status': 'Confirmed',
              };
              return _jsonResponse(200, medicines[0]);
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

        await _openPatientMyMedicines(tester);

        expect(
          find.byKey(const Key('medicines_capture_prescription_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('medicines_upload_prescription_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('medicines_enter_manually_button')),
          findsOneWidget,
        );

        // Upload prescription -> OCR returns usable=true, Unreviewed.
        await tester.tap(
          find.byKey(const Key('medicines_upload_prescription_button')),
        );
        await tester.pumpAndSettle();

        expect(fakePicker.requestedSources, <ImageSource>[ImageSource.gallery]);
        expect(find.byType(MedicineReviewScreen), findsOneWidget);
        expect(find.text('Unreviewed'), findsOneWidget);
        expect(find.text('Paracetamol 500 mg'), findsAtLeastNWidgets(1));
        expect(
          find.text('1 tablet twice a day after meals'),
          findsAtLeastNWidgets(1),
        );
        expect(
          find.byKey(const Key('medicine_confirm_button')),
          findsOneWidget,
        );

        // Clearing name to blank and tapping Confirm must NOT call confirm endpoint.
        await tester.enterText(
          find.byKey(const Key('medicine_review_name_field')),
          '   ',
        );
        await tester.ensureVisible(
          find.byKey(const Key('medicine_confirm_button')),
        );
        await tester.tap(find.byKey(const Key('medicine_confirm_button')));
        await tester.pumpAndSettle();

        expect(confirmCalls, 0);
        expect(find.text('Enter the medicine name.'), findsOneWidget);

        // Enter corrected name and confirm -> PUT /medicines/{id} then PUT /confirm.
        await tester.enterText(
          find.byKey(const Key('medicine_review_name_field')),
          'Paracetamol',
        );
        await tester.ensureVisible(
          find.byKey(const Key('medicine_confirm_button')),
        );
        await tester.tap(find.byKey(const Key('medicine_confirm_button')));
        await tester.pumpAndSettle();

        expect(lastUpdatePayload, <String, dynamic>{
          'name': 'Paracetamol',
          'strength': '500 mg',
          'instructions': '1 tablet twice a day after meals',
        });
        expect(confirmCalls, 1);
        expect(find.text('Confirmed'), findsOneWidget);
        expect(find.text('Medicine confirmed.'), findsOneWidget);

        // Return to MyMedicines and verify Confirmed medicine is updated.
        await tester.ensureVisible(
          find.byKey(const Key('medicine_back_button')),
        );
        await tester.tap(find.byKey(const Key('medicine_back_button')));
        await tester.pumpAndSettle();

        expect(find.byType(WalletSectionScreen), findsOneWidget);
        expect(find.text('Paracetamol'), findsOneWidget);
        expect(find.text('Confirmed'), findsOneWidget);
        expect(
          requestedPaths.any((String p) => p.contains('/schedule')),
          isFalse,
        );
      },
    );

    testWidgets(
      'Unreviewed OCR medicine in MyMedicines list shows Review & Confirm, and editing a Confirmed medicine warns and returns it to Unreviewed',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'pt-access',
          initialRefreshToken: 'pt-refresh',
        );
        final settingsStorage = _InMemoryDisplaySettingsStorage();
        final patientUser = _userJson(role: 'Patient');

        final medicines = <Map<String, dynamic>>[
          <String, dynamic>{
            'medicine_id': 'med-unrev',
            'patient_id': '11111111-1111-1111-1111-111111111111',
            'name': 'Metformin',
            'strength': '500 mg',
            'instructions': 'With breakfast',
            'source': 'OCR',
            'status': 'Unreviewed',
            'schedule': null,
          },
          <String, dynamic>{
            'medicine_id': 'med-conf',
            'patient_id': '11111111-1111-1111-1111-111111111111',
            'name': 'Amlodipine',
            'strength': '5 mg',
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
        ];

        var putCalled = false;
        var confirmUnrevCalls = 0;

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
            if (options.method == 'GET' && options.path == '/wallet/MyMedicines') {
              return _jsonResponse(200, medicines);
            }
            if (options.method == 'PUT' &&
                options.path == '/medicines/med-unrev/confirm') {
              confirmUnrevCalls++;
              medicines[0] = <String, dynamic>{
                ...medicines[0],
                'status': 'Confirmed',
              };
              return _jsonResponse(200, medicines[0]);
            }
            if (options.method == 'PUT' &&
                options.path == '/medicines/med-conf') {
              putCalled = true;
              final body = options.data as Map<String, dynamic>;
              medicines[1] = <String, dynamic>{
                'medicine_id': 'med-conf',
                'patient_id': '11111111-1111-1111-1111-111111111111',
                'name': body['name'],
                'strength': body['strength'],
                'instructions': body['instructions'],
                'source': 'Manual',
                'status': 'Unreviewed',
                'schedule': <String, dynamic>{
                  'schedule_id': 'sch-1',
                  'times': <String>['08:00'],
                  'repeat': 'daily',
                  'paused': true,
                },
              };
              return _jsonResponse(200, medicines[1]);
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

        await _openPatientMyMedicines(tester);

        // Unreviewed OCR medicine shows Review & Confirm button.
        final reviewBtn = find.byKey(
          const Key('medicine_review_confirm_button_med-unrev'),
        );
        expect(reviewBtn, findsOneWidget);
        await tester.tap(reviewBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('medicine_confirm_button')), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('medicine_confirm_button')),
        );
        await tester.tap(find.byKey(const Key('medicine_confirm_button')));
        await tester.pumpAndSettle();
        expect(confirmUnrevCalls, 1);

        await tester.ensureVisible(
          find.byKey(const Key('medicine_back_button')),
        );
        await tester.tap(find.byKey(const Key('medicine_back_button')));
        await tester.pumpAndSettle();

        // Confirmed medicine shows Edit button and warning notice on the form.
        await tester.ensureVisible(
          find.byKey(const Key('medicine_edit_button_med-conf')),
        );
        await tester.tap(
          find.byKey(const Key('medicine_edit_button_med-conf')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('medicine_confirmed_edit_notice')),
          findsOneWidget,
        );
        expect(
          find.textContaining('returns it to Unreviewed and pauses reminders'),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('medicine_review_instructions_field')),
          'Take before sleep',
        );
        await tester.ensureVisible(
          find.byKey(const Key('medicine_save_changes_button')),
        );
        await tester.tap(
          find.byKey(const Key('medicine_save_changes_button')),
        );
        await tester.pumpAndSettle();

        expect(putCalled, isTrue);
        expect(find.text('Unreviewed'), findsOneWidget);
        expect(find.byKey(const Key('medicine_confirm_button')), findsOneWidget);
      },
    );

    testWidgets(
      'usable false and 503 ocr_unavailable open the manual form with the API message and save Confirmed medicine',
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
            filename: 'rx.jpg',
          ),
        );

        var ocrAttempt = 0;
        Map<String, dynamic>? manualPostPayload;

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
            if (options.method == 'GET' && options.path == '/wallet/MyMedicines') {
              return _jsonResponse(200, <Map<String, dynamic>>[]);
            }
            if (options.method == 'POST' && options.path == '/ocr') {
              ocrAttempt++;
              if (ocrAttempt == 1) {
                return _jsonResponse(200, <String, dynamic>{
                  'usable': false,
                  'message':
                      'No readable text was found. Please enter the medicine manually.',
                  'lines': <String>[],
                  'processing_ms': 9,
                  'medicine': null,
                });
              }
              return _jsonResponse(503, <String, dynamic>{
                'detail': <String, dynamic>{
                  'code': 'ocr_unavailable',
                  'message':
                      'Reading the prescription failed. Please enter the medicine manually.',
                },
              });
            }
            if (options.method == 'POST' && options.path == '/medicines') {
              manualPostPayload = options.data as Map<String, dynamic>;
              return _jsonResponse(201, <String, dynamic>{
                'medicine_id': 'med-manual-1',
                'patient_id': '11111111-1111-1111-1111-111111111111',
                'name': manualPostPayload!['name'],
                'strength': manualPostPayload!['strength'],
                'instructions': manualPostPayload!['instructions'],
                'source': 'Manual',
                'status': 'Confirmed',
                'schedule': null,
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

        await _openPatientMyMedicines(tester);

        // 1. Capture prescription -> usable=false opens ManualMedicineScreen with API message.
        await tester.tap(
          find.byKey(const Key('medicines_capture_prescription_button')),
        );
        await tester.pumpAndSettle();

        expect(fakePicker.requestedSources, <ImageSource>[ImageSource.camera]);
        expect(find.byType(ManualMedicineScreen), findsOneWidget);
        expect(
          find.text(
            'No readable text was found. Please enter the medicine manually.',
          ),
          findsOneWidget,
        );

        // Go back and test 503 ocr_unavailable -> also opens ManualMedicineScreen with API message.
        await tester.ensureVisible(
          find.byKey(const Key('manual_medicine_cancel_button')),
        );
        await tester.tap(find.byKey(const Key('manual_medicine_cancel_button')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('medicines_upload_prescription_button')),
        );
        await tester.tap(
          find.byKey(const Key('medicines_upload_prescription_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ManualMedicineScreen), findsOneWidget);
        expect(
          find.text(
            'Reading the prescription failed. Please enter the medicine manually.',
          ),
          findsOneWidget,
        );

        // Fill and save manual medicine -> POST /medicines -> Confirmed in MyMedicines.
        await tester.enterText(
          find.byKey(const Key('manual_medicine_name_field')),
          'Atorvastatin',
        );
        await tester.enterText(
          find.byKey(const Key('manual_medicine_strength_field')),
          '20 mg',
        );
        await tester.enterText(
          find.byKey(const Key('manual_medicine_instructions_field')),
          'At bedtime',
        );
        await tester.ensureVisible(
          find.byKey(const Key('manual_medicine_save_button')),
        );
        await tester.tap(find.byKey(const Key('manual_medicine_save_button')));
        await tester.pumpAndSettle();

        expect(manualPostPayload, <String, dynamic>{
          'name': 'Atorvastatin',
          'strength': '20 mg',
          'instructions': 'At bedtime',
        });
        expect(find.byType(WalletSectionScreen), findsOneWidget);
        expect(find.text('Atorvastatin'), findsOneWidget);
        expect(find.text('Confirmed'), findsOneWidget);
        expect(find.text('Source: Manual'), findsOneWidget);
      },
    );

    testWidgets(
      'No network shows an error and keeps the manual form available and preservable',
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

        var offline = true;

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
            if (options.method == 'GET' && options.path == '/wallet/MyMedicines') {
              return _jsonResponse(200, <Map<String, dynamic>>[]);
            }
            if (options.method == 'POST' && options.path == '/ocr') {
              throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              );
            }
            if (options.method == 'POST' && options.path == '/medicines') {
              if (offline) {
                throw DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                );
              }
              final body = options.data as Map<String, dynamic>;
              return _jsonResponse(201, <String, dynamic>{
                'medicine_id': 'med-manual-net',
                'patient_id': '11111111-1111-1111-1111-111111111111',
                'name': body['name'],
                'strength': body['strength'],
                'instructions': body['instructions'],
                'source': 'Manual',
                'status': 'Confirmed',
                'schedule': null,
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

        await _openPatientMyMedicines(tester);

        // OCR fails due to network error -> error banner shown, Enter manually stays available.
        await tester.tap(
          find.byKey(const Key('medicines_upload_prescription_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('wallet_section_error_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('medicines_enter_manually_button')),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const Key('medicines_enter_manually_button')),
        );
        await tester.tap(
          find.byKey(const Key('medicines_enter_manually_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ManualMedicineScreen), findsOneWidget);

        // Submit while offline -> error shown and form + entered values stay available.
        await tester.enterText(
          find.byKey(const Key('manual_medicine_name_field')),
          'Losartan',
        );
        await tester.ensureVisible(
          find.byKey(const Key('manual_medicine_save_button')),
        );
        await tester.tap(find.byKey(const Key('manual_medicine_save_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('manual_medicine_error_banner')),
          findsOneWidget,
        );
        expect(find.byType(ManualMedicineScreen), findsOneWidget);
        expect(find.text('Losartan'), findsOneWidget);

        // Network recovers -> retry succeeds without retyping.
        offline = false;
        await tester.ensureVisible(
          find.byKey(const Key('manual_medicine_save_button')),
        );
        await tester.tap(find.byKey(const Key('manual_medicine_save_button')));
        await tester.pumpAndSettle();

        expect(find.byType(WalletSectionScreen), findsOneWidget);
        expect(find.text('Losartan'), findsOneWidget);
      },
    );

    testWidgets(
      'Caregiver includes patient_id on POST /ocr and POST /medicines when Edit-permitted, and hides actions when View-only; 200% text scale works',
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
        final caregiverUser = _userJson(
          role: 'Caregiver',
          accountId: '22222222-2222-2222-2222-222222222222',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
          textSize: 200,
          highContrast: true,
        );
        final fakePicker = _FakePrescriptionImagePicker(
          nextResult: PickedImageData(
            bytes: _validPngBytes,
            filename: 'rx.png',
          ),
        );

        String? ocrPatientId;
        Map<String, dynamic>? manualPayload;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          settingsStorage: settingsStorage,
          picker: fakePicker,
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
                  'patient_id': 'patient-edit',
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
                <String, dynamic>{
                  'patient_id': 'patient-view',
                  'name': 'Dada Jan',
                  'arrangement': 'PatientManaged',
                  'link_id': 'link-2',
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
                options.path.endsWith('/wallet/MyMedicines')) {
              return _jsonResponse(200, <Map<String, dynamic>>[
                <String, dynamic>{
                  'medicine_id': 'med-1',
                  'patient_id': 'patient-view',
                  'name': 'Aspirin',
                  'strength': '75 mg',
                  'instructions': 'Morning',
                  'source': 'OCR',
                  'status': 'Unreviewed',
                  'schedule': null,
                },
              ]);
            }
            if (options.method == 'POST' && options.path == '/ocr') {
              final formData = options.data as FormData;
              ocrPatientId = formData.fields
                  .where((e) => e.key == 'patient_id')
                  .map((e) => e.value)
                  .firstOrNull;
              return _jsonResponse(200, <String, dynamic>{
                'usable': false,
                'message': 'No readable text was found. Enter manually.',
                'lines': <String>[],
                'processing_ms': 10,
                'medicine': null,
              });
            }
            if (options.method == 'POST' && options.path == '/medicines') {
              manualPayload = options.data as Map<String, dynamic>;
              return _jsonResponse(201, <String, dynamic>{
                'medicine_id': 'med-cg-1',
                'patient_id': 'patient-edit',
                'name': manualPayload!['name'],
                'strength': manualPayload!['strength'],
                'instructions': manualPayload!['instructions'],
                'source': 'Manual',
                'status': 'Confirmed',
                'schedule': null,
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

        // View-only patient hides Capture/Upload/Enter manually and Review & Confirm.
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

        expect(find.byKey(const Key('medicines_actions_card')), findsNothing);
        expect(
          find.byKey(const Key('medicine_review_confirm_button_med-1')),
          findsNothing,
        );

        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Edit-permitted patient sends patient_id on POST /ocr and POST /medicines.
        await tester.ensureVisible(
          find.byKey(const Key('linked_patient_open_wallet_patient-edit')),
        );
        await tester.tap(
          find.byKey(const Key('linked_patient_open_wallet_patient-edit')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('wallet_section_card_MyMedicines')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('medicines_upload_prescription_button')),
        );
        await tester.tap(
          find.byKey(const Key('medicines_upload_prescription_button')),
        );
        await tester.pumpAndSettle();

        expect(ocrPatientId, 'patient-edit');
        expect(find.byType(ManualMedicineScreen), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('manual_medicine_name_field')),
          'Vitamin D',
        );
        await tester.ensureVisible(
          find.byKey(const Key('manual_medicine_save_button')),
        );
        await tester.tap(find.byKey(const Key('manual_medicine_save_button')));
        await tester.pumpAndSettle();

        expect(manualPayload, <String, dynamic>{
          'name': 'Vitamin D',
          'strength': null,
          'instructions': null,
          'patient_id': 'patient-edit',
        });
        expect(find.text('Vitamin D'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
