import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/doses/presentation/widgets/dose_card.dart';
import 'package:medi_vision/features/faces/application/faces_controller.dart';
import 'package:medi_vision/features/faces/domain/face_models.dart';

/// Lists enrolled familiar people (`GET /enrolments` + SQLite 128-float cache)
/// and gates add/remove vs read-only paired phone vs on-phone recognition.
class FacesScreen extends ConsumerStatefulWidget {
  const FacesScreen({this.patientId, super.key});

  /// `null` for the signed-in patient (or paired phone); non-null for creator caregiver.
  final String? patientId;

  @override
  ConsumerState<FacesScreen> createState() => _FacesScreenState();
}

class _FacesScreenState extends ConsumerState<FacesScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(
          ref.read(facesControllerProvider(widget.patientId).notifier).loadAndSync(),
        );
      }
    });
  }

  Future<void> _confirmAndRemove(FaceEnrolment item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          key: const Key('face_remove_confirm_dialog'),
          title: const Text('Remove Person?'),
          content: Text(
            'Remove ${item.name} (${item.relationshipOrRole}) from familiar '
            'person recognition? Their saved signature will be deleted.',
          ),
          actions: <Widget>[
            TextButton(
              key: const Key('face_remove_cancel_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('face_remove_confirm_button'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      await ref
          .read(facesControllerProvider(widget.patientId).notifier)
          .removeEnrolment(item);
    }
  }

  Future<void> _openEnrol() async {
    final route = widget.patientId == null
        ? AppRoutes.facesEnrol
        : AppRoutes.patientFacesEnrolPath(widget.patientId!);
    await context.push(route);
    if (mounted) {
      unawaited(
        ref.read(facesControllerProvider(widget.patientId).notifier).loadAndSync(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final facesState = ref.watch(facesControllerProvider(widget.patientId));
    final timezone =
        ref.watch(displaySettingsProvider.select((s) => s.timezone));

    final title = facesState.targetPatientName != null &&
            widget.patientId != null
        ? '${facesState.targetPatientName} — Familiar People'
        : 'Familiar People';

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: <Widget>[
          IconButton(
            key: const Key('faces_refresh_button'),
            tooltip: 'Sync faces',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: facesState.isLoading
                ? null
                : () => ref
                    .read(facesControllerProvider(widget.patientId).notifier)
                    .loadAndSync(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: facesState.accessBlocked
                  ? Card(
                      key: const Key('faces_access_blocked_card'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'Face recognition is not available for this account.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (facesState.error != null) ...<Widget>[
                          AuthFeedbackBanner(
                            key: const Key('faces_error_banner'),
                            message: facesState.error!.message,
                            kind: FeedbackBannerKind.error,
                            fieldErrors: facesState.error!.fields,
                          ),
                          const SizedBox(height: 16),
                        ] else if (facesState.noticeMessage != null) ...<Widget>[
                          AuthFeedbackBanner(
                            key: const Key('faces_notice_banner'),
                            message: facesState.noticeMessage!,
                            kind: FeedbackBannerKind.info,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (facesState.isReadOnlyPairedPhone) ...<Widget>[
                          Card(
                            key: const Key('faces_paired_readonly_notice'),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                'This paired phone can view saved people and recognise faces offline. Only your caregiver can add or remove people.',
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (facesState.canRecognise) ...<Widget>[
                          FilledButton.icon(
                            key: const Key('faces_recognise_button'),
                            onPressed: () => context.push(AppRoutes.facesRecognise),
                            icon: const Icon(Icons.face_retouching_natural),
                            label: const Text('Recognise a Person'),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (facesState.canManage) ...<Widget>[
                          OutlinedButton.icon(
                            key: const Key('faces_add_button'),
                            onPressed:
                                facesState.isSubmitting ? null : _openEnrol,
                            icon: const Icon(Icons.person_add_alt_1_outlined),
                            label: const Text('Add Familiar Person'),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (facesState.isLoading &&
                            facesState.enrolments.isEmpty) ...<Widget>[
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: CircularProgressIndicator(),
                            ),
                          ),
                        ] else if (facesState.enrolments.isEmpty) ...<Widget>[
                          Card(
                            key: const Key('faces_empty_card'),
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Text(
                                facesState.canManage
                                    ? 'No familiar people enrolled yet. Add a family member or helper after they agree.'
                                    : 'No familiar people have been added yet.',
                                style: theme.textTheme.bodyLarge,
                              ),
                            ),
                          ),
                        ] else ...<Widget>[
                          for (final item in facesState.enrolments) ...<Widget>[
                            _FaceEnrolmentCard(
                              item: item,
                              timezone: timezone,
                              canManage: facesState.canManage,
                              isBusy: facesState.isSubmitting,
                              onRemove: () => _confirmAndRemove(item),
                            ),
                            const SizedBox(height: 12),
                          ],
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

class _FaceEnrolmentCard extends StatelessWidget {
  const _FaceEnrolmentCard({
    required this.item,
    required this.timezone,
    required this.canManage,
    required this.isBusy,
    required this.onRemove,
  });

  final FaceEnrolment item;
  final String timezone;
  final bool canManage;
  final bool isBusy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      key: Key('face_enrolment_card_${item.enrolmentId}'),
      child: Padding(
        padding: const EdgeInsets.all(20),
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
                  item.name,
                  style: theme.textTheme.titleLarge,
                ),
                Container(
                  key: Key('face_signature_status_${item.enrolmentId}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: (item.hasSignature
                            ? colorScheme.secondary
                            : colorScheme.tertiary)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: item.hasSignature
                          ? colorScheme.secondary
                          : colorScheme.tertiary,
                    ),
                  ),
                  child: Text(
                    item.hasSignature ? 'Ready offline' : 'Sync pending',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              item.relationshipOrRole,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Consented: ${formatDoseDateTime(item.consentTime, timezone)}',
              style: theme.textTheme.bodyMedium,
            ),
            if (canManage) ...<Widget>[
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: Key('face_remove_button_${item.enrolmentId}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colorScheme.error,
                    side: BorderSide(color: colorScheme.error),
                  ),
                  onPressed: isBusy ? null : onRemove,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
