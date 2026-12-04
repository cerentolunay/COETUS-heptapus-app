import 'dart:async';

import 'package:coetus/app/theme/coetus_theme.dart';
import 'package:coetus/features/auth/domain/models/app_user.dart';
import 'package:coetus/features/auth/presentation/pages/login_page.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/login_test_repository.dart';

void main() {
  for (final google in [false, true]) {
    testWidgets(
      '${google ? 'Google' : 'email'} profile permission failure stays on login and permits retry',
      (tester) async {
        final first = Completer<AppUser>();
        final repository = LoginTestRepository(() => first.future);
        await tester.pumpWidget(
          MaterialApp(
            theme: coetusTheme(useGoogleFonts: false),
            home: LoginPage(authRepository: repository),
          ),
        );
        await tester.pumpAndSettle();
        if (!google) {
          await tester.enterText(
            find.byType(TextFormField).at(0),
            'test@example.invalid',
          );
          await tester.enterText(
            find.byType(TextFormField).at(1),
            'test-only-password',
          );
        }
        final button = google
            ? find.widgetWithText(OutlinedButton, 'Google ile devam et')
            : find.widgetWithText(ElevatedButton, 'Giriş yap');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        expect(
          tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
          isNull,
        );
        expect(
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNull,
        );
        first.completeError(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            google ? 'güvenlik kuralları' : 'Firestore kurallarını',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Giriş başarılı'), findsNothing);
        expect(find.byType(LoginPage), findsOneWidget);
        expect(
          tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
          isNotNull,
        );
        expect(
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNotNull,
        );
        ScaffoldMessenger.of(
          tester.element(find.byType(LoginPage)),
        ).removeCurrentSnackBar();
        await tester.pumpAndSettle();
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(
          google ? repository.googleAttempts : repository.emailAttempts,
          2,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
