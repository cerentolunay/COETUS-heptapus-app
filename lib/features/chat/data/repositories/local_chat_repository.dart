import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_thread.dart';
import '../../domain/repositories/chat_repository.dart';
import '../../domain/models/chat_schedule.dart';

class LocalChatRepository implements ChatRepository {
  const LocalChatRepository();

  @override
  Stream<ChatSchedule?> streamSchedule(String chatId) => Stream.value(null);
  @override
  Future<void> proposeSchedule(
    String chatId,
    String userId,
    DateTime date, {
    required int expectedVersion,
  }) async {
    throw StateError('Zaman önerisi için etkin bir takas gerekli.');
  }

  @override
  Future<void> confirmSchedule(
    String chatId,
    String userId,
    int version,
  ) async {
    throw StateError('Onaylanacak zaman önerisi bulunamadı.');
  }

  @override
  Stream<ChatThread?> streamChat(String chatId, String userId) =>
      streamUserChats(
        userId,
      ).map((chats) => chats.where((c) => c.id == chatId).firstOrNull);

  @override
  Stream<List<ChatThread>> streamUserChats(String userId) {
    return Stream.value(const []);
  }

  @override
  Stream<List<ChatMessage>> streamMessages(String chatId) {
    return Stream.value(const []);
  }

  @override
  Future<void> sendMessage(String chatId, String senderId, String text) async {}

  @override
  Future<void> markMessagesAsRead(String chatId, String userId) async {}
}
