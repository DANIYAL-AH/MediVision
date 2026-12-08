import 'package:dio/dio.dart';

/// Field-level validation error returned in `422 validation_error` responses.
class ApiValidationField {
  const ApiValidationField({
    required this.field,
    required this.message,
  });

  final String field;
  final String message;

  factory ApiValidationField.fromJson(Map<String, dynamic> json) {
    return ApiValidationField(
      field: (json['field'] as String?) ?? '',
      message: (json['message'] as String?) ?? '',
    );
  }
}

/// Standard API error parsed from `{"detail": {"code", "message", ...}}`.
class ApiError implements Exception {
  const ApiError({
    required this.code,
    required this.message,
    this.statusCode,
    this.fields = const <ApiValidationField>[],
  });

  final int? statusCode;
  final String code;
  final String message;
  final List<ApiValidationField> fields;

  /// Parses a [DioException] into an [ApiError] suitable for UI display.
  factory ApiError.fromDioException(DioException exception) {
    final response = exception.response;
    final statusCode = response?.statusCode;
    final data = response?.data;

    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is Map<String, dynamic>) {
        final code = (detail['code'] as String?) ?? 'error';
        final message = (detail['message'] as String?) ??
            'Something went wrong. Please try again.';
        final rawFields = detail['fields'];
        final fields = rawFields is List<dynamic>
            ? rawFields
                .whereType<Map<String, dynamic>>()
                .map(ApiValidationField.fromJson)
                .toList(growable: false)
            : const <ApiValidationField>[];

        return ApiError(
          statusCode: statusCode,
          code: code,
          message: message,
          fields: fields,
        );
      }
    }

    switch (exception.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return ApiError(
          statusCode: statusCode,
          code: 'timeout',
          message: 'The request timed out. Please check your connection.',
        );
      case DioExceptionType.connectionError:
        return ApiError(
          statusCode: statusCode,
          code: 'network_error',
          message: 'Unable to reach the server. Please check your connection.',
        );
      default:
        return ApiError(
          statusCode: statusCode,
          code: 'error',
          message: 'Something went wrong. Please try again.',
        );
    }
  }

  @override
  String toString() => 'ApiError(statusCode: $statusCode, code: $code, message: $message)';
}

/// Runs an HTTP call and maps [DioException] / [FormatException] into [ApiError].
Future<T> guardApiCall<T>(Future<T> Function() action) async {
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

/// Validates that a response body is a non-null JSON map.
Map<String, dynamic> requireJsonMap(Map<String, dynamic>? data) {
  if (data == null) {
    throw const ApiError(
      code: 'invalid_response',
      message: 'Unexpected empty response from server.',
    );
  }
  return data;
}
