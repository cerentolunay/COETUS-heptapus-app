import 'package:flutter/material.dart';

import '../../../../app/theme/coetus_tokens.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_schedule.dart';

String formatScheduleTime(DateTime date) {
  final local = date.toLocal();
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final hours = offset.inMinutes.abs() ~/ 60;
  final minutes = offset.inMinutes.abs() % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.day)}.${two(local.month)}.${local.year} · ${two(local.hour)}:${two(local.minute)} '
      '(UTC$sign${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')})';
}

class ChatScheduleCard extends StatelessWidget {
  const ChatScheduleCard({
    super.key,
    required this.message,
    required this.schedule,
    required this.userId,
    this.onConfirm,
    this.onChange,
  });

  final ChatMessage message;
  final ChatSchedule? schedule;
  final String userId;
  final VoidCallback? onConfirm, onChange;

  @override
  Widget build(BuildContext context) {
    final current = schedule;
    final isCurrent =
        current != null &&
        current.messageId == message.id &&
        current.version == message.scheduleVersion;
    final past = !(message.scheduledFor?.isAfter(DateTime.now()) ?? false);
    final confirmed = isCurrent && current.confirmed;
    final mine = isCurrent && current.proposedBy == userId;
    final legacy =
        message.scheduleVersion == null || message.scheduledFor == null;
    final label = legacy
        ? 'Eski zaman notu'
        : !isCurrent
        ? 'Önceki zaman önerisi'
        : confirmed
        ? 'İkiniz de onayladınız'
        : past
        ? 'Önerilen zaman geçti'
        : mine
        ? 'Karşı tarafın onayı bekleniyor'
        : 'Onayın bekleniyor';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CoetusColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: confirmed ? CoetusColors.navy : CoetusColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Takas zamanı', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Text(
            message.scheduledFor == null
                ? message.text
                : formatScheduleTime(message.scheduledFor!),
          ),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (isCurrent && !legacy) ...[
            const SizedBox(height: 8),
            const Text(
              'Tarih değişirse ikinizin de yeni tarihi onaylaması gerekir.',
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: onChange,
                  child: const Text('Değiştir'),
                ),
                if (!confirmed && !mine && !past)
                  FilledButton(
                    onPressed: onConfirm,
                    child: const Text('Onayla'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
