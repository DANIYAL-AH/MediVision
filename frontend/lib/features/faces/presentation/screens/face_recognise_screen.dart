import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/faces/application/faces_controller.dart';
import 'package:medi_vision/features/faces/data/face_camera_picker.dart';
import 'package:medi_vision/features/faces/domain/face_matcher.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';

/// UC-14 on-phone face recognition capture and result screen.
///
/// Runs matching strictly locally on the phone (`FR-37`, `SEC-07`). The result
/// allows only `possible match` (with name & relationship), `Not Recognised`
/// (never claiming the person is unsafe), or `Unable to Recognise`, and never
/// provides any link to the Health Wallet or Sign-In.
class FaceRecogniseScreen extends ConsumerStatefulWidget {
  const FaceRecogniseScreen({super.key});

  @override
  ConsumerState<FaceRecogniseScreen> createState() =>
      _FaceRecogniseScreenState();
}

class _FaceRecogniseScreenState extends ConsumerState<FaceRecogniseScreen> {
  bool _isMatching = false;
  FaceMatchResult? _result;
  String? _permissionError;

  Future<void> _captureAndRecognise() async {
    setState(() {
      _permissionError = null;
    });

    PickedImageData? picked;
    try {
      picked = await ref.read(faceCameraPickerProvider).captureFacePhoto();
    } on ImagePickPermissionException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _permissionError = error.message;
      });
      return;
    }

    if (picked == null || !mounted) {
      return;
    }

    Uint8List? capturedBytes = picked.bytes;
    picked = null;

    setState(() {
      _isMatching = true;
    });

    try {
      final result = await ref
          .read(facesControllerProvider(null).notifier)
          .recogniseOnPhone(capturedBytes);
      capturedBytes = null;
      if (!mounted) {
        return;
      }
      setState(() {
        _result = result;
        _isMatching = false;
      });
    } catch (_) {
      capturedBytes = null;
      if (!mounted) {
        return;
      }
      setState(() {
        _result = const FaceMatchResult.unableToRecognise();
        _isMatching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = _result;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Recognise a Person'),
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
                  if (_permissionError != null) ...<Widget>[
                    AuthFeedbackBanner(
                      key: const Key('face_recognise_permission_banner'),
                      message: _permissionError!,
                      kind: FeedbackBannerKind.error,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (result == null)
                    Card(
                      key: const Key('face_recognise_capture_card'),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              'Check Familiar Person',
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Take a photo on this phone to compare with your '
                              'saved familiar people. Everything stays on this phone.',
                              style: theme.textTheme.bodyLarge,
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              key: const Key('face_recognise_capture_button'),
                              onPressed:
                                  _isMatching ? null : _captureAndRecognise,
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: _isMatching
                                  ? const Text('Checking...')
                                  : const Text('Take Photo to Recognise'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    _FaceMatchResultCard(
                      result: result,
                      isMatching: _isMatching,
                      onTryAgain: _captureAndRecognise,
                      onDone: () => context.pop(),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FaceMatchResultCard extends StatelessWidget {
  const _FaceMatchResultCard({
    required this.result,
    required this.isMatching,
    required this.onTryAgain,
    required this.onDone,
  });

  final FaceMatchResult result;
  final bool isMatching;
  final VoidCallback onTryAgain;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final matched = result.matchedEnrolment;

    final Color accentColor;
    switch (result.outcome) {
      case FaceMatchOutcomeType.possibleMatch:
        accentColor = colorScheme.secondary;
        break;
      case FaceMatchOutcomeType.notRecognised:
        accentColor = colorScheme.primary;
        break;
      case FaceMatchOutcomeType.unableToRecognise:
        accentColor = colorScheme.tertiary;
        break;
    }

    return Card(
      key: const Key('face_recognise_result_card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                key: const Key('face_recognise_outcome_badge'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: accentColor),
                ),
                child: Text(
                  result.outcome.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (result.outcome == FaceMatchOutcomeType.possibleMatch &&
                matched != null) ...<Widget>[
              Text(
                matched.name,
                key: const Key('face_recognise_matched_name'),
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                matched.relationshipOrRole,
                key: const Key('face_recognise_matched_relationship'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
            ],
            Text(
              result.detailMessage,
              key: const Key('face_recognise_detail_text'),
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const Key('face_result_try_again_button'),
              onPressed: isMatching ? null : onTryAgain,
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              key: const Key('face_result_done_button'),
              onPressed: isMatching ? null : onDone,
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }
}
