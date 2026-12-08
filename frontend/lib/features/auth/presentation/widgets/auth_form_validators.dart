import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';

/// Shared form validators and backend `422 validation_error` field mapping.
abstract final class AuthFormValidators {
  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final RegExp _sixDigitCodePattern = RegExp(r'^\d{6}$');

  static String? validateName(String? value, {String? serverError}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Please enter your full name.';
    }
    if (trimmed.length > 120) {
      return 'Name must be 120 characters or fewer.';
    }
    return serverError;
  }

  static String? validateEmail(String? value, {String? serverError}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Please enter your email address.';
    }
    if (!_emailPattern.hasMatch(trimmed)) {
      return 'Please enter a valid email address.';
    }
    return serverError;
  }

  static String? validatePasswordPolicy(String? value, {String? serverError}) {
    final text = value ?? '';
    if (text.length < 8) {
      return 'Password must have at least 8 characters.';
    }
    if (text.length > 128) {
      return 'Password must be 128 characters or fewer.';
    }
    return serverError;
  }

  static String? validatePasswordRequired(String? value, {String? serverError}) {
    final text = value ?? '';
    if (text.isEmpty) {
      return 'Please enter your password.';
    }
    return serverError;
  }

  static String? validateResetCode(String? value, {String? serverError}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Please enter the 6-digit reset code.';
    }
    if (!_sixDigitCodePattern.hasMatch(trimmed)) {
      return 'The reset code must be 6 digits.';
    }
    return serverError;
  }

  /// Maps `ApiError.fields` into a field-name -> readable-message lookup.
  static Map<String, String> extractFieldErrors(ApiError error) {
    final map = <String, String>{};
    for (final item in error.fields) {
      if (item.field.isEmpty || item.message.isEmpty) {
        continue;
      }
      map[item.field] = cleanValidationMessage(item.message);
    }
    return map;
  }
}
