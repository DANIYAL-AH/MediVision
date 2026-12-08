import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/doses/application/doses_controller.dart';
import 'package:medi_vision/features/doses/data/notification_service.dart';
import 'package:medi_vision/features/home/widgets/role_home_shell.dart';

/// Separate home shell for signed-in Patient accounts (`FR-40`).
///
/// - Only patient-managed accounts (`user.canEditOwnProfile`) see Caregivers.
/// - Caregiver-created paired patient phones show only enabled modules from
///   live `user.features` (`GET /profile` on launch and resume) and hide
///   caregiver invites, own profile edit, and account deletion.
class PatientHomeScreen extends ConsumerStatefulWidget {
  const PatientHomeScreen({super.key});

  @override
  ConsumerState<PatientHomeScreen> createState() => _PatientHomeScreenState();
}

class _PatientHomeScreenState extends ConsumerState<PatientHomeScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (!mounted) {
        return;
      }
      final user = ref.read(authControllerProvider).user;
      if (user != null &&
          user.role == UserRole.patient &&
          user.isFeatureEnabled(AppFeature.medicineReminders)) {
        unawaited(
          ref
              .read(dosesControllerProvider.notifier)
              .refreshNotificationPermission(),
        );
      }
    });
  }

  static IconData _iconForFeature(AppFeature feature) {
    switch (feature) {
      case AppFeature.personalHealthWallet:
        return Icons.folder_shared_outlined;
      case AppFeature.medicineReminders:
        return Icons.medication_outlined;
      case AppFeature.faceRecognition:
        return Icons.face_outlined;
    }
  }

  void _onFeatureTap(BuildContext context, AppFeature feature) {
    if (feature == AppFeature.personalHealthWallet) {
      context.push(AppRoutes.wallet);
      return;
    }
    if (feature == AppFeature.medicineReminders) {
      context.push(AppRoutes.doses);
      return;
    }
    if (feature == AppFeature.faceRecognition) {
      context.push(AppRoutes.faces);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider.select((s) => s.user));
    final dosesState = ref.watch(dosesControllerProvider);
    final enabledFeatures = user == null
        ? const <AppFeature>[]
        : AppFeature.values
            .where(user.isFeatureEnabled)
            .toList(growable: false);
    final showNotificationDeniedBanner = user != null &&
        user.isFeatureEnabled(AppFeature.medicineReminders) &&
        dosesState.notificationPermission == NotificationPermissionState.denied;

    return RoleHomeShell(
      roleTitle: 'Patient Home',
      roleBadge: user?.isCaregiverCreatedPairedPhone == true
          ? 'Paired Patient'
          : 'Patient',
      emptyDescription: user?.isCaregiverCreatedPairedPhone == true &&
              enabledFeatures.isEmpty
          ? 'No modules are currently enabled for this phone. Ask your caregiver to enable features.'
          : 'Choose one of your available modules below.',
      signOutButtonKey: const Key('patient_sign_out_button'),
      user: user,
      primaryActions: <Widget>[
        if (showNotificationDeniedBanner) ...<Widget>[
          const AuthFeedbackBanner(
            key: Key('patient_notification_permission_banner'),
            message:
                'Medicine reminder notifications are disabled on this phone. Enable notifications in system settings to receive alerts.',
            kind: FeedbackBannerKind.error,
          ),
          OutlinedButton.icon(
            key: const Key('patient_notification_open_settings_button'),
            onPressed: () => ref
                .read(dosesControllerProvider.notifier)
                .openSystemNotificationSettings(),
            icon: const Icon(Icons.settings_outlined),
            label: const Text('Open System Settings'),
          ),
        ],
        for (final feature in enabledFeatures)
          FilledButton.icon(
            key: Key('patient_feature_${feature.apiValue}'),
            onPressed: () => _onFeatureTap(context, feature),
            icon: Icon(_iconForFeature(feature)),
            label: Text(feature.label),
          ),
        if (user != null && user.canInviteCaregivers)
          OutlinedButton.icon(
            key: const Key('patient_caregivers_button'),
            onPressed: () => context.push(AppRoutes.caregivers),
            icon: const Icon(Icons.group_outlined),
            label: const Text('Caregivers'),
          ),
      ],
    );
  }
}
