import 'package:coetus/features/profile/domain/models/skill_model.dart';
import 'package:flutter/material.dart';

class MutualOfferDialog extends StatefulWidget {
  const MutualOfferDialog({
    super.key,
    required this.learningSkill,
    required this.teachingOptions,
  });

  final SkillModel learningSkill;
  final List<SkillModel> teachingOptions;

  @override
  State<MutualOfferDialog> createState() => _MutualOfferDialogState();
}

class _MutualOfferDialogState extends State<MutualOfferDialog> {
  late SkillModel selected = widget.teachingOptions.first;

  @override
  Widget build(BuildContext context) {
    final skill = widget.learningSkill;
    return AlertDialog(
      title: const Text('Karşılıklı takas teklifi'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Öğreneceğin beceri · ${skill.name} (Seviye ${skill.level}/7)',
            ),
            Text('Senin katkın ${skill.level * 10} token.'),
            const SizedBox(height: 16),
            DropdownButtonFormField<SkillModel>(
              initialValue: selected,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Öğreteceğin beceri',
              ),
              items: [
                for (final option in widget.teachingOptions)
                  DropdownMenuItem(
                    value: option,
                    child: Text('${option.name} (Seviye ${option.level}/7)'),
                  ),
              ],
              onChanged: (option) {
                if (option != null) setState(() => selected = option);
              },
            ),
            const SizedBox(height: 8),
            Text('Karşı tarafın katkısı ${selected.level * 10} token.'),
            const SizedBox(height: 12),
            const Text(
              'Teklif ücretsizdir. İki katkı, karşı taraf teklifi kabul ettiğinde kilitlenir.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Vazgeç'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, selected),
          child: const Text('Teklif gönder'),
        ),
      ],
    );
  }
}
