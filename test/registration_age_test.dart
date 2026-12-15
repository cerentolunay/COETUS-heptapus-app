import 'dart:async';
import 'package:coetus/app/theme/coetus_theme.dart';
import 'package:coetus/features/auth/domain/models/app_user.dart';
import 'package:coetus/features/auth/presentation/pages/register_page.dart';
import 'package:coetus/features/auth/presentation/widgets/birth_date_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/login_test_repository.dart';

class _Repository extends LoginTestRepository {
  _Repository() : super(() => Completer<AppUser>().future);
  int registrations = 0;
  @override
  Future<AppUser> signUp({
    required String fullName,
    required String email,
    required String password,
  }) {
    registrations++;
    return Completer<AppUser>().future;
  }
}

void main() {
  for (final google in [false, true]) {
    for (final underage in [false, true]) {
      testWidgets(
        '${google ? 'Google' : 'email'} registration rejects ${underage ? 'underage' : 'missing'} date before creating an account',
        (tester) async {
          final repository = _Repository();
          await tester.pumpWidget(
            MaterialApp(
              theme: coetusTheme(useGoogleFonts: false),
              locale: const Locale('tr'),
              supportedLocales: const [Locale('tr')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) => MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: child!,
              ),
              home: RegisterPage(authRepository: repository),
            ),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byType(TextFormField).at(0),
            'Deniz Yılmaz',
          );
          await tester.enterText(
            find.byType(TextFormField).at(2),
            'test@example.invalid',
          );
          await tester.enterText(
            find.byType(TextFormField).at(3),
            'test-password',
          );
          await tester.enterText(
            find.byType(TextFormField).at(4),
            'test-password',
          );
          if (underage) {
            await tester.ensureVisible(find.byType(BirthDateField));
            await tester.tap(find.byType(BirthDateField));
            await tester.pumpAndSettle();
            await tester.tap(find.byIcon(Icons.edit_outlined));
            await tester.pumpAndSettle();
            final dialog = find.byType(DatePickerDialog);
            final localizations = MaterialLocalizations.of(
              tester.element(dialog),
            );
            final young = DateTime(DateTime.now().toUtc().year - 15, 1, 1);
            await tester.enterText(
              find.descendant(of: dialog, matching: find.byType(TextFormField)),
              localizations.formatCompactDate(young),
            );
            await tester.tap(find.text('Seç'));
            await tester.pumpAndSettle();
          }
          final button = google
              ? find.widgetWithText(OutlinedButton, 'Google ile devam et')
              : find.widgetWithText(ElevatedButton, 'Kayıt ol');
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(repository.registrations, 0);
          expect(repository.googleAttempts, 0);
          expect(
            find.textContaining(
              underage ? 'en az 16 yaşında' : 'doğum tarihini seç',
            ),
            findsWidgets,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
