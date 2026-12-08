import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/core/theme/elderly_theme.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/caregivers/application/linked_patients_controller.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/faces/application/faces_controller.dart';
import 'package:medi_vision/features/notifications/application/push_notifications_controller.dart';

class ElderlyApp extends ConsumerStatefulWidget {
  const ElderlyApp({super.key});

  @override
  ConsumerState<ElderlyApp> createState() => _ElderlyAppState();
}

class _ElderlyAppState extends ConsumerState<ElderlyApp>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(
          ref.read(pushNotificationsControllerProvider.notifier).initialize(),
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_handleAppResumed());
    }
  }

  Future<void> _handleAppResumed() async {
    await ref.read(authControllerProvider.notifier).refreshProfileOnResume();
    if (!mounted) {
      return;
    }
    final authState = ref.read(authControllerProvider);
    if (authState.status == AuthStatus.authenticated &&
        authState.user?.role == UserRole.caregiver) {
      await ref.read(linkedPatientsControllerProvider.notifier).refreshOnResume();
    } else if (authState.status == AuthStatus.authenticated &&
        authState.user?.role == UserRole.patient) {
      if (authState.user?.isFeatureEnabled(AppFeature.medicineReminders) ??
          false) {
        await ref.read(dosesControllerProvider.notifier).loadAndSync();
      }
      if (!mounted) {
        return;
      }
      if (authState.user?.isFeatureEnabled(AppFeature.faceRecognition) ??
          false) {
        await ref.read(facesControllerProvider(null).notifier).syncOnResume();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final displaySettings = ref.watch(displaySettingsProvider);

    ref.listen<ForegroundPushAlert?>(
      pushNotificationsControllerProvider.select(
        (PushNotificationsState s) => s.latestForegroundAlert,
      ),
      (ForegroundPushAlert? previous, ForegroundPushAlert? next) {
        if (next == null || next.sequence == previous?.sequence) {
          return;
        }
        final messenger = _scaffoldMessengerKey.currentState;
        if (messenger == null) {
          return;
        }
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            key: Key('foreground_push_snackbar_${next.type.apiValue}'),
            content: Text('${next.title}: ${next.body}'),
            action: SnackBarAction(
              label: 'View',
              onPressed: () {
                final currentPath =
                    router.routerDelegate.currentConfiguration.uri.path;
                if (currentPath != next.targetRoute) {
                  unawaited(router.push(next.targetRoute));
                }
              },
            ),
          ),
        );
      },
    );

    return MaterialApp.router(
      title: AppConfig.appTitle,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: displaySettings.highContrast
          ? ElderlyTheme.highContrast()
          : ElderlyTheme.normal(),
      highContrastTheme: ElderlyTheme.highContrast(),
      routerConfig: router,
      builder: (BuildContext context, Widget? child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(
            textScaler: TextScaler.linear(displaySettings.textScaleFactor),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
