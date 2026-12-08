import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const String _envApiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// Application-wide runtime configuration.
@immutable
class AppConfig {
  const AppConfig({
    required this.apiBaseUrl,
  });

  /// Visible application title shown to the user.
  static const String appTitle = 'Elderly';

  /// Default IANA timezone when no user preference is loaded yet.
  static const String defaultTimezone = 'Asia/Karachi';

  /// Inclusive bounds for [text_size] percent (`DECISIONS.md` D-08).
  static const int minTextSizePercent = 100;
  static const int maxTextSizePercent = 200;

  /// Base URL of the frozen FastAPI backend.
  final String apiBaseUrl;

  /// Resolves the backend base URL from `--dart-define=API_BASE_URL=...`,
  /// falling back to the platform local default.
  static String resolveApiBaseUrl({TargetPlatform? platform}) {
    if (_envApiBaseUrl.isNotEmpty) {
      return _envApiBaseUrl;
    }
    final target = platform ?? defaultTargetPlatform;
    if (target == TargetPlatform.android) {
      return 'http://10.0.2.2:8000';
    }
    return 'http://127.0.0.1:8000';
  }
}

final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig(apiBaseUrl: AppConfig.resolveApiBaseUrl());
});
