import 'package:flutter/material.dart';

import 'package:medi_vision/core/network/api_error.dart';

enum FeedbackBannerKind {
  error,
  success,
  info,
}

/// High-visibility confirmation or error banner (FR-41).
class AuthFeedbackBanner extends StatelessWidget {
  const AuthFeedbackBanner({
    required this.message,
    required this.kind,
    this.fieldErrors = const <ApiValidationField>[],
    super.key,
  });

  final String message;
  final FeedbackBannerKind kind;
  final List<ApiValidationField> fieldErrors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final Color borderColor;
    final Color backgroundColor;
    final Color foregroundColor;
    final IconData icon;

    switch (kind) {
      case FeedbackBannerKind.error:
        borderColor = colorScheme.error;
        backgroundColor = colorScheme.error.withValues(alpha: 0.08);
        foregroundColor = colorScheme.error;
        icon = Icons.error_outline;
      case FeedbackBannerKind.success:
        borderColor = colorScheme.secondary;
        backgroundColor = colorScheme.secondary.withValues(alpha: 0.08);
        foregroundColor = colorScheme.secondary;
        icon = Icons.check_circle_outline;
      case FeedbackBannerKind.info:
        borderColor = colorScheme.primary;
        backgroundColor = colorScheme.primary.withValues(alpha: 0.08);
        foregroundColor = colorScheme.primary;
        icon = Icons.info_outline;
    }

    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor, width: 1.5),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, color: foregroundColor, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    message,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (fieldErrors.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    for (final fieldError in fieldErrors)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• ${cleanValidationMessage(fieldError.message)}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Removes Pydantic's `"Value error, "` prefix so messages read cleanly.
String cleanValidationMessage(String rawMessage) {
  const prefix = 'Value error, ';
  if (rawMessage.startsWith(prefix)) {
    return rawMessage.substring(prefix.length);
  }
  return rawMessage;
}
