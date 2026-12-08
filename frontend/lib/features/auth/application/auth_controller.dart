import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/network/api_client.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/data/auth_repository.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/doses/data/elderly_database.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/notifications/application/push_notifications_controller.dart';

/// Current authentication lifecycle phase.
enum AuthStatus {
  initializing,
  unauthenticated,
  authenticated,
}

/// Immutable authentication state exposed to routers and screens.
@immutable
class AuthState {
  const AuthState({
    required this.status,
    this.user,
    this.openSignInOnUnauthenticated = false,
    this.openPairingOnUnauthenticated = false,
    this.noticeMessage,
  });

  const AuthState.initializing()
      : status = AuthStatus.initializing,
        user = null,
        openSignInOnUnauthenticated = false,
        openPairingOnUnauthenticated = false,
        noticeMessage = null;

  final AuthStatus status;
  final AuthUser? user;
  final bool openSignInOnUnauthenticated;
  final bool openPairingOnUnauthenticated;
  final String? noticeMessage;
}

/// Manages UC-01, UC-02 pairing, and UC-03 session lifecycle & profile sync.
class AuthController extends Notifier<AuthState> {
  /// Neutral confirmation message always shown after `POST /password-resets`.
  static const String neutralResetSentMessage =
      'If this email is registered, a 6-digit code has been sent. '
      'The code lasts 10 minutes.';

  bool _bootstrapStarted = false;
  bool _isPairedSession = false;
  Future<void>? _bootstrapFuture;
  Future<void>? _profileRefreshInFlight;

  @override
  AuthState build() {
    if (!_bootstrapStarted) {
      _bootstrapStarted = true;
      _bootstrapFuture = Future<void>.microtask(_bootstrap);
    }
    return const AuthState.initializing();
  }

  /// Exposed for tests that want to await startup token-refresh completion.
  Future<void> waitForBootstrap() => _bootstrapFuture ?? Future<void>.value();

  Future<void> _bootstrap() async {
    final tokenStorage = ref.read(tokenStorageProvider);
    final settingsStorage = ref.read(displaySettingsStorageProvider);
    final repository = ref.read(authRepositoryProvider);

    final cachedSettings = await settingsStorage.read();
    if (cachedSettings != null) {
      ref.read(displaySettingsProvider.notifier).applyRemote(
            textSize: cachedSettings.textSize,
            highContrast: cachedSettings.highContrast,
            timezone: cachedSettings.timezone,
          );
    }
    _isPairedSession = await settingsStorage.readIsPaired();

    String? refreshToken;
    try {
      refreshToken = await tokenStorage.readRefreshToken();
    } on MissingPluginException {
      refreshToken = null;
    } on PlatformException {
      refreshToken = null;
    }

    if (refreshToken == null || refreshToken.isEmpty) {
      state = AuthState(
        status: AuthStatus.unauthenticated,
        openPairingOnUnauthenticated: _isPairedSession,
      );
      return;
    }

    try {
      final tokens = await repository.refreshSession(refreshToken: refreshToken);
      await tokenStorage.saveTokens(
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken,
      );

      var activeUser = tokens.user;
      try {
        activeUser = await repository.getProfile();
      } on ApiError catch (profileError) {
        if (profileError.statusCode == 401 &&
            (profileError.code == 'invalid_token' ||
                profileError.code == 'not_authenticated')) {
          rethrow;
        }
      } catch (_) {
        // Keep user returned by /sessions/refresh if /profile has a transient error.
      }

      if (activeUser.isCaregiverCreatedPairedPhone) {
        _isPairedSession = true;
        await settingsStorage.saveIsPaired(true);
      }
      await _applyAuthenticatedUser(activeUser);
      unawaited(
        ref
            .read(pushNotificationsControllerProvider.notifier)
            .registerCurrentDeviceToken(),
      );
    } on ApiError catch (error) {
      if (error.statusCode == 401 || error.code == 'invalid_token') {
        await _safeClearTokens(tokenStorage);
        await _safeClearLocalDatabase();
        await _safeCancelNotifications();
      }
      state = AuthState(
        status: AuthStatus.unauthenticated,
        openSignInOnUnauthenticated: !_isPairedSession,
        openPairingOnUnauthenticated: _isPairedSession,
        noticeMessage: error.message,
      );
    } catch (_) {
      state = AuthState(
        status: AuthStatus.unauthenticated,
        openSignInOnUnauthenticated: !_isPairedSession,
        openPairingOnUnauthenticated: _isPairedSession,
        noticeMessage: _isPairedSession
            ? 'Your pairing session has ended. Please pair this phone again.'
            : 'Your session has ended. Please sign in again.',
      );
    }
  }

  /// Registers a new Patient or Caregiver account via `POST /accounts`.
  Future<AuthUser> register({
    required UserRole role,
    required String name,
    required String email,
    required String password,
  }) async {
    return ref.read(authRepositoryProvider).register(
          role: role,
          name: name,
          email: email,
          password: password,
        );
  }

  /// Signs in via `POST /sessions`, persists tokens, and syncs display settings.
  Future<AuthUser> signIn({
    required String email,
    required String password,
  }) async {
    final tokens = await ref.read(authRepositoryProvider).signIn(
          email: email,
          password: password,
        );
    _isPairedSession = false;
    await ref.read(displaySettingsStorageProvider).saveIsPaired(false);
    await _persistAndApplySession(tokens);
    await ref
        .read(pushNotificationsControllerProvider.notifier)
        .registerCurrentDeviceToken();
    return tokens.user;
  }

  /// Pairs a passwordless caregiver-created phone via public `POST /pairings`.
  Future<AuthUser> pairPhone({
    required String code,
  }) async {
    final tokens = await ref.read(authRepositoryProvider).pairPhone(code: code);
    _isPairedSession = true;
    await ref.read(displaySettingsStorageProvider).saveIsPaired(true);
    await _persistAndApplySession(tokens);
    await ref
        .read(pushNotificationsControllerProvider.notifier)
        .registerCurrentDeviceToken();
    return tokens.user;
  }

  /// Leaves paired-phone mode so the user can sign in with an email account.
  Future<void> exitPairedMode() async {
    _isPairedSession = false;
    await ref.read(displaySettingsStorageProvider).saveIsPaired(false);
    state = const AuthState(
      status: AuthStatus.unauthenticated,
      openSignInOnUnauthenticated: true,
    );
  }

  /// Signs out via `DELETE /sessions` and clears both tokens locally even if the call fails.
  Future<void> signOut() async {
    final tokenStorage = ref.read(tokenStorageProvider);
    final wasPaired =
        _isPairedSession || (state.user?.isCaregiverCreatedPairedPhone ?? false);
    try {
      await ref.read(authRepositoryProvider).signOut();
    } catch (_) {
      // Clear local tokens regardless of network or server errors (`FLUTTER_HANDOFF.md` §2).
    } finally {
      await _safeClearTokens(tokenStorage);
      ref
          .read(pushNotificationsControllerProvider.notifier)
          .clearSessionRegistration();
      state = AuthState(
        status: AuthStatus.unauthenticated,
        openSignInOnUnauthenticated: !wasPaired,
        openPairingOnUnauthenticated: wasPaired,
        noticeMessage: 'You have been signed out.',
      );
    }
  }

  /// Requests a 6-digit password reset code via `POST /password-resets`.
  ///
  /// Always returns the same neutral message so email existence is never disclosed.
  Future<String> requestPasswordReset({required String email}) async {
    await ref.read(authRepositoryProvider).requestPasswordReset(email: email);
    return neutralResetSentMessage;
  }

  /// Completes password reset via `PUT /password-resets`.
  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    await ref.read(authRepositoryProvider).confirmPasswordReset(
          email: email,
          code: code,
          newPassword: newPassword,
        );
  }

  /// Refreshes `GET /profile` when the app returns to foreground (`resumed`).
  Future<void> refreshProfileOnResume() {
    if (state.status != AuthStatus.authenticated) {
      return Future<void>.value();
    }
    final existing = _profileRefreshInFlight;
    if (existing != null) {
      return existing;
    }

    final future = _refreshProfileInternal();
    _profileRefreshInFlight = future;
    return future.whenComplete(() {
      _profileRefreshInFlight = null;
    });
  }

  Future<void> _refreshProfileInternal() async {
    try {
      final user = await ref.read(authRepositoryProvider).getProfile();
      if (state.status == AuthStatus.authenticated) {
        await _applyAuthenticatedUser(user);
      }
    } catch (_) {
      // Non-fatal on background resume; 401 invalid_token is handled by interceptor.
    }
  }

  /// Updates profile (`PUT /profile`) for patient-managed Patient accounts.
  Future<AuthUser> updateProfile({
    String? name,
    String? dateOfBirth,
    String? timezone,
  }) async {
    final updated = await ref.read(authRepositoryProvider).updateProfile(
          name: name,
          dateOfBirth: dateOfBirth,
          timezone: timezone,
        );
    await _applyAuthenticatedUser(updated);
    return updated;
  }

  /// Applies display settings on screen immediately, saves a local copy,
  /// and syncs them via `PUT /display-settings`.
  Future<AuthUser> saveDisplaySettings({
    required int textSize,
    required bool highContrast,
  }) async {
    final clampedSize = textSize.clamp(
      AppConfig.minTextSizePercent,
      AppConfig.maxTextSizePercent,
    );
    final currentSettings = ref.read(displaySettingsProvider);
    final nextSettings = currentSettings.copyWith(
      textSize: clampedSize,
      highContrast: highContrast,
    );

    ref.read(displaySettingsProvider.notifier).applyRemote(
          textSize: nextSettings.textSize,
          highContrast: nextSettings.highContrast,
          timezone: nextSettings.timezone,
        );
    await ref.read(displaySettingsStorageProvider).save(nextSettings);

    final updated = await ref.read(authRepositoryProvider).updateDisplaySettings(
          textSize: clampedSize,
          highContrast: highContrast,
        );
    await _applyAuthenticatedUser(updated);
    return updated;
  }

  /// Called when the HTTP refresh interceptor detects an expired/revoked session
  /// (including after account deletion completion).
  void markSessionExpired() {
    final wasPaired =
        _isPairedSession || (state.user?.isCaregiverCreatedPairedPhone ?? false);
    ref
        .read(pushNotificationsControllerProvider.notifier)
        .clearSessionRegistration();
    unawaited(_safeClearTokens(ref.read(tokenStorageProvider)));
    unawaited(_safeClearLocalDatabase());
    unawaited(_safeCancelNotifications());
    if (state.status == AuthStatus.unauthenticated &&
        (state.openSignInOnUnauthenticated ||
            state.openPairingOnUnauthenticated)) {
      return;
    }
    state = AuthState(
      status: AuthStatus.unauthenticated,
      openSignInOnUnauthenticated: !wasPaired,
      openPairingOnUnauthenticated: wasPaired,
      noticeMessage: wasPaired
          ? 'Your pairing session has ended. Please pair this phone again.'
          : 'Your session has ended. Please sign in again.',
    );
  }

  void clearNotice() {
    if (state.noticeMessage == null) {
      return;
    }
    state = AuthState(
      status: state.status,
      user: state.user,
      openSignInOnUnauthenticated: state.openSignInOnUnauthenticated,
      openPairingOnUnauthenticated: state.openPairingOnUnauthenticated,
    );
  }

  Future<void> _persistAndApplySession(TokenResponse tokens) async {
    final tokenStorage = ref.read(tokenStorageProvider);
    await tokenStorage.saveTokens(
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
    );
    await _applyAuthenticatedUser(tokens.user);
  }

  Future<void> _applyAuthenticatedUser(AuthUser user) async {
    ref.read(displaySettingsProvider.notifier).applyRemote(
          textSize: user.textSize,
          highContrast: user.highContrast,
          timezone: user.timezone,
        );
    await ref.read(displaySettingsStorageProvider).save(
          DisplaySettings(
            textSize: user.textSize,
            highContrast: user.highContrast,
            timezone: user.timezone,
          ),
        );
    state = AuthState(
      status: AuthStatus.authenticated,
      user: user,
    );
  }

  Future<void> _safeClearTokens(TokenStorage tokenStorage) async {
    try {
      await tokenStorage.clearTokens();
    } on MissingPluginException {
      // Ignore in widget tests that do not stub platform secure storage.
    }
  }

  Future<void> _safeClearLocalDatabase() async {
    try {
      await ref.read(elderlyDatabaseProvider).clearAllData();
    } catch (_) {
      // Non-fatal if database is already closed or unavailable during teardown.
    }
  }

  Future<void> _safeCancelNotifications() async {
    try {
      await ref.read(notificationServiceProvider).cancelAll();
    } catch (_) {
      // Non-fatal in headless tests or unsupported platforms.
    }
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

/// Bridges Riverpod [authControllerProvider] and [sessionExpirationProvider]
/// changes to a [Listenable] for `GoRouter.refreshListenable`.
class AuthRouterListenable extends ChangeNotifier {
  AuthRouterListenable(this._ref) {
    _authSub = _ref.listen<AuthState>(
      authControllerProvider,
      (AuthState? previous, AuthState next) {
        notifyListeners();
      },
    );
    _sessionExpiration = _ref.read(sessionExpirationProvider);
    _sessionExpiration.addListener(_onSessionExpired);
  }

  final Ref _ref;
  late final ProviderSubscription<AuthState> _authSub;
  late final SessionExpirationListenable _sessionExpiration;

  void _onSessionExpired() {
    _ref.read(authControllerProvider.notifier).markSessionExpired();
    notifyListeners();
  }

  @override
  void dispose() {
    _authSub.close();
    _sessionExpiration.removeListener(_onSessionExpired);
    super.dispose();
  }
}
