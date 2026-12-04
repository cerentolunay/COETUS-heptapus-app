import 'package:coetus/app/theme/coetus_theme.dart';
import 'package:coetus/features/chat/presentation/pages/chat_interface_page.dart';
import 'package:coetus/features/safety/safety_repository.dart';
import 'package:coetus/features/safety/presentation/safety_widgets.dart';
import 'package:coetus/features/safety/presentation/moderation_page.dart';
import 'package:coetus/preview/preview_mode.dart';
import 'package:coetus/preview/preview_repositories.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget app(Widget child) =>
    MaterialApp(theme: coetusTheme(useGoogleFonts: false), home: child);

class OrdinaryRepository extends SafetyRepository {
  int reads = 0;
  @override
  Future<bool> isModerator() async => false;
  @override
  Future<ReportPage> reports(String status, {Object? cursor}) async {
    reads++;
    throw StateError('Private query must not run');
  }
}

class ReportRepository extends SafetyRepository {
  Map<String, String>? submitted;
  @override
  Future<String> report({
    required String type,
    required String targetId,
    String? parentId,
    required String reasonCode,
    required String reason,
  }) async {
    submitted = {
      'type': type,
      'target': targetId,
      'parent': parentId ?? '',
      'code': reasonCode,
      'reason': reason,
    };
    return 'test-report';
  }
}

void main() {
  setUp(() {
    PreviewMode.enable();
    SafetyRepository.previewState = const SafetyState();
    SafetyRepository.previewReports.clear();
  });
  test(
    'safety state treats both-direction unavailable users and restrictions as unavailable',
    () {
      final state = SafetyState.fromMap({
        'blockedUserIds': ['mine'],
        'unavailableUserIds': ['mine', 'other'],
        'restricted': false,
      });
      expect(state.blocked, {'mine'});
      expect(state.canInteract('other'), isFalse);
      expect(state.canInteract('available'), isTrue);
      expect(
        const SafetyState(restricted: true).canInteract('anyone'),
        isFalse,
      );
    },
  );
  testWidgets(
    'report form validates before sending and carries the actual target and category',
    (tester) async {
      final repository = ReportRepository();
      await tester.pumpWidget(
        app(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showReportDialog(
                  context,
                  type: 'message',
                  targetId: 'message-id',
                  parentId: 'chat-id',
                  repository: repository,
                ),
                child: const Text('Aç'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Aç'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Şikâyeti gönder'));
      await tester.pumpAndSettle();
      expect(repository.submitted, isNull);
      expect(find.text('En az 10 karakterle açıkla.'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Spam').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Bu mesaj sürekli aynı reklamı gönderiyor.',
      );
      await tester.tap(find.text('Şikâyeti gönder'));
      await tester.pumpAndSettle();
      expect(repository.submitted?['type'], 'message');
      expect(repository.submitted?['target'], 'message-id');
      expect(repository.submitted?['parent'], 'chat-id');
      expect(repository.submitted?['code'], 'spam');
      expect(find.text('Şikâyetin inceleme için kaydedildi.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'block needs confirmation and the blocked-users list can reverse it',
    (tester) async {
      await tester.pumpWidget(
        app(const Scaffold(body: SafetyMenu(userId: 'preview-partner'))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Güvenlik seçenekleri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kullanıcıyı engelle'));
      await tester.pumpAndSettle();
      expect(SafetyRepository.previewState.blocked, isEmpty);
      await tester.tap(find.text('Engelle'));
      await tester.pumpAndSettle();
      expect(SafetyRepository.previewState.blocked, {'preview-partner'});
      await tester.pumpWidget(app(const BlockedUsersPage()));
      await tester.pumpAndSettle();
      expect(find.text('Ece'), findsOneWidget);
      await tester.tap(find.text('Engeli kaldır'));
      await tester.pumpAndSettle();
      expect(SafetyRepository.previewState.blocked, isEmpty);
      expect(find.text('Engellediğin kullanıcı yok.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'an incoming block disables chat input and schedule creation while history remains visible',
    (tester) async {
      final repo = PreviewChatRepository();
      await tester.pumpWidget(
        app(ChatInterfacePage(chatId: 'preview-chat', repository: repo)),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
      await SafetyRepository.instance.setBlocked('preview-partner', true);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton &&
                    widget.tooltip == 'Takas zamanı öner',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.textContaining('Mevcut takasların iptal ve iade'),
        findsOneWidget,
      );
      expect(
        find.text('Merhaba! Birlikte gitar çalışmaya ne dersin?'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'ordinary user sees no queue and cannot start a private query with refresh',
    (tester) async {
      final repo = OrdinaryRepository();
      await tester.pumpWidget(app(ModerationPage(repository: repo)));
      await tester.pumpAndSettle();
      expect(
        find.text('Bu ekran için moderasyon yetkisi gerekli.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Yenile'));
      await tester.pumpAndSettle();
      expect(repo.reads, 0);
    },
  );
  testWidgets(
    'moderation screen reviews evidence and requires a reason before changing report state',
    (tester) async {
      SafetyRepository.previewReports.add({
        'id': 'report',
        'targetType': 'post',
        'targetId': 'post',
        'ownerId': 'preview-partner',
        'reason': 'Bu paylaşımın incelenmesini istiyorum.',
        'status': 'open',
        'revision': 0,
        'evidence': {'caption': 'İncelenecek örnek paylaşım'},
      });
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(app(const ModerationPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paylaşım'));
      await tester.pumpAndSettle();
      expect(find.text('İncelenecek örnek paylaşım'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('İçeriği gizle'),
        100,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('İçeriği gizle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uygula'));
      await tester.pumpAndSettle();
      expect(SafetyRepository.previewReports.single['status'], 'open');
      await tester.enterText(
        find.byType(TextField),
        'İnceleme sonucunda uygunsuz içerik bulundu.',
      );
      await tester.tap(find.text('Uygula'));
      await tester.pumpAndSettle();
      expect(SafetyRepository.previewReports.single['status'], 'resolved');
      expect(SafetyRepository.previewReports.single['revision'], 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
