import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';

/// Repository for UC-01 authentication and account endpoints.
class AuthRepository {
  AuthRepository(this._dio);

  final Dio _dio;

  /// `POST /accounts` — creates a Patient or Caregiver account.
  Future<AuthUser> register({
    required UserRole role,
    required String name,
    required String email,
    required String password,
  }) async {
    return _guard(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/accounts',
        data: <String, dynamic>{
          'role': role.apiValue,
          'name': name.trim(),
          'email': email.trim(),
          'password': password,
        },
      );
      return AuthUser.fromJson(_requireJsonMap(response.data));
    });
  }

  /// `POST /sessions` — signs in with email and password.
  Future<TokenResponse> signIn({
    required String email,
    required String password,
  }) async {
    return _guard(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/sessions',
        data: <String, dynamic>{
          'email': email.trim(),
          'password': password,
        },
      );
      return TokenResponse.fromJson(_requireJsonMap(response.data));
    });
  }

  /// `POST /sessions/refresh` — exchanges a refresh token for rotated tokens and user profile.
  Future<TokenResponse> refreshSession({
    required String refreshToken,
  }) async {
    return _guard(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/sessions/refresh',
        data: <String, dynamic>{
          'refresh_token': refreshToken,
        },
      );
      return TokenResponse.fromJson(_requireJsonMap(response.data));
    });
  }

  /// `POST /pairings` — public passwordless pairing for a caregiver-created phone.
  Future<TokenResponse> pairPhone({
    required String code,
  }) async {
    return _guard(() async {
      final normalized = code
          .trim()
          .toUpperCase()
          .replaceAll('-', '')
          .replaceAll(' ', '');
      final response = await _dio.post<Map<String, dynamic>>(
        '/pairings',
        data: <String, dynamic>{
          'code': normalized,
        },
      );
      return TokenResponse.fromJson(_requireJsonMap(response.data));
    });
  }

  /// `DELETE /sessions` — revokes the active session on the backend.
  Future<void> signOut() async {
    await _guard<void>(() async {
      await _dio.delete<void>('/sessions');
    });
  }

  /// `POST /password-resets` — requests a 6-digit password reset code by email.
  Future<void> requestPasswordReset({
    required String email,
  }) async {
    await _guard<void>(() async {
      await _dio.post<Map<String, dynamic>>(
        '/password-resets',
        data: <String, dynamic>{
          'email': email.trim(),
        },
      );
    });
  }

  /// `PUT /password-resets` — verifies the 6-digit code and sets a new password.
  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    await _guard<void>(() async {
      await _dio.put<Map<String, dynamic>>(
        '/password-resets',
        data: <String, dynamic>{
          'email': email.trim(),
          'code': code.trim(),
          'new_password': newPassword,
        },
      );
    });
  }

  /// `GET /profile` — fetches live user profile, display settings, and features.
  Future<AuthUser> getProfile() async {
    return _guard(() async {
      final response = await _dio.get<Map<String, dynamic>>('/profile');
      return AuthUser.fromJson(_requireJsonMap(response.data));
    });
  }

  /// `PUT /profile` — updates a patient-managed patient's profile.
  Future<AuthUser> updateProfile({
    String? name,
    String? dateOfBirth,
    String? timezone,
  }) async {
    return _guard(() async {
      final payload = <String, dynamic>{};
      if (name != null) {
        payload['name'] = name.trim();
      }
      if (dateOfBirth != null) {
        payload['date_of_birth'] = dateOfBirth;
      }
      if (timezone != null) {
        payload['timezone'] = timezone.trim();
      }

      final response = await _dio.put<Map<String, dynamic>>(
        '/profile',
        data: payload,
      );
      return AuthUser.fromJson(_requireJsonMap(response.data));
    });
  }

  /// `PUT /display-settings` — saves accessibility display settings on the backend.
  Future<AuthUser> updateDisplaySettings({
    required int textSize,
    required bool highContrast,
  }) async {
    return _guard(() async {
      final response = await _dio.put<Map<String, dynamic>>(
        '/display-settings',
        data: <String, dynamic>{
          'text_size': textSize,
          'high_contrast': highContrast,
        },
      );
      return AuthUser.fromJson(_requireJsonMap(response.data));
    });
  }

  Map<String, dynamic> _requireJsonMap(Map<String, dynamic>? data) {
    if (data == null) {
      throw const ApiError(
        code: 'invalid_response',
        message: 'Unexpected empty response from server.',
      );
    }
    return data;
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on DioException catch (error) {
      throw ApiError.fromDioException(error);
    } on FormatException {
      throw const ApiError(
        code: 'invalid_response',
        message: 'Unexpected response format from server.',
      );
    }
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(ref.watch(dioProvider));
});
