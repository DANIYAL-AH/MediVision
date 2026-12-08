import 'package:flutter/material.dart';

/// Accessible themes for Elderly (`DESIGN_DOCUMENT.txt` §4.7).
///
/// Both themes guarantee at least 4.5:1 text contrast and large touch targets
/// (`>= 48x48` dp) and are designed to remain legible at `200%` text scale.
abstract final class ElderlyTheme {
  static const Color _normalPrimary = Color(0xFF0B5CAD);
  static const Color _normalBackground = Color(0xFFF8FAFC);
  static const Color _normalSurface = Color(0xFFFFFFFF);
  static const Color _normalInk = Color(0xFF111827);
  static const Color _normalMutedInk = Color(0xFF374151);
  static const Color _normalBorder = Color(0xFFCBD5E1);
  static const Color _normalError = Color(0xFFB91C1C);

  static const Color _hcPrimary = Color(0xFF000000);
  static const Color _hcSecondary = Color(0xFF002B7A);
  static const Color _hcSurface = Color(0xFFFFFFFF);
  static const Color _hcInk = Color(0xFF000000);
  static const Color _hcError = Color(0xFF990000);

  /// Standard high-legibility light theme (>= 4.5:1 contrast).
  static ThemeData normal() {
    const colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: _normalPrimary,
      onPrimary: Colors.white,
      secondary: Color(0xFF0F766E),
      onSecondary: Colors.white,
      tertiary: Color(0xFF9A3412),
      onTertiary: Colors.white,
      error: _normalError,
      onError: Colors.white,
      surface: _normalSurface,
      onSurface: _normalInk,
      outline: _normalBorder,
    );

    return _buildTheme(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: _normalBackground,
      mutedInk: _normalMutedInk,
      borderWidth: 1.0,
      borderColor: _normalBorder,
    );
  }

  /// High-contrast theme with maximum foreground/background separation and
  /// bold 2px outlines for low-vision accessibility.
  static ThemeData highContrast() {
    const colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: _hcPrimary,
      onPrimary: Colors.white,
      secondary: _hcSecondary,
      onSecondary: Colors.white,
      tertiary: _hcPrimary,
      onTertiary: Colors.white,
      error: _hcError,
      onError: Colors.white,
      surface: _hcSurface,
      onSurface: _hcInk,
      outline: _hcInk,
    );

    return _buildTheme(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: _hcSurface,
      mutedInk: _hcInk,
      borderWidth: 2.0,
      borderColor: _hcInk,
    );
  }

  static ThemeData _buildTheme({
    required ColorScheme colorScheme,
    required Color scaffoldBackgroundColor,
    required Color mutedInk,
    required double borderWidth,
    required Color borderColor,
  }) {
    final baseTextTheme = ThemeData.light().textTheme.apply(
          bodyColor: colorScheme.onSurface,
          displayColor: colorScheme.onSurface,
        );

    final textTheme = baseTextTheme.copyWith(
      headlineSmall: baseTextTheme.headlineSmall?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: colorScheme.onSurface,
      ),
      titleLarge: baseTextTheme.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: colorScheme.onSurface,
      ),
      titleMedium: baseTextTheme.titleMedium?.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: colorScheme.onSurface,
      ),
      bodyLarge: baseTextTheme.bodyLarge?.copyWith(
        fontSize: 16,
        height: 1.45,
        color: colorScheme.onSurface,
      ),
      bodyMedium: baseTextTheme.bodyMedium?.copyWith(
        fontSize: 15,
        height: 1.4,
        color: mutedInk,
      ),
      labelLarge: baseTextTheme.labelLarge?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
    );

    final roundedShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: borderColor, width: borderWidth),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBackgroundColor,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        shape: Border(
          bottom: BorderSide(color: borderColor, width: borderWidth),
        ),
      ),
      cardTheme: CardThemeData(
        color: colorScheme.surface,
        elevation: 0,
        shape: roundedShape,
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          side: BorderSide(color: borderColor, width: borderWidth),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor, width: borderWidth),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor, width: borderWidth),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.primary, width: 2.5),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: borderColor,
        thickness: borderWidth,
      ),
    );
  }
}
