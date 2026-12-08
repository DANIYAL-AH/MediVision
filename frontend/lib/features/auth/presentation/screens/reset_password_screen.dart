import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_scaffold.dart';
import 'package:medi_vision/features/auth/presentation/widgets/password_text_field.dart';

/// Enter 6-digit code and new password screen (`PUT /password-resets`).
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({
    this.initialEmail,
    super.key,
  });

  final String? initialEmail;

  @override
  ConsumerState<ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailController;
  final _codeController = TextEditingController();
  final _newPasswordController = TextEditingController();

  bool _isSubmitting = false;
  ApiError? _apiError;
  Map<String, String> _fieldErrors = const <String, String>{};

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail ?? '');
  }

  @override
  void dispose() {
    _emailController.dispose();
    _codeController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _apiError = null;
      _fieldErrors = const <String, String>{};
    });

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final email = _emailController.text.trim();
      await ref.read(authControllerProvider.notifier).confirmPasswordReset(
            email: email,
            code: _codeController.text,
            newPassword: _newPasswordController.text,
          );

      if (!mounted) {
        return;
      }

      context.go(
        Uri(
          path: AppRoutes.signIn,
          queryParameters: <String, String>{
            'email': email,
            'notice': 'Your password has been changed. Please sign in.',
          },
        ).toString(),
      );
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      final mappedFields = AuthFormValidators.extractFieldErrors(error);
      if (error.code == 'invalid_code' && !mappedFields.containsKey('code')) {
        mappedFields['code'] = error.message;
      }
      setState(() {
        _apiError = error;
        _fieldErrors = mappedFields;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  void _clearFieldError(String field) {
    if (!_fieldErrors.containsKey(field)) {
      return;
    }
    setState(() {
      final next = Map<String, String>.from(_fieldErrors)..remove(field);
      _fieldErrors = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Reset Password',
      subtitle:
          'Enter your email, the 6-digit code sent to your email, and your new password.',
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_apiError != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('reset_password_error_banner'),
                message: _apiError!.message,
                kind: FeedbackBannerKind.error,
                fieldErrors: _apiError!.fields,
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              key: const Key('reset_password_email_field'),
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              autofillHints: const <String>[AutofillHints.email],
              validator: (String? value) => AuthFormValidators.validateEmail(
                value,
                serverError: _fieldErrors['email'],
              ),
              onChanged: (_) => _clearFieldError('email'),
              decoration: InputDecoration(
                labelText: 'Email address',
                errorText: _fieldErrors['email'],
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('reset_password_code_field'),
              controller: _codeController,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              validator: (String? value) => AuthFormValidators.validateResetCode(
                value,
                serverError: _fieldErrors['code'],
              ),
              onChanged: (_) => _clearFieldError('code'),
              decoration: InputDecoration(
                labelText: '6-digit reset code',
                helperText: 'Valid for 10 minutes and can be used once.',
                helperMaxLines: 2,
                errorText: _fieldErrors['code'],
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: 16),
            PasswordTextField(
              key: const Key('reset_password_new_password_field'),
              controller: _newPasswordController,
              labelText: 'New password',
              helperText: 'Use 8 to 128 characters.',
              errorText: _fieldErrors['new_password'],
              textInputAction: TextInputAction.done,
              autofillHints: const <String>[AutofillHints.newPassword],
              validator: (String? value) =>
                  AuthFormValidators.validatePasswordPolicy(
                value,
                serverError: _fieldErrors['new_password'],
              ),
              onChanged: (_) => _clearFieldError('new_password'),
              onFieldSubmitted: (_) {
                if (!_isSubmitting) {
                  _submit();
                }
              },
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('reset_password_submit_button'),
              onPressed: _isSubmitting ? null : _submit,
              child: _isSubmitting
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Save New Password'),
            ),
            const SizedBox(height: 12),
            TextButton(
              key: const Key('reset_password_request_new_code_button'),
              onPressed: _isSubmitting
                  ? null
                  : () => context.go(AppRoutes.forgotPassword),
              child: const Text('Need a new code? Request another'),
            ),
          ],
        ),
      ),
    );
  }
}
