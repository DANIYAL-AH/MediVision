import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_scaffold.dart';

/// Public passwordless pairing screen (`POST /pairings`) for caregiver-created phones.
///
/// Camera permission is requested ONLY if the user taps "Scan QR Code" to open
/// [QrScannerScreen].
class PairPhoneScreen extends ConsumerStatefulWidget {
  const PairPhoneScreen({super.key});

  @override
  ConsumerState<PairPhoneScreen> createState() => _PairPhoneScreenState();
}

class _PairPhoneScreenState extends ConsumerState<PairPhoneScreen> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();

  bool _isSubmitting = false;
  ApiError? _apiError;
  Map<String, String> _fieldErrors = const <String, String>{};

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _apiError = null;
      _fieldErrors = const <String, String>{};
    });
    ref.read(authControllerProvider.notifier).clearNotice();

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      await ref
          .read(authControllerProvider.notifier)
          .pairPhone(code: _codeController.text);
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _apiError = error;
        _fieldErrors = AuthFormValidators.extractFieldErrors(error);
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> _scanQrCode() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (BuildContext context) => const QrScannerScreen(),
      ),
    );
    if (scanned == null || scanned.trim().isEmpty || !mounted) {
      return;
    }
    _codeController.text = scanned.trim();
    await _submit();
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final notice = authState.noticeMessage;

    return AuthScaffold(
      title: 'Pair Patient Phone',
      subtitle:
          'Scan the QR code or enter the pairing code shown on your caregiver\'s phone.',
      showBackButton: !authState.openPairingOnUnauthenticated,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_apiError != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('pair_phone_error_banner'),
                message: _apiError!.message,
                kind: FeedbackBannerKind.error,
                fieldErrors: _apiError!.fields,
              ),
              const SizedBox(height: 16),
            ] else if (notice != null && notice.isNotEmpty) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('pair_phone_notice_banner'),
                message: notice,
                kind: FeedbackBannerKind.info,
              ),
              const SizedBox(height: 16),
            ],
            OutlinedButton.icon(
              key: const Key('pair_phone_scan_qr_button'),
              onPressed: _isSubmitting ? null : _scanQrCode,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan QR Code'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('pair_phone_code_field'),
              controller: _codeController,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              validator: (String? value) {
                final normalized = (value ?? '')
                    .trim()
                    .replaceAll('-', '')
                    .replaceAll(' ', '');
                if (normalized.isEmpty) {
                  return 'Please enter the pairing code.';
                }
                if (normalized.length < 4 || normalized.length > 20) {
                  return 'Please enter a valid pairing code.';
                }
                return _fieldErrors['code'];
              },
              onChanged: (_) {
                if (_fieldErrors.containsKey('code')) {
                  setState(() {
                    _fieldErrors = Map<String, String>.from(_fieldErrors)
                      ..remove('code');
                  });
                }
              },
              onFieldSubmitted: (_) {
                if (!_isSubmitting) {
                  _submit();
                }
              },
              decoration: InputDecoration(
                labelText: 'Pairing code',
                helperText: 'Characters omit 0, O, 1, and I.',
                helperMaxLines: 2,
                errorText: _fieldErrors['code'],
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('pair_phone_submit_button'),
              onPressed: _isSubmitting ? null : _submit,
              child: _isSubmitting
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Pair Phone'),
            ),
            const SizedBox(height: 12),
            TextButton(
              key: const Key('pair_phone_use_email_button'),
              onPressed: _isSubmitting
                  ? null
                  : () async {
                      await ref
                          .read(authControllerProvider.notifier)
                          .exitPairedMode();
                      if (context.mounted) {
                        context.go(AppRoutes.signIn);
                      }
                    },
              child: const Text('Sign in with email instead'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dedicated QR scanner view.
///
/// Only mounted when the user explicitly taps "Scan QR Code", ensuring camera
/// permission is requested only when scanning.
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  late final MobileScannerController _controller;
  bool _handled = false;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      formats: const <BarcodeFormat>[BarcodeFormat.qrCode],
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) {
      return;
    }
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (raw != null && raw.isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(raw);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Pairing QR Code'),
      ),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Expanded(
              child: MobileScanner(
                controller: _controller,
                onDetect: _onDetect,
                errorBuilder: (
                  BuildContext context,
                  MobileScannerException error,
                ) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.videocam_off_outlined,
                            size: 48,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Camera access is needed to scan the QR code. '
                            'You can allow camera access in settings or enter the code manually.',
                            style: theme.textTheme.bodyLarge,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Enter Code Manually'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Point the camera at the QR code on the caregiver\'s screen.',
                style: theme.textTheme.bodyLarge,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
