import 'package:cloud_firestore/cloud_firestore.dart';

enum MutualAction { complete, cancel, dispute, remind, expire }

class MutualExchange {
  const MutualExchange({
    required this.participants,
    required this.deposits,
    required this.status,
    this.taughtNames = const {},
    this.levels = const {},
    this.completionVotes = const [],
    this.cancellationVotes = const [],
    this.completionRequestedAt,
    this.remindedAt,
    this.disputedBy,
    this.disputeReason = '',
  });
  static const reminderDelay = Duration(hours: 24);
  static const responseWindow = Duration(hours: 72);
  final List<String> participants, completionVotes, cancellationVotes;
  final Map<String, int> deposits;
  final Map<String, String> taughtNames;
  final Map<String, int> levels;
  final String status;
  final DateTime? completionRequestedAt, remindedAt;
  final String? disputedBy;
  final String disputeReason;

  ({String name, int? level})? skillTaughtBy(String userId) {
    final name = taughtNames[userId];
    return name == null ? null : (name: name, level: levels[userId]);
  }

  bool get terminal =>
      ['completed', 'cancelled', 'expired', 'dispute_closed'].contains(status);
  bool get waiting =>
      status == 'active' &&
      completionVotes.length == 1 &&
      cancellationVotes.isEmpty &&
      disputedBy == null;

  bool canDispute(String userId) =>
      status == 'active' &&
      disputedBy == null &&
      participants.contains(userId) &&
      (completionVotes.isEmpty ||
          (waiting && !completionVotes.contains(userId)));

  bool dueForReminder(DateTime now) =>
      waiting &&
      remindedAt == null &&
      completionRequestedAt != null &&
      !now.isBefore(completionRequestedAt!.add(reminderDelay)) &&
      !dueForExpiry(now);
  bool dueForExpiry(DateTime now) =>
      waiting &&
      completionRequestedAt != null &&
      !now.isBefore(completionRequestedAt!.add(responseWindow));
  factory MutualExchange.fromMap(Map<String, dynamic> data) {
    DateTime? date(Object? value) => value is Timestamp
        ? value.toDate()
        : value is DateTime
        ? value
        : null;
    List<String> list(String key) =>
        (data[key] as List? ?? []).whereType<String>().toList();
    Map<String, T> map<T>(String key) => {
      for (final entry in (data[key] as Map? ?? const {}).entries)
        if (entry.key is String && entry.value is T)
          entry.key as String: entry.value as T,
    };
    return MutualExchange(
      participants: list('participants'),
      deposits: Map<String, dynamic>.from(
        data['deposits'] as Map? ?? {},
      ).map((k, v) => MapEntry(k, (v as num).toInt())),
      status: data['status'] as String? ?? 'requested',
      taughtNames: map<String>('taughtNames'),
      levels: map<int>('levels'),
      completionVotes: list('completionVotes'),
      cancellationVotes: list('cancellationVotes'),
      completionRequestedAt: date(data['completionRequestedAt']),
      remindedAt: date(data['remindedAt']),
      disputedBy: data['disputedBy'] as String?,
      disputeReason: data['disputeReason'] as String? ?? '',
    );
  }
}
