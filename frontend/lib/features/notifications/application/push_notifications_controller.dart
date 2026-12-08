import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/caregivers/application/caregiver_links_controller.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/notifications/application/notifications_controller.dart';
import 'package:medi_vision/features/notifications/data/notifications_repository.dart';
import 'package:medi_vision/features/notifications/data/push_messaging_client.dart';
import 'package:medi_vision/features/notifications/domain/notification_models.dart';

/// Foreground in-app alert emitted for visible caregiver push notifications
/// (`dose_update` and `invitation`), without creating a second notification channel.
@immutable
class ForegroundPushAlert {
  const ForegroundPushAlert({
    required this.sequence,
    required this.type,
    required this.title,
    required this.body,
    required this.targetRoute,
  });

  final int sequence;
  final PushMessageType type;
  final String title;
  final String body;
  final String targetRoute;
}

@immutable
class PushNotificationsState {
  const PushNotificationsState({
    this.initialized = false,
    this.fcmAvailable = false,
    this.lastRegisteredToken,
    this.lastRegisteredAccountId,
    this.latestForegroundAlert,
  });

  final bool initialized;
  final bool fcmAvailable;
  final String? lastRegisteredToken;
  final String? lastRegisteredAccountId;
  final ForegroundPushAlert? latestForegroundAlert;

  PushNotificationsState copyWith({
    bool? initialized,
    bool? fcmAvailable,
    String? lastRegisteredToken,
    bool clearLastRegisteredToken = false,
    String? lastRegisteredAccountId,
    bool clearLastRegisteredAccountId = false,
    ForegroundPushAlert? latestForegroundAlert,
    bool clearLatestForegroundAlert = false,
  }) {
    return PushNotificationsState(
      initialized: initialized ?? this.initialized,
      fcmAvailable: fcmAvailable ?? this.fcmAvailable,
      lastRegisteredToken: clearLastRegisteredToken
          ? null
          : (lastRegisteredToken ?? this.lastRegisteredToken),
      lastRegisteredAccountId: clearLastRegisteredAccountId
          ? null
          : (lastRegisteredAccountId ?? this.lastRegisteredAccountId),
      latestForegroundAlert: clearLatestForegroundAlert
          ? null
          : (latestForegroundAlert ?? this.latestForegroundAlert),
    );
  }
}

/// Coordinates FCM initialization, `PUT /device-tokens` registration/refresh,
/// and `dose_update` / `invitation` / `schedule_sync` handlers (`UC-11`).
class PushNotificationsController extends Notifier<PushNotificationsState> {
  static const String _defaultPlatform = 'android';

  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<PushMessagePayload>? _foregroundSub;
  StreamSubscription<PushMessagePayload>? _openedSub;
  PushMessagingClient? _boundClient;
  Future<void>? _initInFlight;
  PushMessagePayload? _pendingInitialMessage;
  int _alertSequence = 0;

  @override
  PushNotificationsState build() {
    ref.onDispose(_cancelSubscriptions);
    ref.listen<AuthState>(
      authControllerProvider,
      (AuthState? previous, AuthState next) {
        if (next.status == AuthStatus.authenticated && next.user != null) {
          final pending = _pendingInitialMessage;
          if (pending != null) {
            _pendingInitialMessage = null;
            unawaited(handlePushMessage(pending, fromTap: true));
          }
        } else if (next.status == AuthStatus.unauthenticated) {
          clearSessionRegistration();
        }
      },
    );
    return const PushNotificationsState();
  }

  PushMessagingClient get _client => ref.read(pushMessagingClientProvider);

  Future<void> initialize() {
    final client = _client;
    if (state.initialized && identical(_boundClient, client)) {
      return Future<void>.value();
    }
    final existing = _initInFlight;
    if (existing != null) {
      return existing;
    }
    final future = _initializeInternal(client);
    _initInFlight = future;
    return future.whenComplete(() {
      _initInFlight = null;
    });
  }

  Future<void> _initializeInternal(PushMessagingClient client) async {
    _cancelSubscriptions();
    _boundClient = client;

    bool available = false;
    try {
      available = await client.initialize();
    } catch (_) {
      available = false;
    }

    if (available) {
      _tokenRefreshSub = client.onTokenRefresh.listen((String token) {
        unawaited(registerToken(token));
      });
      _foregroundSub =
          client.onForegroundMessage.listen((PushMessagePayload payload) {
        unawaited(handlePushMessage(payload, fromTap: false));
      });
      _openedSub =
          client.onMessageOpenedApp.listen((PushMessagePayload payload) {
        unawaited(handlePushMessage(payload, fromTap: true));
      });
    }

    state = state.copyWith(
      initialized: true,
      fcmAvailable: available,
    );

    if (available) {
      try {
        final initial = await client.getInitialMessage();
        if (initial != null) {
          await handlePushMessage(initial, fromTap: true);
        }
      } catch (_) {
        // Ignore unavailable initial message when Firebase config is missing.
      }
    }
  }

  /// Registers the current FCM token via `PUT /device-tokens` when authenticated.
  ///
  /// Safe no-op when Firebase config files are missing (`isAvailable == false`).
  Future<void> registerCurrentDeviceToken() async {
    final authState = ref.read(authControllerProvider);
    if (authState.status != AuthStatus.authenticated ||
        authState.user == null) {
      return;
    }

    await initialize();
    if (!_client.isAvailable) {
      return;
    }

    String? token;
    try {
      token = await _client.getToken();
    } catch (_) {
      token = null;
    }
    if (token == null || token.trim().isEmpty) {
      return;
    }

    await registerToken(token);
  }

  /// Sends `PUT /device-tokens` with `{token, platform: "android"}`.
  Future<void> registerToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final authState = ref.read(authControllerProvider);
    final user = authState.user;
    if (authState.status != AuthStatus.authenticated || user == null) {
      return;
    }

    try {
      await ref.read(notificationsRepositoryProvider).registerDeviceToken(
            token: trimmed,
            platform: _defaultPlatform,
          );
      state = state.copyWith(
        lastRegisteredToken: trimmed,
        lastRegisteredAccountId: user.accountId,
      );
    } catch (_) {
      // Non-fatal: sign-in, pairing, and foreground UX must continue if offline.
    }
  }

  void clearSessionRegistration() {
    _pendingInitialMessage = null;
    state = state.copyWith(
      clearLastRegisteredToken: true,
      clearLastRegisteredAccountId: true,
      clearLatestForegroundAlert: true,
    );
  }

  /// Routes `dose_update`, `invitation`, and silent `schedule_sync` payloads.
  Future<void> handlePushMessage(
    PushMessagePayload payload, {
    required bool fromTap,
  }) async {
    final authState = ref.read(authControllerProvider);
    final user = authState.user;
    if (authState.status != AuthStatus.authenticated || user == null) {
      if (fromTap) {
        _pendingInitialMessage = payload;
      }
      return;
    }

    switch (payload.type) {
      case PushMessageType.doseUpdate:
        if (user.role != UserRole.caregiver) {
          return;
        }
        await _handleDoseUpdate(payload, fromTap: fromTap);
        return;

      case PushMessageType.invitation:
        if (user.role != UserRole.caregiver) {
          return;
        }
        await _handleInvitation(payload, fromTap: fromTap);
        return;

      case PushMessageType.scheduleSync:
        if (user.role != UserRole.patient ||
            !user.isFeatureEnabled(AppFeature.medicineReminders)) {
          return;
        }
        await ref
            .read(dosesControllerProvider.notifier)
            .syncFromSchedulePush(medicineId: payload.medicineId);
        return;

      case null:
        return;
    }
  }

  Future<void> _handleDoseUpdate(
    PushMessagePayload payload, {
    required bool fromTap,
  }) async {
    await ref
        .read(notificationsControllerProvider.notifier)
        .loadNotifications();

    String? patientId = payload.patientId;
    if (patientId == null) {
      final items = ref.read(notificationsControllerProvider).notifications;
      if (items.isNotEmpty && items.first.patientId.isNotEmpty) {
        patientId = items.first.patientId;
      }
    }

    if (patientId != null && patientId.isNotEmpty) {
      final provider = caregiverPatientDosesControllerProvider(patientId);
      final sub = ref.listen(
        provider,
        (
          CaregiverPatientDosesState? previous,
          CaregiverPatientDosesState next,
        ) {},
      );
      try {
        await ref.read(provider.notifier).load();
      } finally {
        sub.close();
      }
    }

    if (fromTap) {
      _navigateToRoute(AppRoutes.notifications);
    } else {
      _emitForegroundAlert(
        type: PushMessageType.doseUpdate,
        title: (payload.title != null && payload.title!.trim().isNotEmpty)
            ? payload.title!.trim()
            : 'Elderly',
        body: (payload.body != null && payload.body!.trim().isNotEmpty)
            ? payload.body!.trim()
            : 'You have a new dose update.',
        targetRoute: AppRoutes.notifications,
      );
    }
  }

  Future<void> _handleInvitation(
    PushMessagePayload payload, {
    required bool fromTap,
  }) async {
    await ref.read(caregiverLinksControllerProvider.notifier).loadLinks();
    if (fromTap) {
      _navigateToRoute(AppRoutes.caregiverInvitations);
    } else {
      _emitForegroundAlert(
        type: PushMessageType.invitation,
        title: (payload.title != null && payload.title!.trim().isNotEmpty)
            ? payload.title!.trim()
            : 'Elderly',
        body: (payload.body != null && payload.body!.trim().isNotEmpty)
            ? payload.body!.trim()
            : 'You have a new invitation.',
        targetRoute: AppRoutes.caregiverInvitations,
      );
    }
  }

  void _emitForegroundAlert({
    required PushMessageType type,
    required String title,
    required String body,
    required String targetRoute,
  }) {
    _alertSequence += 1;
    state = state.copyWith(
      latestForegroundAlert: ForegroundPushAlert(
        sequence: _alertSequence,
        type: type,
        title: title,
        body: body,
        targetRoute: targetRoute,
      ),
    );
  }

  void _navigateToRoute(String routePath) {
    final router = ref.read(routerProvider);
    final currentPath = router.routerDelegate.currentConfiguration.uri.path;
    if (currentPath == routePath) {
      return;
    }
    unawaited(router.push(routePath));
  }

  void _cancelSubscriptions() {
    unawaited(_tokenRefreshSub?.cancel() ?? Future<void>.value());
    unawaited(_foregroundSub?.cancel() ?? Future<void>.value());
    unawaited(_openedSub?.cancel() ?? Future<void>.value());
    _tokenRefreshSub = null;
    _foregroundSub = null;
    _openedSub = null;
    _boundClient = null;
  }
}

final pushNotificationsControllerProvider =
    NotifierProvider<PushNotificationsController, PushNotificationsState>(
  PushNotificationsController.new,
);
