import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/caregivers/application/caregiver_links_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/caregivers/presentation/widgets/link_status_badge.dart';

/// Patient-managed screen for inviting caregivers, managing permissions,
/// cancelling pending invitations, and revoking active caregiver links (`UC-04`, `UC-05`).
class CaregiversScreen extends ConsumerStatefulWidget {
  const CaregiversScreen({super.key});

  @override
  ConsumerState<CaregiversScreen> createState() => _CaregiversScreenState();
}

class _CaregiversScreenState extends ConsumerState<CaregiversScreen> {
  final _inviteFormKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(ref.read(caregiverLinksControllerProvider.notifier).loadLinks());
      }
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _invite() async {
    ref.read(caregiverLinksControllerProvider.notifier).clearFeedback();
    if (!(_inviteFormKey.currentState?.validate() ?? false)) {
      return;
    }

    final ok = await ref
        .read(caregiverLinksControllerProvider.notifier)
        .inviteCaregiver(_emailController.text);
    if (ok && mounted) {
      _emailController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final linksState = ref.watch(caregiverLinksControllerProvider);
    final timezone = ref.watch(displaySettingsProvider).timezone;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Caregivers'),
        actions: <Widget>[
          IconButton(
            key: const Key('caregivers_refresh_button'),
            tooltip: 'Refresh caregivers',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: linksState.isLoading
                ? null
                : () => ref
                    .read(caregiverLinksControllerProvider.notifier)
                    .loadLinks(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (linksState.error != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('caregivers_error_banner'),
                      message: linksState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: linksState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ] else if (linksState.confirmationMessage != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('caregivers_confirmation_banner'),
                      message: linksState.confirmationMessage!,
                      kind: FeedbackBannerKind.success,
                    ),
                    const SizedBox(height: 16),
                  ],
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Form(
                        key: _inviteFormKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              'Invite a Caregiver',
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Enter the email address of a registered Caregiver account.',
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              key: const Key('caregiver_invite_email_field'),
                              controller: _emailController,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.done,
                              autocorrect: false,
                              validator: (String? value) =>
                                  AuthFormValidators.validateEmail(value),
                              onFieldSubmitted: (_) {
                                if (!linksState.isSubmitting) {
                                  _invite();
                                }
                              },
                              decoration: const InputDecoration(
                                labelText: 'Caregiver email address',
                              ),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              key: const Key('caregiver_invite_submit_button'),
                              onPressed:
                                  linksState.isSubmitting ? null : _invite,
                              icon: const Icon(Icons.person_add_outlined),
                              label: const Text('Send Invitation'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Linked & Invited Caregivers',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  if (linksState.isLoading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (linksState.links.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No caregivers invited or linked yet.',
                          key: const Key('caregivers_empty_text'),
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    )
                  else
                    for (final link in linksState.links) ...<Widget>[
                      _PatientCaregiverLinkCard(
                        link: link,
                        timezone: timezone,
                        isSubmitting: linksState.isSubmitting,
                        onCancel: () => ref
                            .read(caregiverLinksControllerProvider.notifier)
                            .cancelLink(link.linkId),
                        onRevoke: () => ref
                            .read(caregiverLinksControllerProvider.notifier)
                            .revokeLink(link.linkId),
                        onManagePermissions: () => context.push(
                          '/caregivers/${link.linkId}/permissions',
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PatientCaregiverLinkCard extends StatelessWidget {
  const _PatientCaregiverLinkCard({
    required this.link,
    required this.timezone,
    required this.isSubmitting,
    required this.onCancel,
    required this.onRevoke,
    required this.onManagePermissions,
  });

  final CaregiverLink link;
  final String timezone;
  final bool isSubmitting;
  final VoidCallback onCancel;
  final VoidCallback onRevoke;
  final VoidCallback onManagePermissions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      key: Key('caregiver_link_card_${link.linkId}'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        link.caregiver.name,
                        style: theme.textTheme.titleMedium,
                      ),
                      if (link.caregiver.email != null &&
                          link.caregiver.email!.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          link.caregiver.email!,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                LinkStatusBadge(status: link.status),
              ],
            ),
            if (link.status == LinkStatus.pending &&
                link.expiresAt != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Expires: ${formatTimestampInTimezone(link.expiresAt, timezone)}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (link.status == LinkStatus.pending) ...<Widget>[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                key: Key('caregiver_cancel_button_${link.linkId}'),
                onPressed: isSubmitting ? null : onCancel,
                icon: const Icon(Icons.close),
                label: const Text('Cancel Invitation'),
              ),
            ] else if (link.status == LinkStatus.active) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: Key('caregiver_permissions_button_${link.linkId}'),
                onPressed: isSubmitting ? null : onManagePermissions,
                icon: const Icon(Icons.tune),
                label: const Text('Manage Permissions'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: Key('caregiver_revoke_button_${link.linkId}'),
                onPressed: isSubmitting ? null : onRevoke,
                icon: const Icon(Icons.link_off),
                label: const Text('Revoke Access'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
