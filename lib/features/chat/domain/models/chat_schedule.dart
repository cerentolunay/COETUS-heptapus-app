import 'package:cloud_firestore/cloud_firestore.dart';

class ChatSchedule {
  const ChatSchedule({
    required this.version,
    required this.proposedBy,
    required this.scheduledFor,
    required this.confirmedBy,
    required this.status,
    required this.messageId,
  });

  final int version;
  final String proposedBy, status, messageId;
  final DateTime scheduledFor;
  final List<String> confirmedBy;
  bool get confirmed => status == 'confirmed';

  static void validateTime(DateTime date, DateTime now) {
    if (!date.isAfter(now) ||
        date.isAfter(now.add(const Duration(days: 365)))) {
      throw StateError('Önümüzdeki bir yıl içinde, gelecekte bir saat seç.');
    }
  }

  factory ChatSchedule.fromMap(Map<String, dynamic> data) => ChatSchedule(
    version: (data['version'] as num).toInt(),
    proposedBy: data['proposedBy'] as String,
    scheduledFor: (data['scheduledFor'] as Timestamp).toDate(),
    confirmedBy: (data['confirmedBy'] as List).cast<String>(),
    status: data['status'] as String,
    messageId: data['messageId'] as String,
  );
}
