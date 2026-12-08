import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/features/doses/domain/dose_models.dart';

enum NotificationPermissionState {
  granted,
  denied,
}

/// Abstraction over local notifications and OS notification permission
/// so widget tests can verify denied/granted flows without platform channels.
abstract interface class NotificationService {
  Future<void> initialize();

  Future<NotificationPermissionState> checkPermission();

  Future<NotificationPermissionState> requestPermission();

  Future<bool> openSystemSettings();

  Future<void> syncScheduledDoseNotifications({
    required List<DoseItem> doses,
    required String timezone,
    Set<String> answeredPendingDoseIds = const <String>{},
  });

  Future<void> cancelAll();
}

/// `flutter_local_notifications` + `permission_handler` implementation for the patient phone.
class LocalNotificationService implements NotificationService {
  LocalNotificationService({
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const String _channelId = 'elderly_medicine_reminders';
  static const String _channelName = 'Medicine Reminders';
  static const String _channelDescription =
      'Scheduled medicine reminder alerts on this phone.';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  bool _timeZonesInitialized = false;

  void _ensureTimeZonesInitialized() {
    if (_timeZonesInitialized) {
      return;
    }
    tzdata.initializeTimeZones();
    _timeZonesInitialized = true;
  }

  @override
  Future<void> initialize() async {
    _ensureTimeZonesInitialized();
    if (_initialized) {
      return;
    }

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    try {
      await _plugin.initialize(settings: settings);
      _initialized = true;
    } on MissingPluginException {
      _initialized = true;
    } on PlatformException {
      _initialized = true;
    } on UnimplementedError {
      _initialized = true;
    }
  }

  @override
  Future<NotificationPermissionState> checkPermission() async {
    if (kIsWeb) {
      return NotificationPermissionState.granted;
    }
    try {
      final status = await Permission.notification.status;
      return (status.isGranted || status.isProvisional)
          ? NotificationPermissionState.granted
          : NotificationPermissionState.denied;
    } on MissingPluginException {
      return NotificationPermissionState.granted;
    } on PlatformException {
      return NotificationPermissionState.granted;
    } on UnimplementedError {
      return NotificationPermissionState.granted;
    }
  }

  @override
  Future<NotificationPermissionState> requestPermission() async {
    if (kIsWeb) {
      return NotificationPermissionState.granted;
    }
    try {
      final status = await Permission.notification.request();
      return (status.isGranted || status.isProvisional)
          ? NotificationPermissionState.granted
          : NotificationPermissionState.denied;
    } on MissingPluginException {
      return NotificationPermissionState.granted;
    } on PlatformException {
      return NotificationPermissionState.granted;
    } on UnimplementedError {
      return NotificationPermissionState.granted;
    }
  }

  @override
  Future<bool> openSystemSettings() async {
    try {
      return await openAppSettings();
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on UnimplementedError {
      return false;
    }
  }

  @override
  Future<void> syncScheduledDoseNotifications({
    required List<DoseItem> doses,
    required String timezone,
    Set<String> answeredPendingDoseIds = const <String>{},
  }) async {
    await initialize();
    final permission = await checkPermission();
    if (permission != NotificationPermissionState.granted) {
      return;
    }

    await cancelAll();

    final location = _resolveLocation(timezone);
    final nowUtc = DateTime.now().toUtc();

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDescription,
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );

    for (final dose in doses) {
      if (dose.response != null ||
          answeredPendingDoseIds.contains(dose.doseId)) {
        continue;
      }
      final scheduledUtc = dose.scheduledTime.toUtc();
      if (!scheduledUtc.isAfter(nowUtc)) {
        continue;
      }

      final tzScheduled = tz.TZDateTime.from(scheduledUtc, location);
      final bodyParts = <String>[
        if (dose.strength != null && dose.strength!.trim().isNotEmpty)
          dose.strength!.trim(),
        if (dose.instructions != null && dose.instructions!.trim().isNotEmpty)
          dose.instructions!.trim(),
      ];
      final body = bodyParts.isEmpty
          ? 'Time to take your scheduled medicine.'
          : bodyParts.join(' — ');

      try {
        await _plugin.zonedSchedule(
          id: notificationIdForDose(dose.doseId),
          title: 'Medicine Reminder: ${dose.medicineName}',
          body: body,
          scheduledDate: tzScheduled,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: dose.doseId,
        );
      } on MissingPluginException {
        return;
      } on PlatformException {
        return;
      } on UnimplementedError {
        return;
      }
    }
  }

  @override
  Future<void> cancelAll() async {
    try {
      await _plugin.cancelAll();
    } on MissingPluginException {
      // Ignore in headless tests.
    } on PlatformException {
      // Ignore in headless tests.
    } on UnimplementedError {
      // Ignore on unsupported desktop targets.
    }
  }

  tz.Location _resolveLocation(String timezone) {
    _ensureTimeZonesInitialized();
    final candidates = <String>[
      if (timezone.trim().isNotEmpty) timezone.trim(),
      AppConfig.defaultTimezone,
      'UTC',
    ];
    for (final name in candidates) {
      try {
        return tz.getLocation(name);
      } catch (_) {
        // Try next fallback location.
      }
    }
    return tz.UTC;
  }

  /// Deterministic positive 31-bit notification ID per dose ID.
  static int notificationIdForDose(String doseId) =>
      doseId.hashCode & 0x7fffffff;
}

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return LocalNotificationService();
});
