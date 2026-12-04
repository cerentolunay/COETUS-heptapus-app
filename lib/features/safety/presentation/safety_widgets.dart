import 'package:flutter/material.dart';
import '../safety_repository.dart';
import '../../../app/theme/coetus_tokens.dart';
import 'moderation_page.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:coetus/preview/preview_mode.dart';

class SafetyScope extends StatefulWidget {
  const SafetyScope({super.key, required this.builder});
  final Widget Function(BuildContext, SafetyState?) builder;
  @override
  State<SafetyScope> createState() => _SafetyScopeState();
}

class _SafetyScopeState extends State<SafetyScope> {
  late final stream = SafetyRepository.instance.watchState();
  @override
  Widget build(BuildContext context) =>
      Firebase.apps.isEmpty && !PreviewMode.enabled
      ? widget.builder(context, const SafetyState())
      : StreamBuilder<SafetyState>(
          stream: stream,
          builder: (context, s) =>
              widget.builder(context, s.hasError ? null : s.data),
        );
}

const reportReasons = {
  'harassment': 'Taciz veya zorbalık',
  'spam': 'Spam',
  'hate': 'Nefret söylemi',
  'sexual': 'Uygunsuz cinsel içerik',
  'violence': 'Şiddet veya tehdit',
  'fraud': 'Dolandırıcılık',
  'stolen': 'Çalıntı içerik',
  'other': 'Diğer',
};

Future<void> showReportDialog(
  BuildContext context, {
  required String type,
  required String targetId,
  String? parentId,
  SafetyRepository? repository,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ReportDialog(
    type: type,
    targetId: targetId,
    parentId: parentId,
    repository: repository ?? SafetyRepository.instance,
  ),
);

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({
    required this.type,
    required this.targetId,
    required this.repository,
    this.parentId,
  });
  final String type, targetId;
  final String? parentId;
  final SafetyRepository repository;
  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  final _text = TextEditingController();
  String _reason = 'other';
  String? _error;
  bool _busy = false;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Şikâyet et'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _reason,
          isExpanded: true,
          items: reportReasons.entries
              .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
              .toList(),
          onChanged: _busy ? null : (value) => setState(() => _reason = value!),
          decoration: const InputDecoration(labelText: 'Şikâyet nedeni'),
        ),
        TextField(
          controller: _text,
          enabled: !_busy,
          maxLength: 500,
          minLines: 3,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: 'Neler olduğunu açıkla',
            helperText: 'En az 10 karakter.',
          ),
        ),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: CoetusColors.coral)),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: _busy
            ? null
            : () async {
                if (_text.text.trim().length < 10) {
                  setState(() => _error = 'En az 10 karakterle açıkla.');
                  return;
                }
                setState(() {
                  _busy = true;
                  _error = null;
                });
                try {
                  await widget.repository.report(
                    type: widget.type,
                    targetId: widget.targetId,
                    parentId: widget.parentId,
                    reasonCode: _reason,
                    reason: _text.text.trim(),
                  );
                  if (!context.mounted) return;
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Şikâyetin inceleme için kaydedildi.'),
                    ),
                  );
                } catch (e) {
                  if (mounted) setState(() => _error = safetyError(e));
                } finally {
                  if (mounted) setState(() => _busy = false);
                }
              },
        child: Text(_busy ? 'Gönderiliyor…' : 'Şikâyeti gönder'),
      ),
    ],
  );
}

class SafetyMenu extends StatefulWidget {
  const SafetyMenu({
    super.key,
    required this.userId,
    this.type = 'profile',
    this.targetId,
    this.parentId,
    this.repository,
    this.iconColor,
  });
  final String userId, type;
  final String? targetId, parentId;
  final SafetyRepository? repository;
  final Color? iconColor;
  @override
  State<SafetyMenu> createState() => _SafetyMenuState();
}

class _SafetyMenuState extends State<SafetyMenu> {
  late final repo = widget.repository ?? SafetyRepository.instance;
  late final stream = repo.watchState();
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    if (widget.userId.isEmpty || widget.userId == repo.userId) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<SafetyState>(
      stream: stream,
      builder: (context, snapshot) {
        final ownBlock =
            snapshot.data?.blocked.contains(widget.userId) ?? false;
        return PopupMenuButton<String>(
          tooltip: 'Güvenlik seçenekleri',
          enabled: !busy,
          icon: Icon(Icons.more_horiz, color: widget.iconColor),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'report', child: Text('Şikâyet et')),
            if (snapshot.hasData)
              PopupMenuItem(
                value: 'block',
                child: Text(ownBlock ? 'Engeli kaldır' : 'Kullanıcıyı engelle'),
              ),
          ],
          onSelected: (action) async {
            if (action == 'report') {
              await showReportDialog(
                context,
                type: widget.type,
                targetId: widget.targetId ?? widget.userId,
                parentId: widget.parentId,
                repository: repo,
              );
              return;
            }
            final yes = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(
                  ownBlock ? 'Engeli kaldır?' : 'Kullanıcıyı engelle?',
                ),
                content: Text(
                  ownBlock
                      ? 'Bu kişiyle yeniden etkileşim kurabilirsin. Karşı tarafın engeli varsa sürer.'
                      : 'Yeni mesaj, teklif ve yüz yüze bağlantı kurulamaz. Mevcut takaslarının iptal ve token iadesi işlemleri devam eder.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('Vazgeç'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(ownBlock ? 'Engeli kaldır' : 'Engelle'),
                  ),
                ],
              ),
            );
            if (yes != true || !mounted) return;
            setState(() => busy = true);
            try {
              await repo.setBlocked(widget.userId, !ownBlock);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ownBlock ? 'Engel kaldırıldı.' : 'Kullanıcı engellendi.',
                    ),
                  ),
                );
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(safetyError(e))));
              }
            } finally {
              if (mounted) setState(() => busy = false);
            }
          },
        );
      },
    );
  }
}

class SafetySettingsLinks extends StatefulWidget {
  const SafetySettingsLinks({super.key});
  @override
  State<SafetySettingsLinks> createState() => _SafetySettingsLinksState();
}

class _SafetySettingsLinksState extends State<SafetySettingsLinks> {
  late final role = SafetyRepository.instance.isModerator();
  @override
  Widget build(BuildContext context) => Column(
    children: [
      ListTile(
        leading: const Icon(Icons.block),
        title: const Text('Engellenen kullanıcılar'),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const BlockedUsersPage()),
        ),
      ),
      FutureBuilder<bool>(
        future: role,
        builder: (_, s) => s.data == true
            ? ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: const Text('Moderasyon'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const ModerationPage(),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    ],
  );
}

class BlockedUsersPage extends StatefulWidget {
  const BlockedUsersPage({super.key, this.repository});
  final SafetyRepository? repository;
  @override
  State<BlockedUsersPage> createState() => _BlockedUsersPageState();
}

class _BlockedUsersPageState extends State<BlockedUsersPage> {
  late final repo = widget.repository ?? SafetyRepository.instance;
  late Future<List<Map<String, dynamic>>> future = repo.blockedUsers();
  String? busy;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Engellenen kullanıcılar')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (_, s) {
        if (s.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() {
                future = repo.blockedUsers();
              }),
              child: const Text('Yüklenemedi. Yeniden dene'),
            ),
          );
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        if (s.data!.isEmpty) {
          return const Center(child: Text('Engellediğin kullanıcı yok.'));
        }
        return ListView(
          children: [
            for (final user in s.data!)
              ListTile(
                title: Text(user['name'] as String),
                trailing: TextButton(
                  onPressed: busy != null
                      ? null
                      : () async {
                          setState(() => busy = user['id'] as String);
                          try {
                            await repo.setBlocked(user['id'] as String, false);
                            if (mounted) {
                              setState(() {
                                future = repo.blockedUsers();
                              });
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(safetyError(e))),
                              );
                            }
                          } finally {
                            if (mounted) setState(() => busy = null);
                          }
                        },
                  child: const Text('Engeli kaldır'),
                ),
              ),
          ],
        );
      },
    ),
  );
}
