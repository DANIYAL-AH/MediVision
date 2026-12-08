import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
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
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/caregivers_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';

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
  String name = 'Amina Bibi',
  String? email = 'amina@example.com',
  Map<String, bool>? features,
}) {
  return <String, dynamic>{
    'account_id': '11111111-1111-1111-1111-111111111111',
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

Map<String, dynamic> _linkJson({
  required String linkId,
  required String status,
  String patientName = 'Amina Bibi',
  String caregiverName = 'Tariq Mahmood',
  String caregiverEmail = 'tariq@example.com',
  List<Map<String, dynamic>> permissions = const <Map<String, dynamic>>[],
}) {
  return <String, dynamic>{
    'link_id': linkId,
    'status': status,
    'arrangement': 'PatientManaged',
    'expires_at': '2026-12-13T12:00:00Z',
    'patient': <String, dynamic>{
      'account_id': '11111111-1111-1111-1111-111111111111',
      'name': patientName,
    },
    'caregiver': <String, dynamic>{
      'account_id': '22222222-2222-2222-2222-222222222222',
      'name': caregiverName,
      'email': caregiverEmail,
    },
    'permissions': permissions,
    'notifications_enabled': true,
  };
}

ProviderContainer _createTestContainer({
  required _InMemoryTokenStorage tokenStorage,
  required _AdapterHandler handler,
}) {
  return ProviderContainer(
    overrides: <Override>[
      tokenStorageProvider.overrideWithValue(tokenStorage),
      displaySettingsStorageProvider.overrideWithValue(
        _InMemoryDisplaySettingsStorage(),
      ),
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
  group('UC-05 SectionPermission Edit-implies-View model', () {
    test('enabling Edit automatically sets canView=true in model and JSON', () {
      const initial = SectionPermission(
        section: WalletSection.myMedicines,
        canView: false,
        canEdit: false,
      );

      final withEdit = initial.withToggledEdit(true);
      expect(withEdit.canEdit, isTrue);
      expect(withEdit.canView, isTrue);
      expect(withEdit.toJson(), <String, dynamic>{
        'section': 'MyMedicines',
        'can_view': true,
        'can_edit': true,
      });

      final withViewOff = withEdit.withToggledView(false);
      expect(withViewOff.canView, isFalse);
      expect(withViewOff.canEdit, isFalse);
    });
  });

  group('UC-04 & UC-05 Patient Caregivers & Permissions UI', () {
    testWidgets(
      'shows Cancel on Pending, Manage Permissions & Revoke on Active, and sends Edit-implies-View payload',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-1',
          initialRefreshToken: 'refresh-1',
        );
        final patientUser = _userJson(role: 'Patient');

        final links = <Map<String, dynamic>>[
          _linkJson(
            linkId: 'link-pending',
            status: 'Pending',
            caregiverName: 'Pending Caregiver',
            caregiverEmail: 'pending@example.com',
          ),
          _linkJson(
            linkId: 'link-active',
            status: 'Active',
            caregiverName: 'Active Caregiver',
            caregiverEmail: 'active@example.com',
          ),
          _linkJson(
            linkId: 'link-expired',
            status: 'Expired',
            caregiverName: 'Expired Caregiver',
            caregiverEmail: 'expired@example.com',
          ),
        ];

        Map<String, dynamic>? lastPermissionsPayload;
        String? lastCancelledStatus;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'access-live',
                'refresh_token': 'refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': patientUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' && options.path == '/links') {
              return _jsonResponse(200, links);
            }
            if (options.method == 'PUT' &&
                options.path == '/links/link-pending') {
              final body = options.data as Map<String, dynamic>;
              lastCancelledStatus = body['status'] as String?;
              return _jsonResponse(
                200,
                _linkJson(
                  linkId: 'link-pending',
                  status: lastCancelledStatus ?? 'Cancelled',
                  caregiverName: 'Pending Caregiver',
                  caregiverEmail: 'pending@example.com',
                ),
              );
            }
            if (options.method == 'PUT' &&
                options.path == '/links/link-active/permissions') {
              lastPermissionsPayload = options.data as Map<String, dynamic>;
              return _jsonResponse(
                200,
                _linkJson(
                  linkId: 'link-active',
                  status: 'Active',
                  caregiverName: 'Active Caregiver',
                  caregiverEmail: 'active@example.com',
                  permissions: (lastPermissionsPayload!['permissions']
                          as List<dynamic>)
                      .cast<Map<String, dynamic>>(),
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

        await tester.ensureVisible(
          find.byKey(const Key('patient_caregivers_button')),
        );
        await tester.tap(find.byKey(const Key('patient_caregivers_button')));
        await tester.pumpAndSettle();

        expect(find.byType(CaregiversScreen), findsOneWidget);

        // Pending link shows Cancel ONLY (not Revoke or Manage Permissions).
        expect(
          find.byKey(const Key('caregiver_cancel_button_link-pending')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('caregiver_revoke_button_link-pending')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('caregiver_permissions_button_link-pending')),
          findsNothing,
        );

        // Active link shows Manage Permissions and Revoke ONLY (not Cancel).
        expect(
          find.byKey(const Key('caregiver_permissions_button_link-active')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('caregiver_revoke_button_link-active')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('caregiver_cancel_button_link-active')),
          findsNothing,
        );

        // Expired link shows no action buttons.
        expect(
          find.byKey(const Key('caregiver_cancel_button_link-expired')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('caregiver_revoke_button_link-expired')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('caregiver_permissions_button_link-expired')),
          findsNothing,
        );

        // Open permissions for Active link.
        await tester.ensureVisible(
          find.byKey(const Key('caregiver_permissions_button_link-active')),
        );
        await tester.tap(
          find.byKey(const Key('caregiver_permissions_button_link-active')),
        );
        await tester.pumpAndSettle();

        // Turn Edit ON for MyMedicines without tapping View first -> View turns ON too.
        final editSwitchFinder = find.byKey(
          const Key('permission_edit_switch_MyMedicines'),
        );
        await tester.ensureVisible(editSwitchFinder);
        await tester.tap(editSwitchFinder);
        await tester.pumpAndSettle();

        final viewSwitch = tester.widget<SwitchListTile>(
          find.byKey(const Key('permission_view_switch_MyMedicines')),
        );
        expect(viewSwitch.value, isTrue);

        await tester.ensureVisible(
          find.byKey(const Key('permissions_save_button')),
        );
        await tester.tap(find.byKey(const Key('permissions_save_button')));
        await tester.pumpAndSettle();

        expect(lastPermissionsPayload, isNotNull);
        final sentPermissions =
            (lastPermissionsPayload!['permissions'] as List<dynamic>)
                .cast<Map<String, dynamic>>();
        expect(
          sentPermissions.map((Map<String, dynamic> p) => p['section']),
          <String>[
            'MyMedicines',
            'Allergies',
            'Appointments',
            'HealthHistory',
            'EmergencyProfile',
            'PrescriptionImages',
          ],
        );
        final myMedicinesPerm = sentPermissions.firstWhere(
          (Map<String, dynamic> p) => p['section'] == 'MyMedicines',
        );
        expect(myMedicinesPerm['can_edit'], isTrue);
        expect(myMedicinesPerm['can_view'], isTrue);
        expect(find.text('Permissions saved.'), findsOneWidget);

        // Navigate back to Caregivers and cancel the Pending invitation.
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('caregiver_cancel_button_link-pending')),
        );
        await tester.tap(
          find.byKey(const Key('caregiver_cancel_button_link-pending')),
        );
        await tester.pumpAndSettle();

        expect(lastCancelledStatus, 'Cancelled');
        expect(find.text('Invitation cancelled.'), findsOneWidget);
        expect(
          find.byKey(const Key('caregiver_link_card_link-pending')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'handles POST /links 404 caregiver_not_found, 409 link_exists, 201 invite, and Revoke',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-1',
          initialRefreshToken: 'refresh-1',
        );
        final patientUser = _userJson(role: 'Patient');
        final links = <Map<String, dynamic>>[
          _linkJson(
            linkId: 'link-active',
            status: 'Active',
            caregiverName: 'Active Caregiver',
            caregiverEmail: 'active@example.com',
          ),
        ];
        String? lastStatusChange;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'access-live',
                'refresh_token': 'refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': patientUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, patientUser);
            }
            if (options.method == 'GET' && options.path == '/links') {
              return _jsonResponse(200, links);
            }
            if (options.method == 'POST' && options.path == '/links') {
              final body = options.data as Map<String, dynamic>;
              final email = body['caregiver_email'] as String;
              if (email == 'missing@example.com') {
                return _jsonResponse(404, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'caregiver_not_found',
                    'message': 'No caregiver account was found with this email.',
                  },
                });
              }
              if (email == 'active@example.com') {
                return _jsonResponse(409, <String, dynamic>{
                  'detail': <String, dynamic>{
                    'code': 'link_exists',
                    'message': 'This caregiver is already invited or linked.',
                  },
                });
              }
              return _jsonResponse(
                201,
                _linkJson(
                  linkId: 'link-new',
                  status: 'Pending',
                  caregiverName: 'New Caregiver',
                  caregiverEmail: email,
                ),
              );
            }
            if (options.method == 'PUT' && options.path == '/links/link-active') {
              final body = options.data as Map<String, dynamic>;
              lastStatusChange = body['status'] as String?;
              return _jsonResponse(
                200,
                _linkJson(
                  linkId: 'link-active',
                  status: lastStatusChange ?? 'Revoked',
                  caregiverName: 'Active Caregiver',
                  caregiverEmail: 'active@example.com',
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

        await tester.ensureVisible(
          find.byKey(const Key('patient_caregivers_button')),
        );
        await tester.tap(find.byKey(const Key('patient_caregivers_button')));
        await tester.pumpAndSettle();

        // 404 caregiver_not_found
        await tester.enterText(
          find.byKey(const Key('caregiver_invite_email_field')),
          'missing@example.com',
        );
        await tester.tap(find.byKey(const Key('caregiver_invite_submit_button')));
        await tester.pumpAndSettle();
        expect(
          find.text('No caregiver account was found with this email.'),
          findsOneWidget,
        );

        // 409 link_exists
        await tester.enterText(
          find.byKey(const Key('caregiver_invite_email_field')),
          'active@example.com',
        );
        await tester.tap(find.byKey(const Key('caregiver_invite_submit_button')));
        await tester.pumpAndSettle();
        expect(
          find.text('This caregiver is already invited or linked.'),
          findsOneWidget,
        );

        // 201 invite succeeds
        await tester.enterText(
          find.byKey(const Key('caregiver_invite_email_field')),
          'newcaregiver@example.com',
        );
        await tester.tap(find.byKey(const Key('caregiver_invite_submit_button')));
        await tester.pumpAndSettle();
        expect(find.text('Invitation sent.'), findsOneWidget);
        expect(
          find.byKey(const Key('caregiver_cancel_button_link-new')),
          findsOneWidget,
        );

        // Revoke active link
        await tester.ensureVisible(
          find.byKey(const Key('caregiver_revoke_button_link-active')),
        );
        await tester.tap(
          find.byKey(const Key('caregiver_revoke_button_link-active')),
        );
        await tester.pumpAndSettle();
        expect(lastStatusChange, 'Revoked');
        expect(find.text('Caregiver access revoked.'), findsOneWidget);
      },
    );

    testWidgets(
      'handles Caregiver Accept and Decline on invitations',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-1',
          initialRefreshToken: 'refresh-1',
        );
        final caregiverUser = _userJson(
          role: 'Caregiver',
          name: 'Tariq Mahmood',
          email: 'tariq@example.com',
        );
        String? lastStatusSent;

        final container = _createTestContainer(
          tokenStorage: tokenStorage,
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'access-live',
                'refresh_token': 'refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': caregiverUser,
              });
            }
            if (options.method == 'GET' && options.path == '/profile') {
              return _jsonResponse(200, caregiverUser);
            }
            if (options.method == 'GET' && options.path == '/links') {
              return _jsonResponse(200, <Map<String, dynamic>>[
                _linkJson(
                  linkId: 'inv-1',
                  status: 'Pending',
                  patientName: 'Amina Bibi',
                ),
              ]);
            }
            if (options.method == 'PUT' && options.path == '/links/inv-1') {
              final body = options.data as Map<String, dynamic>;
              lastStatusSent = body['status'] as String?;
              return _jsonResponse(
                200,
                _linkJson(
                  linkId: 'inv-1',
                  status: lastStatusSent ?? 'Active',
                  patientName: 'Amina Bibi',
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

        await tester.ensureVisible(
          find.byKey(const Key('caregiver_invitations_button')),
        );
        await tester.tap(
          find.byKey(const Key('caregiver_invitations_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('invitation_accept_button_inv-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('invitation_decline_button_inv-1')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('invitation_accept_button_inv-1')),
        );
        await tester.pumpAndSettle();

        expect(lastStatusSent, 'Active');
        expect(find.text('Invitation accepted.'), findsOneWidget);
        expect(
          find.byKey(const Key('invitation_accept_button_inv-1')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'paired caregiver-created patient phone does not see Caregivers button or screen',
      (WidgetTester tester) async {
        final tokenStorage = _InMemoryTokenStorage(
          initialAccessToken: 'access-1',
          initialRefreshToken: 'refresh-1',
        );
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
          handler: (RequestOptions options) async {
            if (options.path == '/sessions/refresh') {
              return _jsonResponse(200, <String, dynamic>{
                'access_token': 'access-live',
                'refresh_token': 'refresh-live',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': pairedUser,
              });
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

        expect(find.byType(PatientHomeScreen), findsOneWidget);
        expect(
          find.byKey(const Key('patient_caregivers_button')),
          findsNothing,
        );

        // Even direct navigation to /caregivers is blocked by router guard.
        container.read(routerProvider).go(AppRoutes.caregivers);
        await tester.pumpAndSettle();
        expect(find.byType(CaregiversScreen), findsNothing);
        expect(find.byType(PatientHomeScreen), findsOneWidget);
      },
    );
  });
}
