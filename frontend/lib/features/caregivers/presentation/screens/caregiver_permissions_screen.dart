import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/caregivers/application/caregiver_links_controller.dart';
import 'package:medi_vision/features/caregivers/domain/caregiver_models.dart';

/// Separate per-section View/Edit permission editor for an `Active` caregiver link (`FR-09`).
///
/// Turning Edit on automatically enables View (`can_view: true`).
class CaregiverPermissionsScreen extends ConsumerStatefulWidget {
  const CaregiverPermissionsScreen({
    required this.linkId,
    super.key,
  });

  final String linkId;

  @override
  ConsumerState<CaregiverPermissionsScreen> createState() =>
      _CaregiverPermissionsScreenState();
}

class _CaregiverPermissionsScreenState
    extends ConsumerState<CaregiverPermissionsScreen> {
  List<SectionPermission>? _draftPermissions;

  List<SectionPermission> _ensureDraft(CaregiverLink link) {
    return _draftPermissions ??= link.completePermissions();
  }

  void _updateSection(
    WalletSection section,
    SectionPermission Function(SectionPermission current) transform,
  ) {
    final currentList = _draftPermissions;
    if (currentList == null) {
      return;
    }
    setState(() {
      _draftPermissions = currentList
          .map(
            (SectionPermission item) =>
                item.section == section ? transform(item) : item,
          )
          .toList(growable: false);
    });
  }

  Future<void> _save(CaregiverLink link) async {
    final permissions = _ensureDraft(link);
    final ok = await ref
        .read(caregiverLinksControllerProvider.notifier)
        .savePermissions(
          linkId: link.linkId,
          permissions: permissions,
        );
    if (ok && mounted) {
      final updated = ref
          .read(caregiverLinksControllerProvider)
          .links
          .where((CaregiverLink item) => item.linkId == link.linkId)
          .firstOrNull;
      if (updated != null) {
        setState(() {
          _draftPermissions = updated.completePermissions();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final linksState = ref.watch(caregiverLinksControllerProvider);
    final link = linksState.links
        .where((CaregiverLink item) => item.linkId == widget.linkId)
        .firstOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Caregiver Permissions'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: link == null
                  ? Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'This caregiver link could not be found.',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    )
                  : _buildEditor(context, theme, linksState, link),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEditor(
    BuildContext context,
    ThemeData theme,
    CaregiverLinksState linksState,
    CaregiverLink link,
  ) {
    final permissions = _ensureDraft(link);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (linksState.error != null) ...<Widget>[
          AuthFeedbackBanner(
            key: const Key('permissions_error_banner'),
            message: linksState.error!.message,
            kind: FeedbackBannerKind.error,
            fieldErrors: linksState.error!.fields,
          ),
          const SizedBox(height: 16),
        ] else if (linksState.confirmationMessage != null) ...<Widget>[
          AuthFeedbackBanner(
            key: const Key('permissions_confirmation_banner'),
            message: linksState.confirmationMessage!,
            kind: FeedbackBannerKind.success,
          ),
          const SizedBox(height: 16),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  link.caregiver.name,
                  style: theme.textTheme.titleLarge,
                ),
                if (link.caregiver.email != null &&
                    link.caregiver.email!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    link.caregiver.email!,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  'Choose which Wallet sections this caregiver can view or edit. Turning Edit on also enables View.',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        for (final item in permissions) ...<Widget>[
          Card(
            key: Key('permission_section_card_${item.section.apiValue}'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    item.section.label,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: Key('permission_view_switch_${item.section.apiValue}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text('View', style: theme.textTheme.bodyLarge),
                    value: item.canView,
                    onChanged: linksState.isSubmitting
                        ? null
                        : (bool enabled) => _updateSection(
                              item.section,
                              (SectionPermission current) =>
                                  current.withToggledView(enabled),
                            ),
                  ),
                  SwitchListTile(
                    key: Key('permission_edit_switch_${item.section.apiValue}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text('Edit', style: theme.textTheme.bodyLarge),
                    value: item.canEdit,
                    onChanged: linksState.isSubmitting
                        ? null
                        : (bool enabled) => _updateSection(
                              item.section,
                              (SectionPermission current) =>
                                  current.withToggledEdit(enabled),
                            ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('permissions_save_button'),
          onPressed: linksState.isSubmitting ? null : () => _save(link),
          child: linksState.isSubmitting
              ? const SizedBox(
                  height: 22,
                  width: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : const Text('Save Permissions'),
        ),
      ],
    );
  }
}
