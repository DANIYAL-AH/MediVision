import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/application/caregiver_links_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';
import 'package:medi_vision/features/caregivers/presentation/widgets/link_status_badge.dart';

/// Caregiver screen showing pending invitations (Accept / Decline) and active links (`UC-04`).
class CaregiverInvitationsScreen extends ConsumerStatefulWidget {
  const CaregiverInvitationsScreen({super.key});

  @override
  ConsumerState<CaregiverInvitationsScreen> createState() =>
      _CaregiverInvitationsScreenState();
}

class _CaregiverInvitationsScreenState
    extends ConsumerState<CaregiverInvitationsScreen> {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final linksState = ref.watch(caregiverLinksControllerProvider);
    final timezone = ref.watch(displaySettingsProvider).timezone;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Invitations & Links'),
        actions: <Widget>[
          IconButton(
            key: const Key('invitations_refresh_button'),
            tooltip: 'Refresh invitations',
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
                      key: const Key('invitations_error_banner'),
                      message: linksState.error!.message,
                      kind: FeedbackBannerKind.error,
                      fieldErrors: linksState.error!.fields,
                    ),
                    const SizedBox(height: 16),
                  ] else if (linksState.confirmationMessage != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('invitations_confirmation_banner'),
                      message: linksState.confirmationMessage!,
                      kind: FeedbackBannerKind.success,
                    ),
                    const SizedBox(height: 16),
                  ],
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
                          'You have no invitations or active patient links.',
                          key: const Key('invitations_empty_text'),
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    )
                  else
                    for (final link in linksState.links) ...<Widget>[
                      _CaregiverInvitationCard(
                        link: link,
                        timezone: timezone,
                        isSubmitting: linksState.isSubmitting,
                        onAccept: () => ref
                            .read(caregiverLinksControllerProvider.notifier)
                            .acceptLink(link.linkId),
                        onDecline: () => ref
                            .read(caregiverLinksControllerProvider.notifier)
                            .declineLink(link.linkId),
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

class _CaregiverInvitationCard extends StatelessWidget {
  const _CaregiverInvitationCard({
    required this.link,
    required this.timezone,
    required this.isSubmitting,
    required this.onAccept,
    required this.onDecline,
  });

  final CaregiverLink link;
  final String timezone;
  final bool isSubmitting;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      key: Key('invitation_card_${link.linkId}'),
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
                        link.patient.name,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Patient invitation',
                        style: theme.textTheme.bodyMedium,
                      ),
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
              FilledButton.icon(
                key: Key('invitation_accept_button_${link.linkId}'),
                onPressed: isSubmitting ? null : onAccept,
                icon: const Icon(Icons.check),
                label: const Text('Accept'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: Key('invitation_decline_button_${link.linkId}'),
                onPressed: isSubmitting ? null : onDecline,
                icon: const Icon(Icons.close),
                label: const Text('Decline'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
