import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/auth_refresh_interceptor.dart';
import 'package:medi_vision/core/storage/token_storage.dart';

/// Notifies listeners (such as [GoRouter]) when a refresh failure (`401 invalid_token`)
/// clears tokens and requires returning to sign-in.
class SessionExpirationListenable extends ChangeNotifier {
  int _expiredEpoch = 0;

  int get expiredEpoch => _expiredEpoch;

  void markExpired() {
    _expiredEpoch++;
    notifyListeners();
  }
}

final sessionExpirationProvider = Provider<SessionExpirationListenable>((ref) {
  final listenable = SessionExpirationListenable();
  ref.onDispose(listenable.dispose);
  return listenable;
});

/// Builds the configured [Dio] HTTP client with single-flight token refresh.
Dio createDioClient({
  required AppConfig config,
  required TokenStorage tokenStorage,
  required SessionExpiredCallback onSessionExpired,
  HttpClientAdapter? httpClientAdapter,
}) {
  final baseOptions = BaseOptions(
    baseUrl: config.apiBaseUrl,
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 30),
    headers: <String, dynamic>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    },
  );

  final dio = Dio(baseOptions);
  final refreshDio = Dio(baseOptions);

  if (httpClientAdapter != null) {
    dio.httpClientAdapter = httpClientAdapter;
    refreshDio.httpClientAdapter = httpClientAdapter;
  }

  dio.interceptors.add(
    AuthRefreshInterceptor(
      tokenStorage: tokenStorage,
      refreshDio: refreshDio,
      retryDio: dio,
      onSessionExpired: onSessionExpired,
    ),
  );

  return dio;
}

final dioProvider = Provider<Dio>((ref) {
  final config = ref.watch(appConfigProvider);
  final tokenStorage = ref.watch(tokenStorageProvider);
  final sessionExpiration = ref.watch(sessionExpirationProvider);

  return createDioClient(
    config: config,
    tokenStorage: tokenStorage,
    onSessionExpired: sessionExpiration.markExpired,
  );
});
