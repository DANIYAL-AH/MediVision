import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/theme/display_settings.dart';

/// Local persistence for non-sensitive accessibility & timezone settings
/// (`text_size`, `high_contrast`, `timezone`).
///
/// Tokens are never stored here; tokens remain strictly in `TokenStorage`.
abstract interface class DisplaySettingsStorage {
  Future<DisplaySettings?> read();

  Future<void> save(DisplaySettings settings);

  Future<bool> readIsPaired();

  Future<void> saveIsPaired(bool isPaired);

  Future<void> clear();
}

/// JSON-file backed [DisplaySettingsStorage] in the app's private support dir.
class FileDisplaySettingsStorage implements DisplaySettingsStorage {
  static const String _fileName = 'elderly_display_settings.json';

  Future<File?> _resolveFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}${Platform.pathSeparator}$_fileName');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _readJsonMap() async {
    try {
      final file = await _resolveFile();
      if (file == null || !await file.exists()) {
        return null;
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _writeJsonMap(Map<String, dynamic> payload) async {
    try {
      final file = await _resolveFile();
      if (file == null) {
        return;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(payload), flush: true);
    } on MissingPluginException {
      // Ignored in tests without platform channels.
    } on PlatformException {
      // Ignored if platform directory is unavailable.
    } on FileSystemException {
      // Best-effort local cache; remote copy still persists in backend.
    }
  }

  @override
  Future<DisplaySettings?> read() async {
    final decoded = await _readJsonMap();
    if (decoded == null) {
      return null;
    }
    final textSize =
        (decoded['text_size'] as num?)?.toInt() ?? AppConfig.minTextSizePercent;
    final highContrast = (decoded['high_contrast'] as bool?) ?? false;
    final timezone =
        (decoded['timezone'] as String?) ?? AppConfig.defaultTimezone;

    return DisplaySettings(
      textSize: textSize.clamp(
        AppConfig.minTextSizePercent,
        AppConfig.maxTextSizePercent,
      ),
      highContrast: highContrast,
      timezone: timezone.isNotEmpty ? timezone : AppConfig.defaultTimezone,
    );
  }

  @override
  Future<void> save(DisplaySettings settings) async {
    final existing = await _readJsonMap() ?? <String, dynamic>{};
    await _writeJsonMap(<String, dynamic>{
      ...existing,
      'text_size': settings.textSize.clamp(
        AppConfig.minTextSizePercent,
        AppConfig.maxTextSizePercent,
      ),
      'high_contrast': settings.highContrast,
      'timezone': settings.timezone,
    });
  }

  @override
  Future<bool> readIsPaired() async {
    final decoded = await _readJsonMap();
    return (decoded?['is_paired'] as bool?) ?? false;
  }

  @override
  Future<void> saveIsPaired(bool isPaired) async {
    final existing = await _readJsonMap() ?? <String, dynamic>{};
    await _writeJsonMap(<String, dynamic>{
      ...existing,
      'is_paired': isPaired,
    });
  }

  @override
  Future<void> clear() async {
    try {
      final file = await _resolveFile();
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } on MissingPluginException {
      // Ignored in tests.
    } on PlatformException {
      // Ignored if unavailable.
    } on FileSystemException {
      // Ignored.
    }
  }
}

final displaySettingsStorageProvider = Provider<DisplaySettingsStorage>((ref) {
  return FileDisplaySettingsStorage();
});
