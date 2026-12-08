import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/features/notifications/domain/notification_models.dart';

/// Top-level background FCM handler required by `firebase_messaging`.
///
/// Fails gracefully if Firebase config files (`google-services.json` /
/// `GoogleServiceInfo.plist`) are missing.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {
    // Firebase is optional when local config files are absent.
  }
}

/// Abstraction over Firebase Cloud Messaging so tests can drive token refreshes
/// and `dose_update` / `invitation` / `schedule_sync` messages without a device.
abstract interface class PushMessagingClient {
  bool get isAvailable;

  Future<bool> initialize();

  Future<String?> getToken();

  Stream<String> get onTokenRefresh;

  Stream<PushMessagePayload> get onForegroundMessage;

  Stream<PushMessagePayload> get onMessageOpenedApp;

  Future<PushMessagePayload?> getInitialMessage();

  Future<void> dispose();
}

/// `firebase_core` + `firebase_messaging` implementation.
///
/// Never creates a second local notification channel and never crashes when
/// Firebase config files are missing (`docs/FCM_SETUP.md`).
class FirebasePushMessagingClient implements PushMessagingClient {
  bool _available = false;
  bool _initialized = false;

  final StreamController<String> _tokenRefreshController =
      StreamController<String>.broadcast();
  final StreamController<PushMessagePayload> _foregroundController =
      StreamController<PushMessagePayload>.broadcast();
  final StreamController<PushMessagePayload> _openedController =
      StreamController<PushMessagePayload>.broadcast();

  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _fgSub;
  StreamSubscription<RemoteMessage>? _openedSub;

  @override
  bool get isAvailable => _available;

  @override
  Stream<String> get onTokenRefresh => _tokenRefreshController.stream;

  @override
  Stream<PushMessagePayload> get onForegroundMessage =>
      _foregroundController.stream;

  @override
  Stream<PushMessagePayload> get onMessageOpenedApp => _openedController.stream;

  @override
  Future<bool> initialize() async {
    if (_initialized) {
      return _available;
    }
    _initialized = true;

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      final messaging = FirebaseMessaging.instance;

      _tokenSub = messaging.onTokenRefresh.listen((String token) {
        if (!_tokenRefreshController.isClosed) {
          _tokenRefreshController.add(token);
        }
      });
      _fgSub = FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        if (!_foregroundController.isClosed) {
          _foregroundController.add(_toPayload(message));
        }
      });
      _openedSub =
          FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        if (!_openedController.isClosed) {
          _openedController.add(_toPayload(message));
        }
      });

      _available = true;
      return true;
    } on MissingPluginException {
      _available = false;
      return false;
    } on PlatformException {
      _available = false;
      return false;
    } on FirebaseException {
      _available = false;
      return false;
    } catch (_) {
      _available = false;
      return false;
    }
  }

  @override
  Future<String?> getToken() async {
    if (!_available) {
      return null;
    }
    try {
      return await FirebaseMessaging.instance.getToken();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PushMessagePayload?> getInitialMessage() async {
    if (!_available) {
      return null;
    }
    try {
      final message = await FirebaseMessaging.instance.getInitialMessage();
      return message == null ? null : _toPayload(message);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    await _tokenSub?.cancel();
    await _fgSub?.cancel();
    await _openedSub?.cancel();
    await _tokenRefreshController.close();
    await _foregroundController.close();
    await _openedController.close();
  }

  static PushMessagePayload _toPayload(RemoteMessage message) {
    return PushMessagePayload(
      data: Map<String, dynamic>.from(message.data),
      title: message.notification?.title,
      body: message.notification?.body,
    );
  }
}

final pushMessagingClientProvider = Provider<PushMessagingClient>((ref) {
  final client = FirebasePushMessagingClient();
  ref.onDispose(() {
    unawaited(client.dispose());
  });
  return client;
});
