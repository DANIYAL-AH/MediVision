import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/config/app_config.dart';

/// User display preferences matching the backend `text_size` (100..200%),
/// `high_contrast`, and `timezone` (`Asia/Karachi` default).
@immutable
class DisplaySettings {
  const DisplaySettings({
    this.textSize = AppConfig.minTextSizePercent,
    this.highContrast = false,
    this.timezone = AppConfig.defaultTimezone,
  });

  final int textSize;
  final bool highContrast;
  final String timezone;

  /// Linear text scale factor derived from [textSize] percent (`1.0` to `2.0`).
  double get textScaleFactor =>
      textSize.clamp(
        AppConfig.minTextSizePercent,
        AppConfig.maxTextSizePercent,
      ) /
      100.0;

  DisplaySettings copyWith({
    int? textSize,
    bool? highContrast,
    String? timezone,
  }) {
    return DisplaySettings(
      textSize: (textSize ?? this.textSize).clamp(
        AppConfig.minTextSizePercent,
        AppConfig.maxTextSizePercent,
      ),
      highContrast: highContrast ?? this.highContrast,
      timezone: timezone ?? this.timezone,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is DisplaySettings &&
            other.textSize == textSize &&
            other.highContrast == highContrast &&
            other.timezone == timezone;
  }

  @override
  int get hashCode => Object.hash(textSize, highContrast, timezone);
}

class DisplaySettingsNotifier extends Notifier<DisplaySettings> {
  @override
  DisplaySettings build() => const DisplaySettings();

  void setTextSize(int percent) {
    state = state.copyWith(textSize: percent);
  }

  void setHighContrast(bool enabled) {
    state = state.copyWith(highContrast: enabled);
  }

  void applyRemote({
    required int textSize,
    required bool highContrast,
    String? timezone,
  }) {
    state = DisplaySettings(
      textSize: textSize.clamp(
        AppConfig.minTextSizePercent,
        AppConfig.maxTextSizePercent,
      ),
      highContrast: highContrast,
      timezone: (timezone != null && timezone.isNotEmpty)
          ? timezone
          : state.timezone,
    );
  }
}

final displaySettingsProvider =
    NotifierProvider<DisplaySettingsNotifier, DisplaySettings>(
  DisplaySettingsNotifier.new,
);
