import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:medi_vision/features/auth/presentation/screens/pair_phone_screen.dart';
import 'package:medi_vision/features/auth/presentation/screens/register_screen.dart';
import 'package:medi_vision/features/auth/presentation/screens/reset_password_screen.dart';
import 'package:medi_vision/features/auth/presentation/screens/sign_in_screen.dart';
import 'package:medi_vision/features/auth/presentation/screens/startup_screen.dart';
import 'package:medi_vision/features/auth/presentation/screens/welcome_screen.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/caregiver_invitations_screen.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/caregiver_permissions_screen.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/caregivers_screen.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/linked_patients_screen.dart';
import 'package:medi_vision/features/caregivers/presentation/screens/patient_profiles_screen.dart';
import 'package:medi_vision/features/doses/presentation/screens/caregiver_patient_doses_screen.dart';
import 'package:medi_vision/features/doses/presentation/screens/patient_doses_screen.dart';
import 'package:medi_vision/features/faces/presentation/screens/face_enrol_screen.dart';
import 'package:medi_vision/features/faces/presentation/screens/face_recognise_screen.dart';
import 'package:medi_vision/features/faces/presentation/screens/faces_screen.dart';
import 'package:medi_vision/features/home/caregiver_home_screen.dart';
import 'package:medi_vision/features/home/patient_home_screen.dart';
import 'package:medi_vision/features/medicines/domain/ocr_models.dart';
import 'package:medi_vision/features/medicines/presentation/screens/manual_medicine_screen.dart';
import 'package:medi_vision/features/medicines/presentation/screens/medicine_review_screen.dart';
import 'package:medi_vision/features/medicines/presentation/screens/medicine_schedule_screen.dart';
import 'package:medi_vision/features/notifications/presentation/screens/caregiver_notifications_screen.dart';
import 'package:medi_vision/features/settings/presentation/settings_screen.dart';
import 'package:medi_vision/features/wallet/presentation/screens/wallet_overview_screen.dart';
import 'package:medi_vision/features/wallet/presentation/screens/wallet_section_screen.dart';

abstract final class AppRoutes {
  static const String startup = '/';
  static const String welcome = '/welcome';
  static const String register = '/register';
  static const String signIn = '/sign-in';
  static const String forgotPassword = '/forgot-password';
  static const String resetPassword = '/reset-password';
  static const String pairPhone = '/pair-phone';
  static const String patientHome = '/patient-home';
  static const String caregiverHome = '/caregiver-home';
  static const String settings = '/settings';
  static const String caregivers = '/caregivers';
  static const String caregiverPermissions = '/caregivers/:linkId/permissions';
  static const String caregiverInvitations = '/caregiver-invitations';
  static const String notifications = '/notifications';
  static const String patientProfiles = '/patient-profiles';
  static const String linkedPatients = '/linked-patients';
  static const String wallet = '/wallet';
  static const String walletSection = '/wallet/:section';
  static const String ownManualMedicine = '/wallet/MyMedicines/manual';
  static const String ownMedicineReview = '/wallet/MyMedicines/review/:medicineId';
  static const String ownMedicineSchedule =
      '/wallet/MyMedicines/schedule/:medicineId';
  static const String doses = '/doses';
  static const String faces = '/faces';
  static const String facesEnrol = '/faces/enrol';
  static const String facesRecognise = '/faces/recognise';
  static const String patientWallet = '/patients/:patientId/wallet';
  static const String patientWalletSection =
      '/patients/:patientId/wallet/:section';
  static const String patientManualMedicine =
      '/patients/:patientId/wallet/MyMedicines/manual';
  static const String patientMedicineReview =
      '/patients/:patientId/wallet/MyMedicines/review/:medicineId';
  static const String patientMedicineSchedule =
      '/patients/:patientId/wallet/MyMedicines/schedule/:medicineId';
  static const String patientDoses = '/patients/:patientId/doses';
  static const String patientFaces = '/patients/:patientId/faces';
  static const String patientFacesEnrol = '/patients/:patientId/faces/enrol';

  static String ownWalletSectionPath(WalletSection section) =>
      '/wallet/${section.apiValue}';

  static String ownManualMedicinePath() => ownManualMedicine;

  static String ownMedicineReviewPath(String medicineId) =>
      '/wallet/MyMedicines/review/$medicineId';

  static String ownMedicineSchedulePath(String medicineId) =>
      '/wallet/MyMedicines/schedule/$medicineId';

  static String patientWalletPath(String patientId) =>
      '/patients/$patientId/wallet';

  static String patientWalletSectionPath(
    String patientId,
    WalletSection section,
  ) =>
      '/patients/$patientId/wallet/${section.apiValue}';

  static String patientManualMedicinePath(String patientId) =>
      '/patients/$patientId/wallet/MyMedicines/manual';

  static String patientMedicineReviewPath(
    String patientId,
    String medicineId,
  ) =>
      '/patients/$patientId/wallet/MyMedicines/review/$medicineId';

  static String patientMedicineSchedulePath(
    String patientId,
    String medicineId,
  ) =>
      '/patients/$patientId/wallet/MyMedicines/schedule/$medicineId';

  static String patientDosesPath(String patientId) =>
      '/patients/$patientId/doses';

  static String patientFacesPath(String patientId) =>
      '/patients/$patientId/faces';

  static String patientFacesEnrolPath(String patientId) =>
      '/patients/$patientId/faces/enrol';

  static const Set<String> _publicRoutes = <String>{
    welcome,
    register,
    signIn,
    forgotPassword,
    resetPassword,
    pairPhone,
  };

  static bool isPublic(String location) => _publicRoutes.contains(location);
}

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = AuthRouterListenable(ref);
  ref.onDispose(listenable.dispose);

  final router = GoRouter(
    initialLocation: AppRoutes.startup,
    refreshListenable: listenable,
    redirect: (BuildContext context, GoRouterState state) {
      final authState = ref.read(authControllerProvider);
      final location = state.matchedLocation;

      switch (authState.status) {
        case AuthStatus.initializing:
          return location == AppRoutes.startup ? null : AppRoutes.startup;

        case AuthStatus.authenticated:
          final user = authState.user;
          final targetHome = user?.role == UserRole.caregiver
              ? AppRoutes.caregiverHome
              : AppRoutes.patientHome;
          if (location == targetHome || location == AppRoutes.settings) {
            return null;
          }
          if ((location == AppRoutes.caregivers ||
                  location.startsWith('${AppRoutes.caregivers}/')) &&
              user != null &&
              user.canEditOwnProfile) {
            return null;
          }
          if (location == AppRoutes.caregiverInvitations &&
              user?.role == UserRole.caregiver) {
            return null;
          }
          if (location == AppRoutes.notifications &&
              user?.role == UserRole.caregiver) {
            return null;
          }
          if (location == AppRoutes.patientProfiles &&
              user?.role == UserRole.caregiver) {
            return null;
          }
          if ((location == AppRoutes.linkedPatients ||
                  location.startsWith('/patients/')) &&
              user?.role == UserRole.caregiver) {
            return null;
          }
          if ((location == AppRoutes.wallet ||
                  location.startsWith('${AppRoutes.wallet}/')) &&
              user != null &&
              user.role == UserRole.patient &&
              user.isFeatureEnabled(AppFeature.personalHealthWallet)) {
            return null;
          }
          if (location == AppRoutes.doses &&
              user != null &&
              user.role == UserRole.patient &&
              user.isFeatureEnabled(AppFeature.medicineReminders)) {
            return null;
          }
          if ((location == AppRoutes.faces ||
                  location == AppRoutes.facesRecognise) &&
              user != null &&
              user.role == UserRole.patient &&
              user.isFeatureEnabled(AppFeature.faceRecognition)) {
            return null;
          }
          if (location == AppRoutes.facesEnrol &&
              user != null &&
              user.role == UserRole.patient &&
              user.isFeatureEnabled(AppFeature.faceRecognition) &&
              !user.isCaregiverCreatedPairedPhone) {
            return null;
          }
          return targetHome;

        case AuthStatus.unauthenticated:
          if (AppRoutes.isPublic(location)) {
            return null;
          }
          if (authState.openPairingOnUnauthenticated) {
            return AppRoutes.pairPhone;
          }
          return authState.openSignInOnUnauthenticated
              ? AppRoutes.signIn
              : AppRoutes.welcome;
      }
    },
    routes: <RouteBase>[
      GoRoute(
        path: AppRoutes.startup,
        builder: (BuildContext context, GoRouterState state) {
          return const StartupScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.welcome,
        builder: (BuildContext context, GoRouterState state) {
          return const WelcomeScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.register,
        builder: (BuildContext context, GoRouterState state) {
          return const RegisterScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.signIn,
        builder: (BuildContext context, GoRouterState state) {
          return SignInScreen(
            initialEmail: state.uri.queryParameters['email'],
            initialNotice: state.uri.queryParameters['notice'],
          );
        },
      ),
      GoRoute(
        path: AppRoutes.forgotPassword,
        builder: (BuildContext context, GoRouterState state) {
          return const ForgotPasswordScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.resetPassword,
        builder: (BuildContext context, GoRouterState state) {
          return ResetPasswordScreen(
            initialEmail: state.uri.queryParameters['email'],
          );
        },
      ),
      GoRoute(
        path: AppRoutes.pairPhone,
        builder: (BuildContext context, GoRouterState state) {
          return const PairPhoneScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.patientHome,
        builder: (BuildContext context, GoRouterState state) {
          return const PatientHomeScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.caregiverHome,
        builder: (BuildContext context, GoRouterState state) {
          return const CaregiverHomeScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.settings,
        builder: (BuildContext context, GoRouterState state) {
          return const SettingsScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.caregivers,
        builder: (BuildContext context, GoRouterState state) {
          return const CaregiversScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.caregiverPermissions,
        builder: (BuildContext context, GoRouterState state) {
          final linkId = state.pathParameters['linkId'] ?? '';
          return CaregiverPermissionsScreen(linkId: linkId);
        },
      ),
      GoRoute(
        path: AppRoutes.caregiverInvitations,
        builder: (BuildContext context, GoRouterState state) {
          return const CaregiverInvitationsScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.notifications,
        builder: (BuildContext context, GoRouterState state) {
          return const CaregiverNotificationsScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.patientProfiles,
        builder: (BuildContext context, GoRouterState state) {
          return const PatientProfilesScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.linkedPatients,
        builder: (BuildContext context, GoRouterState state) {
          return const LinkedPatientsScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.wallet,
        builder: (BuildContext context, GoRouterState state) {
          return const WalletOverviewScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.ownManualMedicine,
        builder: (BuildContext context, GoRouterState state) {
          final args = state.extra is ManualMedicineRouteArgs
              ? state.extra as ManualMedicineRouteArgs
              : null;
          return ManualMedicineScreen(
            initialMessage: args?.initialMessage,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.ownMedicineReview,
        builder: (BuildContext context, GoRouterState state) {
          final medicineId = state.pathParameters['medicineId'] ?? '';
          final args = state.extra is MedicineReviewRouteArgs
              ? state.extra as MedicineReviewRouteArgs
              : null;
          return MedicineReviewScreen(
            medicineId: medicineId,
            initialArgs: args,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.ownMedicineSchedule,
        builder: (BuildContext context, GoRouterState state) {
          final medicineId = state.pathParameters['medicineId'] ?? '';
          final args = state.extra is MedicineScheduleRouteArgs
              ? state.extra as MedicineScheduleRouteArgs
              : null;
          return MedicineScheduleScreen(
            medicineId: medicineId,
            initialMedicine: args?.medicine,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.doses,
        builder: (BuildContext context, GoRouterState state) {
          return const PatientDosesScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.faces,
        builder: (BuildContext context, GoRouterState state) {
          return const FacesScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.facesEnrol,
        builder: (BuildContext context, GoRouterState state) {
          return const FaceEnrolScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.facesRecognise,
        builder: (BuildContext context, GoRouterState state) {
          return const FaceRecogniseScreen();
        },
      ),
      GoRoute(
        path: AppRoutes.walletSection,
        builder: (BuildContext context, GoRouterState state) {
          final section = _parseSection(state.pathParameters['section']);
          if (section == null) {
            return const WalletOverviewScreen();
          }
          return WalletSectionScreen(section: section);
        },
      ),
      GoRoute(
        path: AppRoutes.patientWallet,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          return WalletOverviewScreen(patientId: patientId);
        },
      ),
      GoRoute(
        path: AppRoutes.patientManualMedicine,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          final args = state.extra is ManualMedicineRouteArgs
              ? state.extra as ManualMedicineRouteArgs
              : null;
          return ManualMedicineScreen(
            patientId: patientId,
            initialMessage: args?.initialMessage,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.patientMedicineReview,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          final medicineId = state.pathParameters['medicineId'] ?? '';
          final args = state.extra is MedicineReviewRouteArgs
              ? state.extra as MedicineReviewRouteArgs
              : null;
          return MedicineReviewScreen(
            patientId: patientId,
            medicineId: medicineId,
            initialArgs: args,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.patientMedicineSchedule,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          final medicineId = state.pathParameters['medicineId'] ?? '';
          final args = state.extra is MedicineScheduleRouteArgs
              ? state.extra as MedicineScheduleRouteArgs
              : null;
          return MedicineScheduleScreen(
            patientId: patientId,
            medicineId: medicineId,
            initialMedicine: args?.medicine,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.patientDoses,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          return CaregiverPatientDosesScreen(patientId: patientId);
        },
      ),
      GoRoute(
        path: AppRoutes.patientFaces,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          return FacesScreen(patientId: patientId);
        },
      ),
      GoRoute(
        path: AppRoutes.patientFacesEnrol,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          return FaceEnrolScreen(patientId: patientId);
        },
      ),
      GoRoute(
        path: AppRoutes.patientWalletSection,
        builder: (BuildContext context, GoRouterState state) {
          final patientId = state.pathParameters['patientId'] ?? '';
          final section = _parseSection(state.pathParameters['section']);
          if (section == null) {
            return WalletOverviewScreen(patientId: patientId);
          }
          return WalletSectionScreen(
            patientId: patientId,
            section: section,
          );
        },
      ),
    ],
  );

  ref.onDispose(router.dispose);
  return router;
});

WalletSection? _parseSection(String? raw) {
  if (raw == null || raw.isEmpty) {
    return null;
  }
  for (final section in WalletSection.values) {
    if (section.apiValue == raw) {
      return section;
    }
  }
  return null;
}
