import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/core/storage/token_storage.dart';

class _RecordingTokenStorage implements TokenStorage {
  _RecordingTokenStorage({
    required this.events,
    String? initialAccessToken,
    String? initialRefreshToken,
  })  : _accessToken = initialAccessToken,
        _refreshToken = initialRefreshToken;

  final List<String> events;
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
    events.add('storage:saveTokens:started');
    // Simulate async secure-storage I/O to prove queued retries await completion.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    _refreshToken = refreshToken;
    _accessToken = accessToken;
    events.add('storage:saveTokens($accessToken,$refreshToken):completed');
  }

  @override
  Future<void> clearTokens() async {
    events.add('storage:clearTokens');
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

void main() {
  group('AppConfig.resolveApiBaseUrl', () {
    test('uses Android emulator default on Android and loopback elsewhere', () {
      expect(
        AppConfig.resolveApiBaseUrl(platform: TargetPlatform.android),
        'http://10.0.2.2:8000',
      );
      expect(
        AppConfig.resolveApiBaseUrl(platform: TargetPlatform.iOS),
        'http://127.0.0.1:8000',
      );
      expect(
        AppConfig.resolveApiBaseUrl(platform: TargetPlatform.windows),
        'http://127.0.0.1:8000',
      );
    });
  });

  group('AuthRefreshInterceptor', () {
    test(
      'saves new refresh_token and access_token BEFORE retrying any queued request',
      () async {
        final events = <String>[];
        final storage = _RecordingTokenStorage(
          events: events,
          initialAccessToken: 'access-old',
          initialRefreshToken: 'refresh-old',
        );

        var refreshCalls = 0;
        var sessionExpiredCount = 0;

        final adapter = _FakeHttpClientAdapter((RequestOptions options) async {
          final authHeader = options.headers['Authorization'] as String?;
          events.add('http:${options.method} ${options.path}:$authHeader');

          if (options.path == '/sessions/refresh') {
            refreshCalls++;
            expect(options.headers.containsKey('Authorization'), isFalse);
            expect(options.data, <String, dynamic>{
              'refresh_token': 'refresh-old',
            });
            // Yield slightly so concurrent 401s are guaranteed to queue behind refresh.
            await Future<void>.delayed(const Duration(milliseconds: 10));
            return _jsonResponse(200, <String, dynamic>{
              'access_token': 'access-new',
              'refresh_token': 'refresh-new',
              'token_type': 'bearer',
              'expires_in': 3600,
            });
          }

          if (authHeader == 'Bearer access-old') {
            return _jsonResponse(401, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'invalid_token',
                'message': 'Token expired.',
              },
            });
          }

          if (authHeader == 'Bearer access-new') {
            return _jsonResponse(200, <String, dynamic>{
              'path': options.path,
              'ok': true,
            });
          }

          return _jsonResponse(401, <String, dynamic>{
            'detail': <String, dynamic>{
              'code': 'not_authenticated',
              'message': 'Missing token.',
            },
          });
        });

        final dio = createDioClient(
          config: const AppConfig(apiBaseUrl: 'http://127.0.0.1:8000'),
          tokenStorage: storage,
          onSessionExpired: () => sessionExpiredCount++,
          httpClientAdapter: adapter,
        );

        final responses = await Future.wait<Response<dynamic>>(<Future<Response<dynamic>>>[
          dio.get<dynamic>('/profile'),
          dio.get<dynamic>('/doses'),
        ]);

        expect(responses[0].statusCode, 200);
        expect(responses[1].statusCode, 200);
        expect(refreshCalls, 1);
        expect(sessionExpiredCount, 0);
        expect(await storage.readAccessToken(), 'access-new');
        expect(await storage.readRefreshToken(), 'refresh-new');

        final saveCompletedIndex = events.indexOf(
          'storage:saveTokens(access-new,refresh-new):completed',
        );
        final profileRetryIndex = events.indexOf(
          'http:GET /profile:Bearer access-new',
        );
        final dosesRetryIndex = events.indexOf(
          'http:GET /doses:Bearer access-new',
        );

        expect(saveCompletedIndex, isNonNegative);
        expect(profileRetryIndex, greaterThan(saveCompletedIndex));
        expect(dosesRetryIndex, greaterThan(saveCompletedIndex));
      },
    );

    test(
      'clears tokens and triggers session expired when refresh returns 401 invalid_token',
      () async {
        final events = <String>[];
        final storage = _RecordingTokenStorage(
          events: events,
          initialAccessToken: 'access-old',
          initialRefreshToken: 'refresh-revoked',
        );

        var sessionExpiredCount = 0;

        final adapter = _FakeHttpClientAdapter((RequestOptions options) async {
          if (options.path == '/sessions/refresh') {
            return _jsonResponse(401, <String, dynamic>{
              'detail': <String, dynamic>{
                'code': 'invalid_token',
                'message': 'Refresh token has expired or been revoked.',
              },
            });
          }
          return _jsonResponse(401, <String, dynamic>{
            'detail': <String, dynamic>{
              'code': 'invalid_token',
              'message': 'Access token expired.',
            },
          });
        });

        final dio = createDioClient(
          config: const AppConfig(apiBaseUrl: 'http://127.0.0.1:8000'),
          tokenStorage: storage,
          onSessionExpired: () => sessionExpiredCount++,
          httpClientAdapter: adapter,
        );

        await expectLater(
          dio.get<dynamic>('/profile'),
          throwsA(isA<DioException>()),
        );

        expect(sessionExpiredCount, 1);
        expect(await storage.readAccessToken(), isNull);
        expect(await storage.readRefreshToken(), isNull);
        expect(events, contains('storage:clearTokens'));
      },
    );

    test(
      'does not attempt refresh on POST /sessions 401 invalid_credentials',
      () async {
        final events = <String>[];
        final storage = _RecordingTokenStorage(
          events: events,
          initialAccessToken: 'existing-access',
          initialRefreshToken: 'existing-refresh',
        );

        var refreshCalls = 0;
        var sessionExpiredCount = 0;

        final adapter = _FakeHttpClientAdapter((RequestOptions options) async {
          if (options.path == '/sessions/refresh') {
            refreshCalls++;
          }
          expect(options.headers.containsKey('Authorization'), isFalse);
          return _jsonResponse(401, <String, dynamic>{
            'detail': <String, dynamic>{
              'code': 'invalid_credentials',
              'message': 'Email or password is incorrect.',
            },
          });
        });

        final dio = createDioClient(
          config: const AppConfig(apiBaseUrl: 'http://127.0.0.1:8000'),
          tokenStorage: storage,
          onSessionExpired: () => sessionExpiredCount++,
          httpClientAdapter: adapter,
        );

        await expectLater(
          dio.post<dynamic>(
            '/sessions',
            data: <String, dynamic>{
              'email': 'patient@example.com',
              'password': 'wrongpassword',
            },
          ),
          throwsA(isA<DioException>()),
        );

        expect(refreshCalls, 0);
        expect(sessionExpiredCount, 0);
        expect(await storage.readAccessToken(), 'existing-access');
        expect(await storage.readRefreshToken(), 'existing-refresh');
      },
    );
  });

  group('ApiError', () {
    test('parses standard detail code, message, and validation fields', () {
      final requestOptions = RequestOptions(path: '/accounts');
      final dioException = DioException(
        requestOptions: requestOptions,
        type: DioExceptionType.badResponse,
        response: Response<Map<String, dynamic>>(
          requestOptions: requestOptions,
          statusCode: 422,
          data: <String, dynamic>{
            'detail': <String, dynamic>{
              'code': 'validation_error',
              'message': 'Some details are not valid.',
              'fields': <Map<String, dynamic>>[
                <String, dynamic>{
                  'field': 'password',
                  'message': 'Password must have at least 8 characters',
                },
              ],
            },
          },
        ),
      );

      final parsed = ApiError.fromDioException(dioException);
      expect(parsed.statusCode, 422);
      expect(parsed.code, 'validation_error');
      expect(parsed.message, 'Some details are not valid.');
      expect(parsed.fields, hasLength(1));
      expect(parsed.fields.first.field, 'password');
    });
  });
}
