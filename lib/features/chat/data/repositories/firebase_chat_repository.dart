import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_thread.dart';
import '../../domain/models/chat_schedule.dart';
import '../../domain/repositories/chat_repository.dart';

class FirebaseChatRepository implements ChatRepository {
  FirebaseChatRepository({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;
  final _participantNames = <String, Future<String>>{};

  @override
  Stream<ChatSchedule?> streamSchedule(String chatId) => _firestore
      .doc('chats/$chatId/schedule/current')
      .snapshots()
      .map((doc) => doc.exists ? ChatSchedule.fromMap(doc.data()!) : null);

  Future<Map<String, dynamic>> _activeScheduleChat(
    Transaction tx,
    String chatId,
    String userId,
  ) async {
    final chat = (await tx.get(_firestore.doc('chats/$chatId'))).data();
    if (chat == null ||
        !(chat['participants'] as List).contains(userId) ||
        chat['sessionId'] != chatId) {
      throw StateError(
        'Zaman önerisi için kabul edilmiş karşılıklı takas gerekli.',
      );
    }
    final session = (await tx.get(
      _firestore.doc('sessions/${chat['sessionId']}'),
    )).data();
    final participants = (chat['participants'] as List).cast<String>().toSet();
    if (session == null ||
        session['schemaVersion'] != 2 ||
        session['funded'] != true ||
        session['status'] != 'active' ||
        participants.length != 2 ||
        !(session['participants'] as List).toSet().containsAll(participants) ||
        (session['participants'] as List).length != 2) {
      throw StateError(
        'Yalnızca aktif karşılıklı takas için zaman belirlenebilir.',
      );
    }
    return chat;
  }

  @override
  Future<void> proposeSchedule(
    String chatId,
    String userId,
    DateTime date, {
    required int expectedVersion,
  }) async {
    ChatSchedule.validateTime(date, DateTime.now());
    final chatRef = _firestore.doc('chats/$chatId');
    final ref = chatRef.collection('schedule').doc('current');
    final message = chatRef.collection('messages').doc();
    await _firestore.runTransaction((tx) async {
      final chat = await _activeScheduleChat(tx, chatId, userId);
      final current = (await tx.get(ref)).data();
      if ((current?['version'] ?? 0) != expectedVersion) {
        throw StateError(
          'Zaman önerisi değişti. Güncel öneriyi kontrol edip tekrar dene.',
        );
      }
      if (current?['scheduledFor'] == Timestamp.fromDate(date)) {
        throw StateError('Farklı bir tarih veya saat seç.');
      }
      final version = expectedVersion + 1, now = FieldValue.serverTimestamp();
      const text = 'Yeni takas zamanı önerildi.';
      tx.set(ref, {
        'version': version,
        'proposedBy': userId,
        'scheduledFor': Timestamp.fromDate(date),
        'confirmedBy': [userId],
        'status': 'pending',
        'messageId': message.id,
        'proposedAt': now,
        'updatedAt': now,
      });
      tx.set(message, {
        'id': message.id,
        'senderId': userId,
        'text': text,
        'type': 'schedule',
        'scheduleVersion': version,
        'scheduledFor': Timestamp.fromDate(date),
        'readBy': [userId],
        'createdAt': now,
      });
      tx.update(chatRef, {
        'lastMessage': text,
        'lastSenderId': userId,
        'lastMessageAt': now,
        'updatedAt': now,
      });
      _scheduleNotification(tx, chatId, chat, userId, version, false);
    });
  }

  @override
  Future<void> confirmSchedule(
    String chatId,
    String userId,
    int version,
  ) async {
    final ref = _firestore.doc('chats/$chatId/schedule/current');
    try {
      await _firestore.runTransaction((tx) async {
        final chat = await _activeScheduleChat(tx, chatId, userId);
        final data = (await tx.get(ref)).data();
        if (data == null || data['version'] != version) {
          throw StateError('Zaman önerisi değişti. Eski öneri onaylanamaz.');
        }
        final schedule = ChatSchedule.fromMap(data);
        if (schedule.confirmed) return;
        if (schedule.proposedBy == userId) {
          throw StateError('Karşı tarafın onayı bekleniyor.');
        }
        ChatSchedule.validateTime(schedule.scheduledFor, DateTime.now());
        tx.update(ref, {
          'confirmedBy': [...schedule.confirmedBy, userId],
          'status': 'confirmed',
          'updatedAt': FieldValue.serverTimestamp(),
        });
        _scheduleNotification(tx, chatId, chat, userId, version, true);
      });
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied' && error.code != 'aborted') rethrow;
      // Concurrent confirmations may be authorized after the first one commits.
      // A server read acknowledges only this exact, already approved version.
      final data = (await ref.get(
        const GetOptions(source: Source.server),
      )).data();
      if (data != null &&
          data['version'] == version &&
          data['status'] == 'confirmed' &&
          (data['confirmedBy'] as List).contains(userId)) {
        return;
      }
      rethrow;
    }
  }

  void _scheduleNotification(
    Transaction tx,
    String chatId,
    Map<String, dynamic> chat,
    String userId,
    int version,
    bool confirmed,
  ) {
    for (final other in (chat['participants'] as List).where(
      (id) => id != userId,
    )) {
      tx.set(
        _firestore.doc(
          'notifications/schedule_${chatId}_${version}_${confirmed ? 'confirmed' : 'proposed'}_$other',
        ),
        {
          'userId': other,
          'senderId': userId,
          'type': 'new_message',
          'title': confirmed ? 'Takas zamanı onaylandı' : 'Yeni zaman önerisi',
          'message': confirmed
              ? 'İkinizin de onayladığı zamanı sohbette görebilirsin.'
              : 'Önerilen zamanı sohbette onaylayabilir veya değiştirebilirsin.',
          'targetRoute': '/chat-detail',
          'targetId': chatId,
          'read': false,
          'createdAt': FieldValue.serverTimestamp(),
        },
      );
    }
  }

  @override
  Stream<ChatThread?> streamChat(String chatId, String userId) => _firestore
      .collection('chats')
      .doc(chatId)
      .snapshots()
      .asyncMap((snapshot) async {
        if (!snapshot.exists) return null;
        final chat = ChatThread.fromFirestore(snapshot);
        if (!chat.participants.contains(userId)) return null;
        return (await _enrichMissingParticipantNames([chat])).single;
      });

  @override
  Stream<List<ChatThread>> streamUserChats(String userId) {
    return _firestore
        .collection('chats')
        .where('participants', arrayContains: userId)
        .snapshots()
        .asyncMap((snapshot) async {
          final chats = snapshot.docs.map(ChatThread.fromFirestore).toList();
          final enrichedChats = await _enrichMissingParticipantNames(chats);
          enrichedChats.sort((a, b) {
            final aDate = a.updatedAt ?? a.lastMessageAt ?? DateTime(0);
            final bDate = b.updatedAt ?? b.lastMessageAt ?? DateTime(0);
            return bDate.compareTo(aDate);
          });
          return enrichedChats;
        });
  }

  @override
  Stream<List<ChatMessage>> streamMessages(String chatId) {
    return _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .orderBy('createdAt')
        .snapshots()
        .map(
          (snapshot) => snapshot.docs.map(ChatMessage.fromFirestore).toList(),
        );
  }

  @override
  Future<void> sendMessage(String chatId, String senderId, String text) async {
    final trimmedText = text.trim();
    if (trimmedText.isEmpty) return;

    final chatRef = _firestore.collection('chats').doc(chatId);
    final messageRef = chatRef.collection('messages').doc();

    await _firestore.runTransaction((transaction) async {
      final chatSnapshot = await transaction.get(chatRef);
      if (!chatSnapshot.exists) {
        throw StateError('Sohbet bulunamadı.');
      }

      final chat = ChatThread.fromFirestore(chatSnapshot);
      if (!chat.participants.contains(senderId)) {
        throw StateError(
          'Bu sohbete yalnızca katılımcılar mesaj gönderebilir.',
        );
      }

      final now = FieldValue.serverTimestamp();

      transaction.set(messageRef, {
        'id': messageRef.id,
        'senderId': senderId,
        'text': trimmedText,
        'type': ChatMessageType.text.name,
        'readBy': [senderId],
        'createdAt': now,
      });

      transaction.set(chatRef, {
        'id': chatId,
        'lastMessage': trimmedText,
        'lastSenderId': senderId,
        'lastMessageAt': now,
        'updatedAt': now,
      }, SetOptions(merge: true));

      for (final receiverId in chat.participants.where(
        (participantId) => participantId != senderId,
      )) {
        final notificationRef = _firestore.collection('notifications').doc();
        transaction.set(notificationRef, {
          'id': notificationRef.id,
          'userId': receiverId,
          'senderId': senderId,
          'type': 'new_message',
          'title': 'Yeni mesaj',
          'message': trimmedText,
          'targetRoute': '/chat-detail',
          'targetId': chatId,
          'matchId': chat.matchId,
          'sessionId': chat.sessionId,
          'read': false,
          'createdAt': now,
        });
      }
    });
  }

  @override
  Future<void> markMessagesAsRead(String chatId, String userId) async {
    final messages = await _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .get();

    final batch = _firestore.batch();
    for (final doc in messages.docs) {
      final message = ChatMessage.fromFirestore(doc);
      if (!message.readBy.contains(userId)) {
        batch.set(doc.reference, {
          'readBy': FieldValue.arrayUnion([userId]),
        }, SetOptions(merge: true));
      }
    }

    await batch.commit();
  }

  Future<List<ChatThread>> _enrichMissingParticipantNames(
    List<ChatThread> chats,
  ) async {
    final missingUserIds = chats
        .expand((chat) => chat.participants)
        .where(
          (userId) =>
              userId.trim().isNotEmpty &&
              chats.any(
                (chat) =>
                    chat.participants.contains(userId) &&
                    (chat.participantNames[userId]?.trim().isEmpty ?? true),
              ),
        )
        .toSet();

    if (missingUserIds.isEmpty) return chats;

    final fetchedNames = <String, String>{};
    for (final userId in missingUserIds) {
      String name;
      try {
        name = await _participantNames.putIfAbsent(userId, () async {
          final snapshot = await _firestore
              .collection('users')
              .doc(userId)
              .get();
          final data = snapshot.data();
          return data?['displayName'] as String? ??
              data?['name'] as String? ??
              '';
        });
      } catch (_) {
        _participantNames.remove(userId);
        rethrow;
      }
      if (name.trim().isNotEmpty) {
        fetchedNames[userId] = name.trim();
      }
    }

    if (fetchedNames.isEmpty) return chats;

    return chats.map((chat) {
      final names = <String, String>{
        ...chat.participantNames,
        for (final userId in chat.participants)
          if (fetchedNames[userId] != null &&
              (chat.participantNames[userId]?.trim().isEmpty ?? true))
            userId: fetchedNames[userId]!,
      };
      return chat.copyWith(participantNames: names);
    }).toList();
  }
}
