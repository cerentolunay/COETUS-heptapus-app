import 'package:flutter/material.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:coetus/preview/preview_mode.dart';
import '../safety_repository.dart';
import 'safety_widgets.dart' show reportReasons;

const moderationActions = {
  'review': 'İncelemeye al',
  'dismiss': 'İşlem yapmadan çöz',
  'hide': 'İçeriği gizle',
  'remove': 'İçeriği kaldır',
  'restore': 'Gizlenen içeriği geri yükle',
  'restrict': 'Kullanıcıyı kısıtla',
  'unrestrict': 'Kısıtlamayı kaldır',
};
const reportTypes = {
  'profile': 'Profil',
  'post': 'Paylaşım',
  'comment': 'Yorum',
  'message': 'Mesaj',
  'portfolio': 'Çalışma',
};

class ModerationPage extends StatefulWidget {
  const ModerationPage({super.key, this.repository});
  final SafetyRepository? repository;
  @override
  State<ModerationPage> createState() => _ModerationPageState();
}

class _ModerationPageState extends State<ModerationPage> {
  late final repo = widget.repository ?? SafetyRepository.instance;
  late final role = repo.isModerator();
  Future<ReportPage>? future;
  String status = 'open';
  final cursors = <Object?>[null];
  void reload() {
    setState(() {
      future = repo.reports(status, cursor: cursors.last);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Moderasyon'),
      actions: [
        IconButton(
          onPressed: () async {
            if (await role && mounted) reload();
          },
          tooltip: 'Yenile',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<bool>(
      future: role,
      builder: (context, permission) {
        if (permission.hasError) {
          return const Center(
            child: Text('Yetki kontrol edilemedi. Ekranı yeniden aç.'),
          );
        }
        if (!permission.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (permission.data != true) {
          return const Center(
            child: Text('Bu ekran için moderasyon yetkisi gerekli.'),
          );
        }
        future ??= repo.reports(status);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final entry in {
                    'open': 'Açık',
                    'reviewing': 'İncelemede',
                    'resolved': 'Çözüldü',
                  }.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: status == entry.key,
                      onSelected: (_) {
                        setState(() {
                          status = entry.key;
                          cursors.clear();
                          cursors.add(null);
                          future = repo.reports(status);
                        });
                      },
                    ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<ReportPage>(
                future: future,
                builder: (context, s) {
                  if (s.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: reload,
                        child: const Text(
                          'Şikâyetler yüklenemedi. Yeniden dene',
                        ),
                      ),
                    );
                  }
                  if (!s.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final page = s.data!;
                  return ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      if (page.items.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('Bu durumda şikâyet bulunamadı.'),
                        ),
                      for (final report in page.items)
                        Card(
                          child: ListTile(
                            title: Text(
                              reportTypes[report['targetType']] ?? 'Çalışma',
                            ),
                            subtitle: Text(report['reason'] as String? ?? ''),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () async {
                              Map<String, dynamic> details;
                              try {
                                details = await repo.reportDetails(report);
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(safetyError(e))),
                                  );
                                }
                                return;
                              }
                              if (!context.mounted) return;
                              await Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => _ReportDetail(
                                    report: details,
                                    repository: repo,
                                  ),
                                ),
                              );
                              if (mounted) reload();
                            },
                          ),
                        ),
                      Wrap(
                        spacing: 12,
                        children: [
                          if (cursors.length > 1)
                            TextButton(
                              onPressed: () {
                                cursors.removeLast();
                                reload();
                              },
                              child: const Text('Önceki sayfa'),
                            ),
                          if (page.nextCursor != null)
                            TextButton(
                              onPressed: () {
                                cursors.add(page.nextCursor);
                                reload();
                              },
                              child: const Text('Sonraki sayfa'),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _ReportDetail extends StatefulWidget {
  const _ReportDetail({required this.report, required this.repository});
  final Map<String, dynamic> report;
  final SafetyRepository repository;
  @override
  State<_ReportDetail> createState() => _ReportDetailState();
}

class _ReportDetailState extends State<_ReportDetail> {
  bool busy = false;
  String? pendingAction, pendingReason, pendingId;
  late final history = widget.repository.history(widget.report['id'] as String);
  Future<void> act(String action) async {
    var input = pendingAction == action ? pendingReason ?? '' : '';
    final form = GlobalKey<FormState>();
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(moderationActions[action]!),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                action == 'restrict'
                    ? 'Yeni mesaj, teklif ve paylaşım engellenir. Mevcut takasların token iadesi devam eder.'
                    : action == 'remove'
                    ? 'İçerik kullanıcılara kalıcı olarak kapatılır. Gizle seçeneğiyle gizlenen içerik daha sonra geri yüklenebilir.'
                    : 'İşlem gerekçesi eylem kaydına yazılır.',
              ),
              TextFormField(
                initialValue: input,
                onChanged: (value) => input = value,
                validator: (value) => (value?.trim().length ?? 0) < 10
                    ? 'En az 10 karakterle gerekçeni açıkla.'
                    : null,
                maxLength: 500,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Gerekçe (en az 10 karakter)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() == true) {
                Navigator.pop(c, input.trim());
              }
            },
            child: const Text('Uygula'),
          ),
        ],
      ),
    );
    if (reason == null || !mounted) return;
    if (pendingAction != action || pendingReason != reason) {
      pendingId = DateTime.now().microsecondsSinceEpoch.toString();
      pendingAction = action;
      pendingReason = reason;
    }
    setState(() => busy = true);
    try {
      await widget.repository.moderate(
        widget.report,
        action,
        reason,
        pendingId!,
      );
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Moderasyon işlemi kaydedildi.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(safetyError(e))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final evidence = Map<String, dynamic>.from(
      report['evidence'] as Map? ?? {},
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Şikâyeti incele')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            reportTypes[report['targetType']] ?? 'Çalışma',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text('Hedef: ${report['targetId'] ?? report['entryId']}'),
          Text('Neden: ${reportReasons[report['reasonCode']] ?? 'Diğer'}'),
          const SizedBox(height: 12),
          Text(report['reason'] as String? ?? ''),
          const Divider(),
          const Text(
            'Şikâyet anındaki içerik',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          for (final key in [
            'displayName',
            'name',
            'username',
            'bio',
            'authorName',
            'ownerName',
            'text',
            'caption',
            'description',
          ])
            if (evidence[key] != null) SelectableText(evidence[key].toString()),
          for (final path in report['reviewMediaPaths'] as List? ?? [])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: _ReviewImage(path: path as String),
            ),
          if (evidence.isEmpty)
            const Text(
              'Eski kayıt: içerik görüntüsü bulunmuyor. Müdahalede güncel kayıt sunucuda kontrol edilir.',
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in moderationActions.entries)
                if (report['targetType'] != 'profile' ||
                    !['hide', 'remove', 'restore'].contains(entry.key))
                  OutlinedButton(
                    onPressed: busy ? null : () => act(entry.key),
                    child: Text(entry.value),
                  ),
            ],
          ),
          const Divider(),
          const Text(
            'Eylem geçmişi',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: history,
            builder: (_, s) {
              if (s.hasError) return const Text('Eylem geçmişi yüklenemedi.');
              if (!s.hasData) return const LinearProgressIndicator();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final log in s.data!)
                    ListTile(
                      title: Text(
                        moderationActions[log['action']] ??
                            log['action'].toString(),
                      ),
                      subtitle: Text(
                        '${log['reason']}\nYetkili: ${log['actorId']}',
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ReviewImage extends StatefulWidget {
  const _ReviewImage({required this.path});
  final String path;
  @override
  State<_ReviewImage> createState() => _ReviewImageState();
}

class _ReviewImageState extends State<_ReviewImage> {
  late final future = PreviewMode.enabled
      ? Future<String>.value('')
      : FirebaseStorage.instance.ref(widget.path).getDownloadURL();
  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: future,
    builder: (_, s) {
      if (s.hasError) {
        return const Text(
          'İnceleme fotoğrafı yüklenemedi. Yetkini ve bağlantını kontrol et.',
        );
      }
      if (!s.hasData) return const LinearProgressIndicator();
      if (s.data!.isEmpty) return const Icon(Icons.image_outlined, size: 80);
      return Image.network(
        s.data!,
        height: 240,
        fit: BoxFit.contain,
        errorBuilder: (_, error, stack) =>
            const Text('Fotoğraf görüntülenemedi.'),
      );
    },
  );
}
