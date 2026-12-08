import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';

/// Shared accessible shell frame for separate Patient and Caregiver home screens (FR-40).
class RoleHomeShell extends ConsumerStatefulWidget {
  const RoleHomeShell({
    required this.roleTitle,
    required this.roleBadge,
    required this.emptyDescription,
    required this.signOutButtonKey,
    this.primaryActions = const <Widget>[],
    this.extraSections = const <Widget>[],
    this.user,
    super.key,
  });

  final String roleTitle;
  final String roleBadge;
  final String emptyDescription;
  final Key signOutButtonKey;
  final List<Widget> primaryActions;
  final List<Widget> extraSections;
  final AuthUser? user;

  @override
  ConsumerState<RoleHomeShell> createState() => _RoleHomeShellState();
}

class _RoleHomeShellState extends ConsumerState<RoleHomeShell> {
  bool _signingOut = false;

  Future<void> _signOut() async {
    setState(() {
      _signingOut = true;
    });
    try {
      await ref.read(authControllerProvider.notifier).signOut();
    } finally {
      if (mounted) {
        setState(() {
          _signingOut = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final userName = widget.user?.name.trim();

    return Scaffold(
      appBar: AppBar(
        title: const Text(AppConfig.appTitle),
        actions: <Widget>[
          IconButton(
            key: const Key('home_settings_appbar_button'),
            tooltip: 'Settings',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => context.push(AppRoutes.settings),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: colorScheme.primary),
                          ),
                          child: Text(
                            widget.roleBadge,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        widget.roleTitle,
                        style: theme.textTheme.headlineSmall,
                      ),
                      if (userName != null && userName.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 8),
                        Text(
                          'Signed in as $userName',
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                      const SizedBox(height: 12),
                      Text(
                        widget.emptyDescription,
                        style: theme.textTheme.bodyLarge,
                      ),
                      const SizedBox(height: 24),
                      for (final action in widget.primaryActions) ...<Widget>[
                        action,
                        const SizedBox(height: 12),
                      ],
                      for (final section in widget.extraSections) ...<Widget>[
                        section,
                        const SizedBox(height: 12),
                      ],
                      OutlinedButton.icon(
                        key: const Key('home_settings_button'),
                        onPressed: () => context.push(AppRoutes.settings),
                        icon: const Icon(Icons.settings_outlined),
                        label: const Text('Settings'),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: widget.signOutButtonKey,
                        onPressed: _signingOut ? null : _signOut,
                        icon: _signingOut
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.logout),
                        label: const Text('Sign Out'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
