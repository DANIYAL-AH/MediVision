import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:medi_vision/app/router.dart';
import 'package:medi_vision/core/network/api_error.dart';
import 'package:medi_vision/features/auth/application/auth_controller.dart';
import 'package:medi_vision/features/auth/domain/auth_models.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_feedback_banner.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_form_validators.dart';
import 'package:medi_vision/features/auth/presentation/widgets/auth_scaffold.dart';
import 'package:medi_vision/features/auth/presentation/widgets/password_text_field.dart';

/// Registration screen (`POST /accounts`) with explicit Patient/Caregiver role choice.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  UserRole _selectedRole = UserRole.patient;
  bool _isSubmitting = false;
  ApiError? _apiError;
  Map<String, String> _fieldErrors = const <String, String>{};

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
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
      await ref.read(authControllerProvider.notifier).register(
            role: _selectedRole,
            name: _nameController.text,
            email: email,
            password: _passwordController.text,
          );

      if (!mounted) {
        return;
      }

      context.go(
        Uri(
          path: AppRoutes.signIn,
          queryParameters: <String, String>{
            'email': email,
            'notice': 'Account created. Please sign in.',
          },
        ).toString(),
      );
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      final mappedFields = AuthFormValidators.extractFieldErrors(error);
      if (error.code == 'email_taken' && !mappedFields.containsKey('email')) {
        mappedFields['email'] = error.message;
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
    final theme = Theme.of(context);

    return AuthScaffold(
      title: 'Create Account',
      subtitle: 'Choose your role and enter your account details.',
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_apiError != null) ...<Widget>[
              AuthFeedbackBanner(
                key: const Key('register_error_banner'),
                message: _apiError!.message,
                kind: FeedbackBannerKind.error,
                fieldErrors: _apiError!.fields,
              ),
              const SizedBox(height: 16),
            ],
            Text(
              'I am registering as a:',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            _RoleChoiceCard(
              key: const Key('role_option_patient'),
              role: UserRole.patient,
              description: 'Manage my own health wallet, medicines, and reminders.',
              selected: _selectedRole == UserRole.patient,
              onTap: _isSubmitting
                  ? null
                  : () => setState(() => _selectedRole = UserRole.patient),
            ),
            const SizedBox(height: 10),
            _RoleChoiceCard(
              key: const Key('role_option_caregiver'),
              role: UserRole.caregiver,
              description: 'Support linked patients and manage caregiver profiles.',
              selected: _selectedRole == UserRole.caregiver,
              onTap: _isSubmitting
                  ? null
                  : () => setState(() => _selectedRole = UserRole.caregiver),
            ),
            const SizedBox(height: 20),
            TextFormField(
              key: const Key('register_name_field'),
              controller: _nameController,
              textInputAction: TextInputAction.next,
              textCapitalization: TextCapitalization.words,
              autofillHints: const <String>[AutofillHints.name],
              validator: (String? value) => AuthFormValidators.validateName(
                value,
                serverError: _fieldErrors['name'],
              ),
              onChanged: (_) => _clearFieldError('name'),
              decoration: InputDecoration(
                labelText: 'Full name',
                errorText: _fieldErrors['name'],
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('register_email_field'),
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
              key: const Key('register_password_field'),
              controller: _passwordController,
              labelText: 'Password',
              helperText: 'Use 8 to 128 characters.',
              errorText: _fieldErrors['password'],
              textInputAction: TextInputAction.done,
              autofillHints: const <String>[AutofillHints.newPassword],
              validator: (String? value) =>
                  AuthFormValidators.validatePasswordPolicy(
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
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('register_submit_button'),
              onPressed: _isSubmitting ? null : _submit,
              child: _isSubmitting
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Create Account'),
            ),
            const SizedBox(height: 12),
            TextButton(
              key: const Key('register_to_sign_in_button'),
              onPressed: _isSubmitting ? null : () => context.go(AppRoutes.signIn),
              child: const Text('Already have an account? Sign In'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleChoiceCard extends StatelessWidget {
  const _RoleChoiceCard({
    required this.role,
    required this.description,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final UserRole role;
  final String description;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Semantics(
      selected: selected,
      button: true,
      label: '${role.label}. $description',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primary.withValues(alpha: 0.08)
                : colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? colorScheme.primary : colorScheme.outline,
              width: selected ? 2.5 : 1.5,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: selected ? colorScheme.primary : colorScheme.onSurface,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      role.label,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
