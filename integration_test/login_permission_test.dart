import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:coetus/app/theme/coetus_theme.dart';
import 'package:coetus/core/firebase/firebase_bootstrap.dart';
import 'package:coetus/features/auth/presentation/pages/login_page.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/login_test_repository.dart';

/// Live SDK permission error -> production login UI, without a sign-in/write.
/// This is separate from normal-main.dart Google/email authentication testing.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('live denied read reaches login UI and allows retry', (
    tester,
  ) async {
    await FirebaseBootstrap.initialize();
    final originalUid = FirebaseAuth.instance.currentUser?.uid;
    final firestore = FirebaseFirestore.instance;
    final repository = LoginTestRepository(() async {
      try {
        // Unmatched by the rules: no real user's document is requested.
        await firestore
            .collection('_coetusDiagnostics')
            .doc('permission-denied')
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 20));
      } on FirebaseException catch (error) {
        expect(error.plugin, 'cloud_firestore');
        expect(error.code, 'permission-denied');
        rethrow;
      }
      throw StateError(
        'Expected the live rules to reject the diagnostic read.',
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: coetusTheme(useGoogleFonts: false),
        home: LoginPage(authRepository: repository),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test@example.invalid',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'not-sent-to-auth',
    );

    for (final google in [false, true]) {
      for (var attempt = 0; attempt < 2; attempt++) {
        final button = google
            ? find.widgetWithText(OutlinedButton, 'Google ile devam et')
            : find.widgetWithText(ElevatedButton, 'Giriş yap');
        await tester.ensureVisible(button);
        await tester.tap(button);
        final message = find.textContaining(
          google ? 'güvenlik kuralları' : 'Firestore kurallarını',
        );
        final deadline = DateTime.now().add(const Duration(seconds: 25));
        do {
          await tester.pump(const Duration(milliseconds: 100));
        } while (message.evaluate().isEmpty &&
            DateTime.now().isBefore(deadline));
        expect(message, findsOneWidget);
        expect(find.textContaining('Giriş başarılı'), findsNothing);
        expect(
          tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
          isNotNull,
        );
        expect(
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
        ScaffoldMessenger.of(
          tester.element(find.byType(LoginPage)),
        ).removeCurrentSnackBar();
        await tester.pumpAndSettle();
      }
    }
    expect(repository.emailAttempts, 2);
    expect(repository.googleAttempts, 2);
    expect(FirebaseAuth.instance.currentUser?.uid, originalUid);
    binding.reportData = {
      'scenario': 'live-permission-error-through-production-login-widget',
      'emailAttempts': repository.emailAttempts,
      'googleAttempts': repository.googleAttempts,
      'authSessionUnchanged': true,
      'writes': 0,
      'realSignInAttempted': false,
    };
  });
}
