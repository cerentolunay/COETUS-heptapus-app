import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:coetus/features/auth/data/services/welcome_gift_service.dart';
import 'package:coetus/features/auth/data/services/age_gate_service.dart';
import 'package:coetus/features/auth/data/repositories/firebase_auth_repository.dart';
import 'package:coetus/features/exchange/presentation/pages/exchange_page.dart';
import 'package:coetus/features/matching/presentation/pages/match_success_page.dart';
import 'package:coetus/features/matching/presentation/pages/matching_feed_page.dart';
import 'package:coetus/features/matching/presentation/pages/skill_detail_page.dart';
import 'package:coetus/features/profile/data/repositories/firebase_profile_repository.dart';
import 'package:coetus/features/profile/domain/models/skill_model.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _host = '127.0.0.1';
const _authPort = int.fromEnvironment('TEST_AUTH_PORT', defaultValue: 9099);
const _firestorePort = int.fromEnvironment(
  'TEST_FIRESTORE_PORT',
  defaultValue: 8080,
);
const _functionsPort = int.fromEnvironment(
  'TEST_FUNCTIONS_PORT',
  defaultValue: 5001,
);
const _options = FirebaseOptions(
  apiKey: 'demo-api-key',
  appId: '1:1234567890:web:0123456789abcdef',
  messagingSenderId: '1234567890',
  projectId: 'demo-coetus',
);
const _password = 'emulator-only-password';
const _python = SkillModel(id: 'python', name: 'Python', level: 4);
const _guitar = SkillModel(id: 'gitar', name: 'Gitar', level: 6);
final _suggestion = find.text('Eşleşmeni\nkeşfet');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a real reciprocal offer is refreshed and accepted at saved levels',
    (tester) async {
      final mainApp = await Firebase.initializeApp(options: _options);
      final otherApp = await Firebase.initializeApp(
        name: 'qa-partner',
        options: _options,
      );
      FirebaseFunctions.instanceFor(
        region: 'europe-west1',
      ).useFunctionsEmulator(_host, _functionsPort);
      final (sender, recipient) = (
        await _createAccount(mainApp, 'Deniz'),
        await _createAccount(otherApp, 'Ece', resumeAfterSignOut: true),
      );
      addTearDown(() async {
        await sender.auth.signOut();
        await recipient.auth.signOut();
      });

      await sender.profile.saveTeachSkill(_python);
      await sender.profile.saveLearnSkill(
        _guitar.copyWith(name: 'GUITAR', level: 1),
      );
      await recipient.profile.saveTeachSkill(_guitar);

      await _show(tester, const MatchingFeedPage());
      await _openSuggestion(tester);
      expect(find.text('Beceri önerisi'), findsOneWidget);
      expect(find.text('Ücretsiz teklif gönder'), findsNothing);
      expect(await _sessions(sender), isEmpty);

      await recipient.profile.saveLearnSkill(_python.copyWith(level: 1));
      await _show(tester, const MatchingFeedPage());
      await _openSuggestion(tester);
      expect(find.text('Karşılıklı beceri uyumu'), findsOneWidget);
      expect(find.text('Seviye 6/7'), findsOneWidget);

      // An already-open suggestion must pick up the current guitar level.
      await recipient.profile.saveTeachSkill(_guitar.copyWith(level: 5));
      await tester.tap(find.text('Ücretsiz teklif gönder'));
      await _waitFor(tester, find.text('Karşılıklı takas teklifi'));
      expect(find.textContaining('Gitar (Seviye 5/7)'), findsOneWidget);
      expect(find.text('Python (Seviye 4/7)'), findsOneWidget);
      await tester.tap(find.text('Teklif gönder'));
      await _waitFor(tester, _suggestion);
      await tester.pumpAndSettle();

      final proposal = (await _sessions(sender)).single;
      expect(proposal['teachSkillIds'], {
        sender.uid: 'python',
        recipient.uid: 'gitar',
      });
      expect(proposal['learnSkillIds'], {
        sender.uid: 'gitar',
        recipient.uid: 'python',
      });
      expect(proposal['levels'], {sender.uid: 4, recipient.uid: 5});
      expect(proposal['deposits'], {sender.uid: 50, recipient.uid: 40});
      expect(proposal['status'], 'requested');

      // Losing the reverse direction refreshes discovery without sending a second offer.
      await _openSuggestion(tester);
      await recipient.profile.deleteLearnSkill('python');
      final send = find.text('Ücretsiz teklif gönder').hitTestable();
      await _waitFor(tester, send);
      await tester.tap(send);
      await _waitFor(tester, _suggestion);
      expect(await _sessions(sender), [proposal]);
      await _openSuggestion(tester);
      expect(find.text('Beceri önerisi'), findsOneWidget);
      expect(find.text('Ücretsiz teklif gönder'), findsNothing);

      // Already-sent terms survive profile changes and appear in pending and accepted UI.
      await recipient.profile.saveTeachSkill(_guitar.copyWith(level: 3));
      await tester.pumpWidget(const SizedBox.shrink());
      await sender.auth.signOut();
      await sender.auth.signInWithEmailAndPassword(
        email: recipient.email,
        password: _password,
      );
      await _show(tester, ExchangePage(sessionId: proposal['id'] as String));
      final accept = find.text('Kabul Et');
      await _waitFor(tester, accept);
      expect(
        find.text('Öğreteceğin beceri · Gitar (Seviye 5/7)'),
        findsOneWidget,
      );
      expect(
        find.text('Öğreneceğin beceri · Python (Seviye 4/7)'),
        findsOneWidget,
      );
      await tester.ensureVisible(accept);
      await tester.tap(accept);

      await _waitFor(tester, find.byType(MatchSuccessPage));
      await tester.pumpAndSettle();
      expect(find.text('✨ Gitar (Seviye 5/7)'), findsOneWidget);
      expect(find.text('✨ Python (Seviye 4/7)'), findsOneWidget);
      final accepted = (await _sessions(recipient)).single;
      expect(accepted['status'], 'active');
      expect(accepted['levels'], proposal['levels']);
      expect(accepted['deposits'], proposal['deposits']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !kIsWeb,
  );
}

typedef _Account = ({
  String email,
  String uid,
  FirebaseAuth auth,
  FirebaseFirestore firestore,
  FirebaseProfileRepository profile,
});

Future<_Account> _createAccount(
  FirebaseApp app,
  String name, {
  bool resumeAfterSignOut = false,
}) async {
  final auth = FirebaseAuth.instanceFor(app: app);
  await auth.useAuthEmulator(_host, _authPort);
  final firestore = FirebaseFirestore.instanceFor(app: app);
  firestore.settings = const Settings(persistenceEnabled: false);
  firestore.useFirestoreEmulator(_host, _firestorePort);
  final email =
      '${name.toLowerCase()}-${DateTime.now().microsecondsSinceEpoch}@example.test';
  final repository = FirebaseAuthRepository(
    firebaseAuth: auth,
    firestore: firestore,
  );
  await repository.signUp(fullName: name, email: email, password: _password);
  final uid = auth.currentUser!.uid;
  expect((await firestore.collection('users').doc(uid).get()).exists, isFalse);
  final functions = FirebaseFunctions.instanceFor(
    app: app,
    region: 'europe-west1',
  );
  functions.useFunctionsEmulator(_host, _functionsPort);
  await AgeGateService(
    auth: auth,
    functions: functions,
  ).confirm(DateTime.utc(2000, 1, 1));
  if (resumeAfterSignOut) {
    await repository.signOut();
    final resumed = await repository.signIn(email: email, password: _password);
    expect(resumed.credits, 200);
    expect(resumed.profileCompleted, isFalse);
  }
  expect((await repository.getCurrentUser())!.credits, 200);
  expect((await repository.getCurrentUser())!.credits, 200);
  final user = await firestore.collection('users').doc(uid).get();
  expect(user.data()!['signupRewardVersion'], WelcomeGiftService.rewardVersion);
  expect(user.data()!['agePolicyVersion'], 1);
  expect(user.data()!.containsKey('dateOfBirth'), isFalse);
  return (
    email: email,
    uid: uid,
    auth: auth,
    firestore: firestore,
    profile: FirebaseProfileRepository(
      firebaseAuth: auth,
      firestore: firestore,
    ),
  );
}

Future<List<Map<String, dynamic>>> _sessions(_Account account) async {
  final result = await account.firestore
      .collection('sessions')
      .where('participants', arrayContains: account.uid)
      .get(const GetOptions(source: Source.server));
  return result.docs.map((doc) => doc.data()).toList();
}

Future<void> _show(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: page,
    ),
  );
}

Future<void> _openSuggestion(WidgetTester tester) async {
  await _waitFor(tester, _suggestion);
  await tester.ensureVisible(_suggestion);
  await tester.pumpAndSettle();
  await tester.tap(_suggestion);
  await _waitFor(tester, find.byType(SkillDetailPage));
  await tester.pumpAndSettle();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
}
