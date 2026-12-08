import 'dart:async';

import 'package:dio/dio.dart';

import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/core/storage/token_storage.dart';

/// Invoked when refresh fails with `401 invalid_token` (or missing refresh token)
/// after local tokens have been cleared.
typedef SessionExpiredCallback = void Function();

/// Attaches the Bearer `access_token` to protected requests and performs
/// single-flight token rotation via `POST /sessions/refresh`.
///
/// Critical ordering guarantee (`docs/FLUTTER_HANDOFF.md` §3):
/// On a successful refresh, the new `refresh_token` and `access_token` are
/// persisted to [TokenStorage] BEFORE the single-flight lock resolves and
/// BEFORE any queued or failed request is retried.
class AuthRefreshInterceptor extends Interceptor {
  AuthRefreshInterceptor({
    required TokenStorage tokenStorage,
    required Dio refreshDio,
    required Dio retryDio,
    required SessionExpiredCallback onSessionExpired,
  })  : _tokenStorage = tokenStorage,
        _refreshDio = refreshDio,
        _retryDio = retryDio,
        _onSessionExpired = onSessionExpired;

  static const String _retriedExtraKey = '_elderly_retried';

  final TokenStorage _tokenStorage;
  final Dio _refreshDio;
  final Dio _retryDio;
  final SessionExpiredCallback _onSessionExpired;

  Future<String?>? _refreshInFlight;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (_isRefreshRequest(options)) {
      options.headers.remove('Authorization');
      handler.next(options);
      return;
    }

    if (_isPublicAuthRoute(options)) {
      options.headers.remove('Authorization');
      handler.next(options);
      return;
    }

    if (options.extra[_retriedExtraKey] == true) {
      handler.next(options);
      return;
    }

    final inFlight = _refreshInFlight;
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {
        // Proceed to read storage; if refresh failed, request will fail cleanly.
      }
    }

    final accessToken = await _tokenStorage.readAccessToken();
    if (accessToken != null && accessToken.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $accessToken';
    }

    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (!_shouldAttemptRefresh(err)) {
      handler.next(err);
      return;
    }

    final failedAuthHeader = err.requestOptions.headers['Authorization'] as String?;

    String? newAccessToken;
    try {
      newAccessToken = await _singleFlightRefresh(failedAuthHeader);
    } catch (_) {
      handler.next(err);
      return;
    }

    if (newAccessToken == null || newAccessToken.isEmpty) {
      handler.next(err);
      return;
    }

    final retryOptions = err.requestOptions;
    retryOptions.headers['Authorization'] = 'Bearer $newAccessToken';
    retryOptions.extra[_retriedExtraKey] = true;

    try {
      final response = await _retryDio.fetch<dynamic>(retryOptions);
      handler.resolve(response);
    } on DioException catch (retryError) {
      handler.next(retryError);
    }
  }

  Future<String?> _singleFlightRefresh(String? failedAuthHeader) {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing;
    }

    final completer = Completer<String?>();
    _refreshInFlight = completer.future;

    unawaited(_runRefresh(completer, failedAuthHeader));
    return completer.future;
  }

  Future<void> _runRefresh(
    Completer<String?> completer,
    String? failedAuthHeader,
  ) async {
    try {
      final storedAccessToken = await _tokenStorage.readAccessToken();
      if (storedAccessToken != null &&
          storedAccessToken.isNotEmpty &&
          'Bearer $storedAccessToken' != failedAuthHeader) {
        completer.complete(storedAccessToken);
        return;
      }

      final refreshedAccessToken = await _executeRefresh();
      completer.complete(refreshedAccessToken);
    } catch (error, stackTrace) {
      completer.completeError(error, stackTrace);
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<String?> _executeRefresh() async {
    final refreshToken = await _tokenStorage.readRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      await _expireSession();
      return null;
    }

    try {
      final refreshHeaders = <String, dynamic>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      };

      final response = await _refreshDio.post<Map<String, dynamic>>(
        '/sessions/refresh',
        data: <String, dynamic>{'refresh_token': refreshToken},
        options: Options(headers: refreshHeaders),
      );

      final data = response.data;
      final newAccessToken = data?['access_token'] as String?;
      final newRefreshToken = data?['refresh_token'] as String?;

      if (newAccessToken == null ||
          newAccessToken.isEmpty ||
          newRefreshToken == null ||
          newRefreshToken.isEmpty) {
        await _expireSession();
        return null;
      }

      // Save the new refresh_token and access_token BEFORE returning so no
      // queued or retried request can run with stale credentials.
      await _tokenStorage.saveTokens(
        accessToken: newAccessToken,
        refreshToken: newRefreshToken,
      );

      return newAccessToken;
    } on DioException catch (refreshError) {
      final statusCode = refreshError.response?.statusCode;
      final apiError = ApiError.fromDioException(refreshError);
      if (statusCode == 401 &&
          (apiError.code == 'invalid_token' ||
              apiError.code == 'not_authenticated' ||
              apiError.code == 'error')) {
        await _expireSession();
        return null;
      }
      return null;
    }
  }

  Future<void> _expireSession() async {
    await _tokenStorage.clearTokens();
    _onSessionExpired();
  }

  bool _shouldAttemptRefresh(DioException err) {
    if (err.response?.statusCode != 401) {
      return false;
    }
    if (err.requestOptions.extra[_retriedExtraKey] == true) {
      return false;
    }
    if (_isRefreshRequest(err.requestOptions) ||
        _isPublicAuthRoute(err.requestOptions)) {
      return false;
    }
    final apiError = ApiError.fromDioException(err);
    if (apiError.code == 'invalid_credentials') {
      return false;
    }
    return true;
  }

  static bool _isRefreshRequest(RequestOptions options) {
    return _normalizedPath(options.path) == '/sessions/refresh';
  }

  static bool _isPublicAuthRoute(RequestOptions options) {
    final path = _normalizedPath(options.path);
    final method = options.method.toUpperCase();
    if (path == '/accounts' && method == 'POST') return true;
    if (path == '/sessions' && method == 'POST') return true;
    if (path == '/password-resets' && (method == 'POST' || method == 'PUT')) {
      return true;
    }
    if (path == '/pairings' && method == 'POST') return true;
    if (path == '/health' && method == 'GET') return true;
    return false;
  }

  static String _normalizedPath(String path) {
    final qIndex = path.indexOf('?');
    final clean = qIndex >= 0 ? path.substring(0, qIndex) : path;
    return clean.startsWith('/') ? clean : '/$clean';
  }
}
