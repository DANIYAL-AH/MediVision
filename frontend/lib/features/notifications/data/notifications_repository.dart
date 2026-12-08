import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/notifications/domain/notification_models.dart';

/// Repository for `PUT /device-tokens`, `GET /notifications`, and `PUT /notification-settings`.
class NotificationsRepository {
  NotificationsRepository(this._dio);

  final Dio _dio;

  /// `PUT /device-tokens` — registers or updates the current phone's FCM token.
  Future<void> registerDeviceToken({
    required String token,
    String platform = 'android',
  }) async {
    await guardApiCall<void>(() async {
      await _dio.put<void>(
        '/device-tokens',
        data: <String, dynamic>{
          'token': token.trim(),
          'platform': platform,
        },
      );
    });
  }

  /// `GET /notifications` — caregiver's in-app notification list.
  Future<List<CaregiverNotificationItem>> listNotifications() async {
    return guardApiCall(() async {
      final response = await _dio.get<List<dynamic>>('/notifications');
      final rawList = response.data ?? const <dynamic>[];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(CaregiverNotificationItem.fromJson)
          .toList(growable: false);
    });
  }

  /// `PUT /notification-settings` — toggles caregiver dose notifications per active link.
  Future<NotificationSettingResult> setNotificationSettings({
    required String linkId,
    required bool enabled,
  }) async {
    return guardApiCall(() async {
      final response = await _dio.put<Map<String, dynamic>>(
        '/notification-settings',
        data: <String, dynamic>{
          'link_id': linkId,
          'enabled': enabled,
        },
      );
      return NotificationSettingResult.fromJson(requireJsonMap(response.data));
    });
  }
}

final notificationsRepositoryProvider =
    Provider<NotificationsRepository>((ref) {
  return NotificationsRepository(ref.watch(dioProvider));
});
