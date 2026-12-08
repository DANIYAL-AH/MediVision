import 'package:flutter/material.dart';

/// Shared form fields for medicine name, strength, and instructions.
class MedicineFormFields extends StatelessWidget {
  const MedicineFormFields({
    required this.nameController,
    required this.strengthController,
    required this.instructionsController,
    required this.nameFieldKey,
    required this.strengthFieldKey,
    required this.instructionsFieldKey,
    this.enabled = true,
    super.key,
  });

  final TextEditingController nameController;
  final TextEditingController strengthController;
  final TextEditingController instructionsController;
  final Key nameFieldKey;
  final Key strengthFieldKey;
  final Key instructionsFieldKey;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextFormField(
          key: nameFieldKey,
          controller: nameController,
          enabled: enabled,
          textInputAction: TextInputAction.next,
          maxLength: 200,
          validator: (String? value) {
            if ((value?.trim() ?? '').isEmpty) {
              return 'Enter the medicine name.';
            }
            return null;
          },
          decoration: const InputDecoration(
            labelText: 'Medicine name *',
            helperText: 'Required before saving or confirming',
            helperMaxLines: 3,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: strengthFieldKey,
          controller: strengthController,
          enabled: enabled,
          textInputAction: TextInputAction.next,
          maxLength: 100,
          decoration: const InputDecoration(
            labelText: 'Strength (optional)',
            helperText: 'Example: 500 mg',
            helperMaxLines: 3,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: instructionsFieldKey,
          controller: instructionsController,
          enabled: enabled,
          maxLines: 3,
          maxLength: 2000,
          decoration: const InputDecoration(
            labelText: 'Instructions (optional)',
            errorMaxLines: 3,
          ),
        ),
      ],
    );
  }
}
