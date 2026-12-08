import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_scaffold.dart';

/// Entry screen when no refresh token is stored on launch.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AuthScaffold(
      title: AppConfig.appTitle,
      subtitle:
          'Personal health wallet, medicine reminders, and familiar person support.',
      showBackButton: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            'Sign in to your account or create a new Patient or Caregiver account.',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('welcome_sign_in_button'),
            onPressed: () => context.push(AppRoutes.signIn),
            child: const Text('Sign In'),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            key: const Key('welcome_register_button'),
            onPressed: () => context.push(AppRoutes.register),
            child: const Text('Create Account'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('welcome_pair_phone_button'),
            onPressed: () => context.push(AppRoutes.pairPhone),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Pair Patient Phone'),
          ),
        ],
      ),
    );
  }
}
