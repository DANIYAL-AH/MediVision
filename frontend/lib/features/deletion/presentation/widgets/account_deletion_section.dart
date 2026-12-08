import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/deletion/application/deletion_controller.dart';
import 'package:medi_vision/features/deletion/domain/deletion_models.dart';
import 'package:medi_vision/features/doses/presentation/widgets/dose_card.dart';

/// UC-15 Account Deletion card shown in [SettingsScreen] for email/password accounts only.
///
/// Hidden completely for passwordless paired patient phones (`FR-43`, `PR-04`).
class AccountDeletionSection extends ConsumerStatefulWidget {
  const AccountDeletionSection({required this.user, super.key});

  final AuthUser user;

  @override
  ConsumerState<AccountDeletionSection> createState() =>
      _AccountDeletionSectionState();
}

class _AccountDeletionSectionState
    extends ConsumerState<AccountDeletionSection> {
  @override
  void initState() {
    super.initState();
    if (widget.user.canDeleteAccount) {
      Future<void>.microtask(() {
        if (mounted) {
          unawaited(
            ref.read(deletionControllerProvider.notifier).loadRequests(),
          );
        }
      });
    }
  }

  Future<void> _confirmAndRequestDeletion() async {
    final isCaregiver = widget.user.role == UserRole.caregiver;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          key: const Key('deletion_confirm_dialog'),
          title: const Text('Request Account Deletion?'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  'Your account and data will be permanently deleted after a '
                  '7-day grace period. You can cancel this request anytime '
                  'before the 7 days finish.',
                ),
                if (isCaregiver) ...<Widget>[
                  const SizedBox(height: 12),
                  const Text(
                    'Because you are a caregiver, any patient profiles you '
                    'created (along with their health wallet records, '
                    'reminders, face backups, and paired phone sessions) will '
                    'be deleted too.',
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Audit entries (storing IDs and action names only, with no '
                  'health details) are kept for 1 year.',
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              key: const Key('deletion_dialog_cancel_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Keep Account'),
            ),
            FilledButton(
              key: const Key('deletion_dialog_confirm_button'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Schedule Deletion'),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      await ref.read(deletionControllerProvider.notifier).requestDeletion();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.user.canDeleteAccount) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final state = ref.watch(deletionControllerProvider);
    final timezone =
        ref.watch(displaySettingsProvider.select((s) => s.timezone));
    final activeRequest = state.activeScheduledRequest;
    final latestRequest = state.latestRequest;
    final isCaregiver = widget.user.role == UserRole.caregiver;

    return Card(
      key: const Key('settings_account_deletion_section'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Account Deletion',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'Deleting your account takes effect after 7 days. You can cancel '
              'a scheduled deletion request any time before the 7-day grace '
              'period ends.',
              style: theme.textTheme.bodyMedium,
            ),
            if (isCaregiver) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Caregiver notice: Any patient profiles you created will be '
                'permanently deleted as well.',
                key: const Key('deletion_caregiver_profiles_warning'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Audit data (IDs and action names only, never health details) is '
              'kept for 1 year.',
              key: const Key('deletion_audit_retention_notice'),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            if (state.error != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('deletion_error_banner'),
                message: state.error!.message,
                kind: FeedbackBannerKind.error,
                fieldErrors: state.error!.fields,
              ),
              const SizedBox(height: 16),
            ] else if (state.confirmationMessage != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('deletion_confirmation_banner'),
                message: state.confirmationMessage!,
                kind: FeedbackBannerKind.info,
              ),
              const SizedBox(height: 16),
            ],
            if (state.isLoading && state.requests.isEmpty) ...<Widget>[
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(),
                ),
              ),
              const SizedBox(height: 12),
            ] else if (latestRequest != null) ...<Widget>[
              _DeletionStatusCard(
                item: latestRequest,
                timezone: timezone,
              ),
              const SizedBox(height: 16),
            ],
            if (activeRequest != null)
              OutlinedButton.icon(
                key: const Key('deletion_cancel_button'),
                onPressed: state.isSubmitting
                    ? null
                    : () => ref
                        .read(deletionControllerProvider.notifier)
                        .cancelDeletion(activeRequest.requestId),
                icon: const Icon(Icons.undo),
                label: state.isSubmitting
                    ? const Text('Cancelling...')
                    : const Text('Cancel Deletion Request'),
              )
            else
              OutlinedButton.icon(
                key: const Key('deletion_request_button'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colorScheme.error,
                  side: BorderSide(color: colorScheme.error),
                ),
                onPressed: state.isSubmitting ? null : _confirmAndRequestDeletion,
                icon: const Icon(Icons.delete_forever_outlined),
                label: state.isSubmitting
                    ? const Text('Submitting...')
                    : const Text('Request Account Deletion'),
              ),
          ],
        ),
      ),
    );
  }
}

class _DeletionStatusCard extends StatelessWidget {
  const _DeletionStatusCard({
    required this.item,
    required this.timezone,
  });

  final DeletionRequestItem item;
  final String timezone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final Color badgeColor;
    switch (item.status) {
      case DeletionStatus.submitted:
      case DeletionStatus.scheduled:
        badgeColor = colorScheme.error;
        break;
      case DeletionStatus.cancelled:
        badgeColor = colorScheme.secondary;
        break;
      case DeletionStatus.completed:
        badgeColor = colorScheme.primary;
        break;
    }

    return Container(
      key: Key('deletion_status_card_${item.requestId}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                'Latest Request',
                style: theme.textTheme.titleMedium,
              ),
              Container(
                key: const Key('deletion_status_badge'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: badgeColor),
                ),
                child: Text(
                  item.status.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Submitted: ${formatDoseDateTime(item.submittedAt, timezone)}',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Scheduled deletion: ${formatDoseDateTime(item.scheduledFor, timezone)}',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
