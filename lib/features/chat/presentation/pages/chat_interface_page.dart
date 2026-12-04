import '../../domain/conversation_heart.dart';
import '../../domain/models/chat_schedule.dart';
import '../widgets/chat_schedule_card.dart';
import 'package:coetus/features/safety/safety_repository.dart';
import 'package:coetus/features/safety/presentation/safety_widgets.dart';
import '../widgets/conversation_heart.dart';
import 'package:coetus/preview/preview_mode.dart';
import 'package:coetus/widgets/coetus_mascot.dart';
import 'package:coetus/app/theme/coetus_tokens.dart';
import 'package:coetus/features/chat/data/repositories/chat_repository_factory.dart';
import 'package:coetus/features/chat/domain/models/chat_message.dart';
import 'package:coetus/features/chat/domain/models/chat_thread.dart';
import 'package:coetus/features/chat/domain/repositories/chat_repository.dart';
import 'package:coetus/widgets/coetus_widgets.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class ChatInterfacePage extends StatefulWidget {
  const ChatInterfacePage({super.key, this.chatId, this.repository});

  final String? chatId;
  final ChatRepository? repository;

  @override
  State<ChatInterfacePage> createState() => _ChatInterfacePageState();
}

class _ChatInterfacePageState extends State<ChatInterfacePage> {
  final TextEditingController _messageController = TextEditingController();
  late final ChatRepository _repository =
      widget.repository ?? ChatRepositoryFactory.create();
  Stream<ChatThread?>? _threadStream;
  Stream<List<ChatMessage>>? _messageStream;
  Stream<ChatSchedule?>? _scheduleStream;
  bool _scheduleBusy = false;
  late final _safetyStream = SafetyRepository.instance.watchState();
  String? _streamChatId, _streamUserId;

  String? get _userId => (PreviewMode.enabled
      ? PreviewMode.userId
      : FirebaseAuth.instance.currentUser?.uid);

  Future<void> _sendMessage() async {
    final chatId = widget.chatId;
    final userId = _userId;

    final text = _messageController.text.trim();
    if (chatId == null || userId == null || text.isEmpty) return;

    _messageController.clear();
    try {
      await _repository.sendMessage(chatId, userId, text);
    } catch (error) {
      _messageController.text = text;
      _showSnack('Mesaj gönderilemedi: ${safetyError(error)}');
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changeSchedule(ChatSchedule? current) async {
    if (_scheduleBusy) return;
    final chatId = widget.chatId, userId = _userId;
    if (chatId == null || userId == null) return;
    final expectedVersion = current?.version ?? 0;
    setState(() => _scheduleBusy = true);
    try {
      final now = DateTime.now();
      final initial = current?.scheduledFor.toLocal();
      final date = await showDatePicker(
        context: context,
        helpText: 'Takas günü',
        cancelText: 'Vazgeç',
        confirmText: 'Devam',
        initialDate: initial != null && initial.isAfter(now) ? initial : now,
        firstDate: DateUtils.dateOnly(now),
        lastDate: now.add(const Duration(days: 365)),
      );
      if (date == null || !mounted) return;
      final time = await showTimePicker(
        context: context,
        helpText: 'Takas saati',
        cancelText: 'Vazgeç',
        confirmText: 'Devam',
        initialTime: TimeOfDay.fromDateTime(
          initial ?? now.add(const Duration(hours: 1)),
        ),
      );
      if (time == null || !mounted) return;
      final selected = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      ChatSchedule.validateTime(selected, DateTime.now());
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Bu zamanı önerelim mi?'),
          content: Text(
            '${formatScheduleTime(selected)}\n\nÖneriyi göndererek bu tarihi onaylarsın. Karşı tarafın da onaylaması gerekir. Token bakiyen değişmez.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Öneriyi gönder'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      await _repository.proposeSchedule(
        chatId,
        userId,
        selected,
        expectedVersion: expectedVersion,
      );
      _showSnack('Zaman önerisi gönderildi. Karşı tarafın onayı bekleniyor.');
    } catch (error) {
      _showSnack('Zaman önerisi gönderilemedi: ${safetyError(error)}');
    } finally {
      if (mounted) setState(() => _scheduleBusy = false);
    }
  }

  Future<void> _confirmSchedule(ChatSchedule current) async {
    if (_scheduleBusy) return;
    final chatId = widget.chatId, userId = _userId;
    if (chatId == null || userId == null) return;
    setState(() => _scheduleBusy = true);
    try {
      await _repository.confirmSchedule(chatId, userId, current.version);
      _showSnack('Takas zamanı ikiniz tarafından onaylandı.');
    } catch (error) {
      _showSnack('Zaman onaylanamadı: ${safetyError(error)}');
    } finally {
      if (mounted) setState(() => _scheduleBusy = false);
    }
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chatId = widget.chatId;
    final userId = _userId;
    // Read before Scaffold consumes the keyboard inset while resizing its body.
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

    if (chatId != null &&
        chatId.isNotEmpty &&
        userId != null &&
        (chatId != _streamChatId || userId != _streamUserId)) {
      _streamChatId = chatId;
      _streamUserId = userId;
      _threadStream = _repository.streamChat(chatId, userId);
      _messageStream = _repository.streamMessages(chatId);
      _scheduleStream = _repository.streamSchedule(chatId);
    }

    return Scaffold(
      backgroundColor: CoetusColors.oat,
      body: chatId == null || chatId.isEmpty || userId == null
          ? SafeArea(
              child: _buildState(
                icon: Icons.chat_bubble_outline,
                title: 'Sohbet bulunamadı',
                subtitle: 'Mesajları görmek için geçerli bir sohbet gerekli.',
              ),
            )
          : StreamBuilder<ChatThread?>(
              stream: _threadStream,
              builder: (context, threadSnapshot) => StreamBuilder<SafetyState>(
                stream: _safetyStream,
                builder: (context, safetySnapshot) {
                  final other =
                      threadSnapshot.data?.participants
                          .where((id) => id != userId)
                          .firstOrNull ??
                      '';
                  final canSend =
                      safetySnapshot.data?.canInteract(other) == true;
                  return StreamBuilder<ChatSchedule?>(
                    stream: _scheduleStream,
                    builder: (context, snapshot) => Column(
                      children: [
                        _buildChatHeader(
                          context,
                          chatId,
                          userId,
                          snapshot.data,
                          canSend &&
                              snapshot.connectionState !=
                                  ConnectionState.waiting &&
                              !snapshot.hasError,
                          threadSnapshot.data,
                          keyboardVisible,
                        ),
                        if (!canSend)
                          const Padding(
                            padding: EdgeInsets.all(8),
                            child: Text(
                              'Yeni mesaj ve teklif gönderilemiyor. Mevcut takasların iptal ve iade işlemleri devam eder.',
                            ),
                          ),
                        if (snapshot.hasError)
                          const Padding(
                            padding: EdgeInsets.all(8),
                            child: Text(
                              'Zaman önerisi yüklenemedi. Sohbeti yeniden açarak tekrar dene.',
                            ),
                          ),
                        Expanded(
                          child: _buildMessages(
                            chatId,
                            userId,
                            snapshot.hasError ? null : snapshot.data,
                            canSend &&
                                threadSnapshot.data?.status == 'active' &&
                                (threadSnapshot.data?.sessionId.isNotEmpty ??
                                    false),
                          ),
                        ),
                        SafeArea(top: false, child: _buildInputBar(canSend)),
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }

  Widget _buildMessages(
    String chatId,
    String userId,
    ChatSchedule? schedule,
    bool canSchedule,
  ) {
    return StreamBuilder<List<ChatMessage>>(
      stream: _messageStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _buildState(
            icon: Icons.cloud_off_outlined,
            title: 'Mesajlar yüklenemedi',
            subtitle: '${snapshot.error}',
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const CoetusLoadingState();
        }

        final messages = snapshot.data ?? const <ChatMessage>[];
        if (messages.isEmpty) {
          return _buildState(
            icon: Icons.forum_outlined,
            title: 'Henüz mesaj yok',
            subtitle: 'İlk mesajı göndererek takas konuşmasını başlat.',
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
          children: [
            ConversationHeartBadge(
              heart: ConversationHeart.fromMessages(messages, userId),
            ),
            ...messages.map((message) {
              if (message.type == ChatMessageType.schedule) {
                return ChatScheduleCard(
                  message: message,
                  schedule: schedule,
                  userId: userId,
                  onChange: _scheduleBusy || !canSchedule
                      ? null
                      : () => _changeSchedule(schedule),
                  onConfirm: _scheduleBusy || !canSchedule || schedule == null
                      ? null
                      : () => _confirmSchedule(schedule),
                );
              }
              return GestureDetector(
                onLongPress:
                    message.senderId == userId ||
                        message.type != ChatMessageType.text
                    ? null
                    : () => showReportDialog(
                        context,
                        type: 'message',
                        targetId: message.id,
                        parentId: chatId,
                      ),
                child: _MessageBubble(
                  message: message,
                  isMe: message.senderId == userId,
                ),
              );
            }),
          ],
        );
      },
    );
  }

  Widget _buildChatHeader(
    BuildContext context,
    String chatId,
    String currentUserId,
    ChatSchedule? schedule,
    bool scheduleReady,
    ChatThread? thread,
    bool keyboardVisible,
  ) {
    final title =
        thread?.otherParticipantName(currentUserId) ?? 'Takas sohbeti';
    final skillName = thread?.skillName.trim() ?? '';
    final subtitle = skillName.isNotEmpty ? skillName : 'çevrimiçi';
    final credits = thread?.credits ?? 0;

    return Column(
      children: [
        Container(
          color: CoetusColors.navy,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 12, 12),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => context.go('/chat'),
                    icon: const Icon(
                      Icons.chevron_left,
                      color: CoetusColors.oat,
                      size: 26,
                    ),
                  ),
                  Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(
                      color: CoetusColors.plateWarm,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _initials(title),
                      style: const TextStyle(
                        color: CoetusColors.navy,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(color: CoetusColors.oat),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: CoetusColors.oat.withValues(alpha: .65),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Takas zamanı öner',
                    onPressed:
                        !scheduleReady ||
                            _scheduleBusy ||
                            thread?.status != 'active' ||
                            (thread?.sessionId.isEmpty ?? true)
                        ? null
                        : () => _changeSchedule(schedule),
                    icon: const Icon(
                      Icons.event_outlined,
                      color: CoetusColors.oat,
                    ),
                  ),
                  IconButton(
                    onPressed: () => context.go('/chat-escrow'),
                    icon: const Icon(
                      Icons.lock_outline,
                      color: CoetusColors.oat,
                    ),
                  ),
                  if (thread != null)
                    SafetyMenu(
                      iconColor: CoetusColors.oat,
                      userId:
                          thread.participants
                              .where((id) => id != currentUserId)
                              .firstOrNull ??
                          '',
                    ),
                ],
              ),
            ),
          ),
        ),
        if (skillName.isNotEmpty && !keyboardVisible)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: WarmNotice(
              trailing: TextButton(
                onPressed: () => context.go('/chat-escrow'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 0),
                ),
                child: const Text('Detay'),
              ),
              child: Text.rich(
                TextSpan(
                  style: const TextStyle(
                    color: CoetusColors.ink,
                    fontSize: 12.5,
                  ),
                  children: [
                    const TextSpan(text: 'Aktif takas: '),
                    TextSpan(
                      text: skillName,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (credits > 0)
                      TextSpan(text: " · $credits token escrow'da"),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  String _initials(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length == 1) {
      final word = parts.first;
      return word.substring(0, word.length >= 2 ? 2 : 1).toUpperCase();
    }
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }

  Widget _buildState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: CoetusColors.navy, size: 42),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: CoetusColors.muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputBar(bool canSend) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: const BoxDecoration(
        color: CoetusColors.oat,
        border: Border(top: BorderSide(color: CoetusColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: CoetusColors.card,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: CoetusColors.border),
              ),
              child: TextField(
                enabled: canSend,
                controller: _messageController,
                onSubmitted: (_) => _sendMessage(),
                minLines: 1,
                maxLines: 4,
                style: const TextStyle(color: CoetusColors.ink),
                decoration: const InputDecoration(
                  filled: false,
                  hintText: 'Mesaj yaz',
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          InkWell(
            onTap: canSend ? _sendMessage : null,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              width: 46,
              height: 46,
              decoration: const BoxDecoration(
                color: CoetusColors.navy,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.send, color: CoetusColors.oat, size: 20),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.isMe});

  final ChatMessage message;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    final background = isMe ? CoetusColors.navy : CoetusColors.card;
    final foreground = isMe ? CoetusColors.oat : CoetusColors.ink;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(
          bottom: 10,
          left: isMe ? 56 : 0,
          right: isMe ? 0 : 56,
        ),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 7),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
          boxShadow: isMe ? null : CoetusShadow.subtle,
        ),
        child: Column(
          crossAxisAlignment: isMe
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            Text(
              message.text,
              style: TextStyle(color: foreground, fontSize: 14, height: 1.38),
            ),
            const SizedBox(height: 4),
            Text(
              _formatTime(message.createdAt),
              style: TextStyle(
                color: foreground.withValues(alpha: 0.62),
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime? date) {
    if (date == null) return '';
    return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
}
