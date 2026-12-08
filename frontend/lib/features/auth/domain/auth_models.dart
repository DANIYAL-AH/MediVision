import 'package:flutter/foundation.dart';

/// Account roles defined by the backend (`Patient` or `Caregiver`).
enum UserRole {
  patient('Patient', 'Patient'),
  caregiver('Caregiver', 'Caregiver');

  const UserRole(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static UserRole fromApi(String? value) {
    for (final role in UserRole.values) {
      if (role.apiValue == value) {
        return role;
      }
    }
    throw FormatException('Unknown user role: $value');
  }
}

/// Feature flags configurable for caregiver-created patient profiles (`D-06`).
enum AppFeature {
  personalHealthWallet('PersonalHealthWallet', 'Personal Health Wallet'),
  medicineReminders('MedicineReminders', 'Medicine Reminders'),
  faceRecognition('FaceRecognition', 'Face Recognition');

  const AppFeature(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static AppFeature fromApi(String? value) {
    for (final feature in AppFeature.values) {
      if (feature.apiValue == value) {
        return feature;
      }
    }
    throw FormatException('Unknown feature: $value');
  }
}

/// Authenticated user payload matching backend `UserOut`.
@immutable
class AuthUser {
  const AuthUser({
    required this.accountId,
    required this.name,
    required this.email,
    required this.role,
    required this.textSize,
    required this.highContrast,
    required this.dateOfBirth,
    required this.timezone,
    this.features,
  });

  final String accountId;
  final String name;
  final String? email;
  final UserRole role;
  final int textSize;
  final bool highContrast;
  final String? dateOfBirth;
  final String timezone;
  final Map<String, bool>? features;

  /// Only patient-managed accounts (`Patient` with email/password and no
  /// caregiver-created `features` map) may edit their own profile (`PUT /profile`).
  bool get canEditOwnProfile =>
      role == UserRole.patient &&
      features == null &&
      email != null &&
      email!.isNotEmpty;

  bool get isCaregiverCreatedPairedPhone =>
      role == UserRole.patient && !canEditOwnProfile;

  bool get canDeleteAccount => !isCaregiverCreatedPairedPhone;

  bool get canInviteCaregivers => canEditOwnProfile;

  bool isFeatureEnabled(AppFeature feature) {
    if (!isCaregiverCreatedPairedPhone) {
      return true;
    }
    return features?[feature.apiValue] ?? false;
  }

  AuthUser copyWith({
    Map<String, bool>? features,
  }) {
    return AuthUser(
      accountId: accountId,
      name: name,
      email: email,
      role: role,
      textSize: textSize,
      highContrast: highContrast,
      dateOfBirth: dateOfBirth,
      timezone: timezone,
      features: features ?? this.features,
    );
  }

  factory AuthUser.fromJson(Map<String, dynamic> json) {
    final rawFeatures = json['features'];
    Map<String, bool>? parsedFeatures;
    if (rawFeatures is Map<String, dynamic>) {
      parsedFeatures = <String, bool>{
        for (final entry in rawFeatures.entries)
          if (entry.value is bool) entry.key: entry.value as bool,
      };
    }

    return AuthUser(
      accountId: (json['account_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      email: json['email'] as String?,
      role: UserRole.fromApi(json['role'] as String?),
      textSize: (json['text_size'] as num?)?.toInt() ?? 100,
      highContrast: (json['high_contrast'] as bool?) ?? false,
      dateOfBirth: json['date_of_birth'] as String?,
      timezone: (json['timezone'] as String?) ?? 'Asia/Karachi',
      features: parsedFeatures,
    );
  }
}

/// Token bundle returned by `POST /sessions` and `POST /sessions/refresh` (`TokenOut`).
@immutable
class TokenResponse {
  const TokenResponse({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    required this.user,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;
  final AuthUser user;

  factory TokenResponse.fromJson(Map<String, dynamic> json) {
    final rawUser = json['user'];
    if (rawUser is! Map<String, dynamic>) {
      throw const FormatException('Missing user payload in TokenOut.');
    }

    var parsedUser = AuthUser.fromJson(rawUser);
    final topLevelFeatures = json['features'];
    if (parsedUser.features == null &&
        topLevelFeatures is Map<String, dynamic>) {
      parsedUser = parsedUser.copyWith(
        features: <String, bool>{
          for (final entry in topLevelFeatures.entries)
            if (entry.value is bool) entry.key: entry.value as bool,
        },
      );
    }

    return TokenResponse(
      accessToken: (json['access_token'] as String?) ?? '',
      refreshToken: (json['refresh_token'] as String?) ?? '',
      expiresIn: (json['expires_in'] as num?)?.toInt() ?? 3600,
      user: parsedUser,
    );
  }
}
