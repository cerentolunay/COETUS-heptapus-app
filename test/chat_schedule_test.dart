import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:coetus/app/theme/coetus_theme.dart';
import 'package:coetus/features/chat/domain/models/chat_message.dart';
import 'package:coetus/features/chat/domain/models/chat_schedule.dart';
import 'package:coetus/features/chat/presentation/pages/chat_interface_page.dart';
import 'package:coetus/features/chat/presentation/widgets/chat_schedule_card.dart';
import 'package:coetus/preview/preview_mode.dart';
import 'package:coetus/preview/preview_repositories.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const me = PreviewMode.userId;
const other = 'preview-partner';
final tomorrow = DateTime.now().add(const Duration(days: 1));
Widget app(Widget child) => MaterialApp(
  locale: const Locale('tr', 'TR'),
  supportedLocales: const [Locale('tr', 'TR')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  theme: coetusTheme(useGoogleFonts: false),
  home: child,
);

void main() {
  setUp(() {
    PreviewMode.enable();
    PreviewChatRepository.schedule = null;
    PreviewChatRepository.messages.items.removeWhere(
      (m) => m.type == ChatMessageType.schedule,
    );
  });

  test(
    'future validation and UTC timestamps round-trip; legacy notes stay readable',
    () {
      final now = DateTime.utc(2026, 12, 1);
      for (final date in [
        now,
        now.subtract(const Duration(minutes: 1)),
        now.add(const Duration(days: 366)),
      ]) {
        expect(() => ChatSchedule.validateTime(date, now), throwsStateError);
      }
      ChatSchedule.validateTime(now.add(const Duration(days: 365)), now);
      final message = ChatMessage(
        id: 'one',
        senderId: me,
        text: 'Öneri',
        type: ChatMessageType.schedule,
        scheduleVersion: 1,
        scheduledFor: tomorrow.toUtc(),
      );
      final parsed = ChatMessage.fromMap(
        message.toMap(),
      ).copyWith(readBy: [me, other]);
      expect(parsed.scheduleVersion, 1);
      expect(parsed.scheduledFor!.isAtSameMomentAs(tomorrow), isTrue);
      expect(
        ChatMessage.fromMap({
          'type': 'schedule',
          'text': 'Eski not',
        }).scheduleVersion,
        isNull,
      );
      final schedule = ChatSchedule.fromMap({
        'version': 1,
        'proposedBy': me,
        'scheduledFor': Timestamp.fromDate(tomorrow),
        'confirmedBy': [me],
        'status': 'pending',
        'messageId': 'one',
      });
      expect(schedule.confirmed, isFalse);
      expect(formatScheduleTime(tomorrow), contains('UTC'));
    },
  );

  test(
    'preview rejects stale and own confirmations, changed date needs new mutual consent',
    () async {
      final repo = PreviewChatRepository();
      await repo.proposeSchedule(
        'preview-chat',
        me,
        tomorrow,
        expectedVersion: 0,
      );
      await expectLater(
        repo.confirmSchedule('preview-chat', me, 1),
        throwsStateError,
      );
      await repo.confirmSchedule('preview-chat', other, 1);
      await repo.confirmSchedule('preview-chat', other, 1);
      expect(PreviewChatRepository.schedule!.confirmedBy, [me, other]);
      await expectLater(
        repo.proposeSchedule(
          'preview-chat',
          other,
          tomorrow,
          expectedVersion: 1,
        ),
        throwsStateError,
      );
      await repo.proposeSchedule(
        'preview-chat',
        other,
        tomorrow.add(const Duration(days: 1)),
        expectedVersion: 1,
      );
      expect(PreviewChatRepository.schedule!.confirmedBy, [other]);
      expect(PreviewChatRepository.schedule!.confirmed, isFalse);
      await expectLater(
        repo.confirmSchedule('preview-chat', me, 1),
        throwsStateError,
      );
      await expectLater(
        repo.proposeSchedule('preview-chat', me, tomorrow, expectedVersion: 1),
        throwsStateError,
      );
      await expectLater(
        repo.confirmSchedule('preview-chat', 'stranger', 2),
        throwsStateError,
      );
      await repo.confirmSchedule('preview-chat', me, 2);
      expect(PreviewChatRepository.schedule!.confirmed, isTrue);
    },
  );

  testWidgets(
    'chat confirms the current partner proposal and renders later revisions without old actions',
    (tester) async {
      final repo = PreviewChatRepository();
      await repo.proposeSchedule(
        'preview-chat',
        other,
        tomorrow,
        expectedVersion: 0,
      );
      await tester.pumpWidget(
        app(ChatInterfacePage(chatId: 'preview-chat', repository: repo)),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Onayla'),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Onayla'));
      await tester.pumpAndSettle();
      expect(PreviewChatRepository.schedule!.confirmed, isTrue);
      expect(find.text('İkiniz de onayladınız'), findsOneWidget);
      await repo.proposeSchedule(
        'preview-chat',
        other,
        tomorrow.add(const Duration(days: 1)),
        expectedVersion: 1,
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Onayla'),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Onayla'), findsOneWidget);
      expect(PreviewChatRepository.schedule!.confirmed, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'calendar proposal sends selected local date only after explicit confirmation',
    (tester) async {
      final repo = PreviewChatRepository();
      await tester.pumpWidget(
        app(ChatInterfacePage(chatId: 'preview-chat', repository: repo)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Takas zamanı öner'));
      await tester.pumpAndSettle();
      // Choose a day using the date picker's text mode so month boundaries are safe.
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      final date = DateTime.now().add(const Duration(days: 2));
      await tester.enterText(
        find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.byType(TextField),
        ),
        '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}',
      );
      await tester.tap(find.text('Devam'));
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await tester.tap(find.text('Devam'));
      await tester.pumpAndSettle();
      expect(find.text('Bu zamanı önerelim mi?'), findsOneWidget);
      expect(PreviewChatRepository.schedule, isNull);
      await tester.tap(find.text('Öneriyi gönder'));
      await tester.pumpAndSettle();
      expect(PreviewChatRepository.schedule!.proposedBy, me);
      expect(PreviewChatRepository.schedule!.scheduledFor.day, date.day);
      expect(PreviewChatRepository.schedule!.confirmedBy, [me]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('pending agreement fits a narrow screen with enlarged text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = PreviewChatRepository();
    await repo.proposeSchedule(
      'preview-chat',
      other,
      tomorrow,
      expectedVersion: 0,
    );
    await tester.pumpWidget(
      app(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(1.6),
          ),
          child: ChatInterfacePage(chatId: 'preview-chat', repository: repo),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Onayla'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'own, expired, previous and legacy cards never offer a misleading confirmation',
    (tester) async {
      final repo = PreviewChatRepository();
      await repo.proposeSchedule(
        'preview-chat',
        me,
        tomorrow,
        expectedVersion: 0,
      );
      final message = PreviewChatRepository.messages.items.last;
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ChatScheduleCard(
              message: message,
              schedule: PreviewChatRepository.schedule,
              userId: me,
            ),
          ),
        ),
      );
      expect(find.text('Karşı tarafın onayı bekleniyor'), findsOneWidget);
      expect(find.text('Onayla'), findsNothing);
      await repo.proposeSchedule(
        'preview-chat',
        other,
        tomorrow.add(const Duration(days: 1)),
        expectedVersion: 1,
      );
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ChatScheduleCard(
              message: message,
              schedule: PreviewChatRepository.schedule,
              userId: me,
            ),
          ),
        ),
      );
      expect(find.text('Önceki zaman önerisi'), findsOneWidget);
      expect(find.text('Değiştir'), findsNothing);
      final past = DateTime.now().subtract(const Duration(days: 1));
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ChatScheduleCard(
              message: ChatMessage(
                id: 'past',
                senderId: other,
                text: '',
                type: ChatMessageType.schedule,
                scheduleVersion: 3,
                scheduledFor: past,
              ),
              schedule: ChatSchedule(
                version: 3,
                proposedBy: other,
                scheduledFor: past,
                confirmedBy: const [other],
                status: 'pending',
                messageId: 'past',
              ),
              userId: me,
            ),
          ),
        ),
      );
      expect(find.text('Önerilen zaman geçti'), findsOneWidget);
      expect(find.text('Onayla'), findsNothing);
      await tester.pumpWidget(
        app(
          const Scaffold(
            body: ChatScheduleCard(
              message: ChatMessage(
                id: 'old',
                senderId: other,
                text: 'Yarın görüşürüz',
                type: ChatMessageType.schedule,
              ),
              schedule: null,
              userId: me,
            ),
          ),
        ),
      );
      expect(find.text('Eski zaman notu'), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.text('Onayla'), findsNothing);
    },
  );
}
