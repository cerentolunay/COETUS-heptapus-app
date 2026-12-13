import 'package:coetus/preview/preview_app.dart';
import 'package:coetus/preview/preview_mode.dart';
import 'package:coetus/widgets/coetus_bottom_nav.dart';
import 'package:coetus/widgets/coetus_widgets.dart';
import 'package:coetus/features/auth/data/repositories/local_auth_repository.dart';
import 'package:coetus/features/community/community.dart';
import 'package:coetus/features/auth/presentation/widgets/delete_account_button.dart';
import 'package:coetus/features/verification/data/verification_service.dart';
import 'package:coetus/features/profile/data/repositories/profile_repository_factory.dart';
import 'package:coetus/features/profile/data/repositories/firebase_profile_repository.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    PreviewMode.enable();
    await LocalAuthRepository().signUp(
      fullName: 'Deniz',
      email: 'deniz@example.invalid',
      password: 'preview-only',
    );
  });

  for (final screen in previewScreens) {
    testWidgets('${screen.name} renders offline and returns to gallery', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(PreviewApp(initialLocation: screen.path));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      expect(Firebase.apps, isEmpty);
      expect(find.text('ÖNİZLEME · ÇEVRİMDIŞI'), findsOneWidget);
      await tester.tap(find.text('Ekranlar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Ekranları incele'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('gallery search opens screen without signing in', (tester) async {
    await tester.pumpWidget(const PreviewApp());
    await tester.enterText(find.byType(TextField), 'Bildirim');
    await tester.pump();
    await tester.tap(find.text('Bildirimler'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Ece sana mesaj gönderdi'), findsOneWidget);
    expect(Firebase.apps, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing an exchange detail returns to the history tab', (
    tester,
  ) async {
    await tester.pumpWidget(const PreviewApp(initialLocation: '/exchange'));
    await tester.pumpAndSettle();

    Finder tab(String label) => find.descendant(
      of: find.byType(CategoryTabs),
      matching: find.text(label),
    );

    await tester.tap(tab('Geçmiş'));
    await tester.pumpAndSettle();
    expect(find.text('Karşılıklı tamamlandı'), findsOneWidget);

    for (final useSystemBack in [false, true]) {
      final details = find.text('Detay');
      await tester.ensureVisible(details);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.text('Takas detayı'), findsOneWidget);
      expect(find.text('Karşılıklı tamamlandı'), findsOneWidget);
      expect(find.byType(CategoryTabs), findsNothing);
      expect(details, findsNothing);

      if (useSystemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byType(BackButton));
      }
      await tester.pumpAndSettle();
      expect(find.text('Takaslarım'), findsOneWidget);
      expect(find.text('Karşılıklı tamamlandı'), findsOneWidget);
    }

    await tester.tap(tab('Aktif'));
    await tester.pumpAndSettle();
    expect(find.text('Karşılıklı takas'), findsOneWidget);
    await tester.tap(tab('Bekleyen'));
    await tester.pumpAndSettle();
    expect(find.text('Kabul Et'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (path, message) in [
    (
      '/exchange',
      'İşlem doğrulanamadı. Süreyi, bağlantını ve takas durumunu kontrol et.',
    ),
    ('/profile', 'Profil güncellendi'),
    ('/chat', 'Bağlantını kontrol edip yeniden dene.'),
  ]) {
    testWidgets('$path shows snack bars above the bottom navigation', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.625;
      tester.view.padding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(PreviewApp(initialLocation: path));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final messenger = tester.state<ScaffoldMessengerState>(
        find.byType(ScaffoldMessenger),
      );
      messenger.showSnackBar(SnackBar(content: Text(message)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final notification = find
          .descendant(
            of: find.byType(SnackBar),
            matching: find.byType(Material),
          )
          .first;
      final navigation = find
          .descendant(
            of: find.byType(CoetusBottomNav),
            matching: find.byType(DecoratedBox),
          )
          .first;
      expect(find.text(message), findsOneWidget);
      expect(
        tester.getRect(notification).bottom,
        lessThanOrEqualTo(tester.getRect(navigation).top),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  test(
    'preview blocks server mutations and uses an offline repository',
    () async {
      expect(
        ProfileRepositoryFactory.create(),
        isNot(isA<FirebaseProfileRepository>()),
      );
      await expectLater(
        communityCall('supportCommunityPost', {'amount': 3}),
        throwsStateError,
      );
      await expectLater(
        VerificationService().submit(
          skillId: 'gitar',
          description: 'Örnek çalışma açıklaması',
          files: [],
          onProgress: (_) {},
        ),
        throwsStateError,
      );
      expect(Firebase.apps, isEmpty);
    },
  );

  testWidgets('sample comments stay local', (tester) async {
    await tester.pumpWidget(const PreviewApp(initialLocation: '/comments'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'Birlikte çalışalım!');
    await tester.tap(find.text('Yorumu gönder'));
    await tester.pump();
    expect(find.text('Birlikte çalışalım!'), findsOneWidget);
    expect(Firebase.apps, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sample chat sends messages only to memory', (tester) async {
    await tester.pumpWidget(
      const PreviewApp(initialLocation: '/chat-detail/preview-chat'),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.enterText(find.byType(TextField), 'Örnek mesajım');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Örnek mesajım'), findsOneWidget);
    expect(Firebase.apps, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('account deletion confirmation cannot delete a real account', (
    tester,
  ) async {
    await tester.pumpWidget(
      const PreviewApp(initialLocation: '/delete-account'),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final dialog = find.byType(DeleteAccountDialog);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      'preview-only',
    );
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    final confirm = find.descendant(
      of: dialog,
      matching: find.byType(FilledButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();
    expect(find.text('Önizleme: gerçek hesap silinmez.'), findsOneWidget);
    expect(Firebase.apps, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
