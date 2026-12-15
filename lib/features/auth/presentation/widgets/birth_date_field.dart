import 'package:flutter/material.dart';
import '../../domain/age_policy.dart';

class BirthDateField extends StatelessWidget {
  const BirthDateField({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });
  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => FormField<DateTime>(
    key: const ValueKey('birth-date-field'),
    initialValue: value,
    validator: (date) => AgePolicy.error(date),
    builder: (field) => InkWell(
      onTap: !enabled
          ? null
          : () async {
              final today = AgePolicy.today();
              final picked = await showDatePicker(
                context: context,
                initialDate:
                    field.value ??
                    DateTime(
                      today.year - AgePolicy.minimumAge,
                      today.month,
                      today.day,
                    ),
                firstDate: DateTime(1900),
                lastDate: DateTime(today.year, today.month, today.day),
                helpText: 'Doğum tarihini seç',
                cancelText: 'Vazgeç',
                confirmText: 'Seç',
              );
              if (picked == null || !context.mounted) return;
              final date = DateTime.utc(picked.year, picked.month, picked.day);
              field.didChange(date);
              onChanged(date);
              field.validate();
            },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: 'Doğum tarihi',
          prefixIcon: const Icon(Icons.cake_outlined),
          errorText: field.errorText,
          errorMaxLines: 3,
          helperText:
              'Coetus ${AgePolicy.minimumAge} yaş ve üzeri içindir. Bu bir kimlik doğrulaması değildir.',
          helperMaxLines: 3,
          enabled: enabled,
        ),
        child: Text(
          field.value == null
              ? 'Gün / Ay / Yıl'
              : '${field.value!.day.toString().padLeft(2, '0')}.${field.value!.month.toString().padLeft(2, '0')}.${field.value!.year}',
        ),
      ),
    ),
  );
}
