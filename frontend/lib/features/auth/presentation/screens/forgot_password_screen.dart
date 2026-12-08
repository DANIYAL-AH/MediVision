import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_scaffold.dart';

/// Forgot-password screen (`POST /password-resets`).
///
/// Always displays the same neutral success text so account existence is never revealed.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();

  bool _isSubmitting = false;
  String? _successMessage;
  ApiError? _apiError;
  Map<String, String> _fieldErrors = const <String, String>{};

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _apiError = null;
      _fieldErrors = const <String, String>{};
      _successMessage = null;
    });

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final message = await ref
          .read(authControllerProvider.notifier)
          .requestPasswordReset(email: _emailController.text);
      if (!mounted) {
        return;
      }
      setState(() {
        _successMessage = message;
      });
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

  void _openResetScreen() {
    final email = _emailController.text.trim();
    context.push(
      Uri(
        path: AppRoutes.resetPassword,
        queryParameters: email.isEmpty ? null : <String, String>{'email': email},
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Forgot Password',
      subtitle:
          'Enter your email address to receive a 6-digit reset code. The code is valid for 10 minutes.',
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_apiError != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('forgot_password_error_banner'),
                message: _apiError!.message,
                kind: FeedbackBannerKind.error,
                fieldErrors: _apiError!.fields,
              ),
              const SizedBox(height: 16),
            ] else if (_successMessage != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('forgot_password_success_banner'),
                message: _successMessage!,
                kind: FeedbackBannerKind.success,
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              key: const Key('forgot_password_email_field'),
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              autofillHints: const <String>[AutofillHints.email],
              validator: (String? value) => AuthFormValidators.validateEmail(
                value,
                serverError: _fieldErrors['email'],
              ),
              onChanged: (_) {
                if (_fieldErrors.containsKey('email')) {
                  setState(() {
                    _fieldErrors = Map<String, String>.from(_fieldErrors)
                      ..remove('email');
                  });
                }
              },
              onFieldSubmitted: (_) {
                if (!_isSubmitting) {
                  _submit();
                }
              },
              decoration: InputDecoration(
                labelText: 'Email address',
                errorText: _fieldErrors['email'],
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('forgot_password_submit_button'),
              onPressed: _isSubmitting ? null : _submit,
              child: _isSubmitting
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Send Reset Code'),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('forgot_password_enter_code_button'),
              onPressed: _isSubmitting ? null : _openResetScreen,
              child: const Text('Enter 6-Digit Code'),
            ),
          ],
        ),
      ),
    );
  }
}
