import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/caregivers/application/patient_profiles_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/home/widgets/role_home_shell.dart';

/// Separate home shell for signed-in Caregiver accounts (`FR-40`).
class CaregiverHomeScreen extends ConsumerWidget {
  const CaregiverHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final user = ref.watch(authControllerProvider.select((s) => s.user));
    final profilesState = ref.watch(patientProfilesControllerProvider);

    return RoleHomeShell(
      roleTitle: 'Caregiver Home',
      roleBadge: 'Caregiver',
      emptyDescription:
          'Manage your caregiver-created patient profiles, set up a patient phone, or respond to invitations.',
      signOutButtonKey: const Key('caregiver_sign_out_button'),
      user: user,
      primaryActions: <Widget>[
        FilledButton.icon(
          key: const Key('caregiver_linked_patients_button'),
          onPressed: () => context.push(AppRoutes.linkedPatients),
          icon: const Icon(Icons.folder_shared_outlined),
          label: const Text('Linked Patients'),
        ),
        FilledButton.icon(
          key: const Key('caregiver_setup_phone_button'),
          onPressed: () => context.push(AppRoutes.patientProfiles),
          icon: const Icon(Icons.qr_code_2),
          label: const Text('Set up phone & Patient Profiles'),
        ),
        OutlinedButton.icon(
          key: const Key('caregiver_invitations_button'),
          onPressed: () => context.push(AppRoutes.caregiverInvitations),
          icon: const Icon(Icons.mail_outline),
          label: const Text('Invitations & Links'),
        ),
        OutlinedButton.icon(
          key: const Key('caregiver_notifications_button'),
          onPressed: () => context.push(AppRoutes.notifications),
          icon: const Icon(Icons.notifications_outlined),
          label: const Text('Notifications & Alerts'),
        ),
      ],
      extraSections: <Widget>[
        if (profilesState.profiles.isNotEmpty)
          Container(
            key: const Key('caregiver_home_created_profiles_card'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colorScheme.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Created Patient Profiles',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                for (final PatientSummary profile
                    in profilesState.profiles) ...<Widget>[
                  Text(
                    profile.name,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    profile.enabledFeatures.isEmpty
                        ? 'No features enabled'
                        : profile.enabledFeatures
                            .map((f) => f.label)
                            .join(', '),
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: Key(
                        'caregiver_home_setup_phone_${profile.patientId}',
                      ),
                      onPressed: () =>
                          context.push(AppRoutes.patientProfiles),
                      icon: const Icon(Icons.qr_code_2),
                      label: const Text('Set up phone'),
                    ),
                  ),
                  const Divider(),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
