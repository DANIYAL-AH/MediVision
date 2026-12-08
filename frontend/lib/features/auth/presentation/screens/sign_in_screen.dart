import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_scaffold.dart';
import 'package:medi_vision/features/auth/presentation/widgets/password_text_field.dart';

/// Sign-in screen (`POST /sessions`).
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({
    this.initialEmail,
    this.initialNotice,
    super.key,
  });

  final String? initialEmail;
  final String? initialNotice;

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailController;
  final _passwordController = TextEditingController();

  bool _isSubmitting = false;
  ApiError? _apiError;
  Map<String, String> _fieldErrors = const <String, String>{};
  String? _noticeMessage;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail ?? '');
    _noticeMessage = widget.initialNotice;
  }

  @override
  void didUpdateWidget(covariant SignInScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialNotice != oldWidget.initialNotice &&
        widget.initialNotice != null) {
      _noticeMessage = widget.initialNotice;
    }
    if (widget.initialEmail != oldWidget.initialEmail &&
        widget.initialEmail != null &&
        _emailController.text.isEmpty) {
      _emailController.text = widget.initialEmail!;
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _apiError = null;
      _fieldErrors = const <String, String>{};
      _noticeMessage = null;
    });
    ref.read(authControllerProvider.notifier).clearNotice();

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      await ref.read(authControllerProvider.notifier).signIn(
            email: _emailController.text,
            password: _passwordController.text,
          );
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
    final authNotice = ref.watch(
      authControllerProvider.select((AuthState state) => state.noticeMessage),
    );
    final effectiveNotice = _noticeMessage ?? authNotice;

    return AuthScaffold(
      title: 'Sign In',
      subtitle: 'Enter your email address and password to continue.',
      showBackButton: false,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_apiError != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('sign_in_error_banner'),
                message: _apiError!.message,
                kind: FeedbackBannerKind.error,
                fieldErrors: _apiError!.fields,
              ),
              const SizedBox(height: 16),
            ] else if (effectiveNotice != null &&
                effectiveNotice.isNotEmpty) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('sign_in_notice_banner'),
                message: effectiveNotice,
                kind: FeedbackBannerKind.info,
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              key: const Key('sign_in_email_field'),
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
            PasswordTextField(
              key: const Key('sign_in_password_field'),
              controller: _passwordController,
              labelText: 'Password',
              errorText: _fieldErrors['password'],
              textInputAction: TextInputAction.done,
              validator: (String? value) =>
                  AuthFormValidators.validatePasswordRequired(
                value,
                serverError: _fieldErrors['password'],
              ),
              onChanged: (_) => _clearFieldError('password'),
              onFieldSubmitted: (_) {
                if (!_isSubmitting) {
                  _submit();
                }
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('sign_in_forgot_password_button'),
                onPressed: _isSubmitting
                    ? null
                    : () => context.push(AppRoutes.forgotPassword),
                child: const Text('Forgot password?'),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('sign_in_submit_button'),
              onPressed: _isSubmitting ? null : _submit,
              child: _isSubmitting
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Sign In'),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('sign_in_to_register_button'),
              onPressed:
                  _isSubmitting ? null : () => context.push(AppRoutes.register),
              child: const Text('Create Account'),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              key: const Key('sign_in_pair_phone_button'),
              onPressed: _isSubmitting
                  ? null
                  : () => context.push(AppRoutes.pairPhone),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Pair Patient Phone with Code'),
            ),
          ],
        ),
      ),
    );
  }
}
