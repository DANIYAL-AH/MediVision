import 'package:flutter/material.dart';

import 'package:medi_vision/core/config/app_config.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_scaffold.dart';

/// Shown briefly on app launch while checking stored tokens via `POST /sessions/refresh`.
class StartupScreen extends StatelessWidget {
  const StartupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AuthScaffold(
      title: AppConfig.appTitle,
      subtitle: 'Checking your session...',
      showBackButton: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(height: 8),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            'Please wait a moment.',
            style: theme.textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
