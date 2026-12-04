import 'package:coetus/features/matching/presentation/pages/skill_detail_page.dart';
import 'package:coetus/features/matching/presentation/widgets/mutual_offer_dialog.dart';
import 'package:coetus/features/profile/domain/models/skill_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'design_refresh_test.dart' show app;
import 'match_discovery_widgets_test.dart' show candidate;

const _guitar = SkillModel(id: 'gitar', name: 'Gitar', level: 6);
const _python = SkillModel(id: 'python', name: 'Python', level: 4);

void main() {
  testWidgets('one-way discovery does not show an offer action', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        SkillDetailPage(
          candidate: candidate(),
          onSendOffer: () {},
          onViewProfile: () {},
        ),
      ),
    );
    expect(find.text('Beceri önerisi'), findsOneWidget);
    expect(find.text('Ücretsiz teklif gönder'), findsNothing);
  });

  testWidgets('mutual discovery opens the offer action', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      app(
        SkillDetailPage(
          candidate: candidate(reciprocalTeachSkills: [_python]),
          onSendOffer: () => opened = true,
          onViewProfile: () {},
        ),
      ),
    );
    expect(find.text('Karşılıklı beceri uyumu'), findsOneWidget);
    await tester.tap(find.text('Ücretsiz teklif gönder'));
    expect(opened, isTrue);
  });

  testWidgets('offer shows both levels and requires explicit confirmation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SkillModel? result;
    var returned = false;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<SkillModel>(
                  context: context,
                  builder: (_) => const MutualOfferDialog(
                    learningSkill: _guitar,
                    teachingOptions: [_python],
                  ),
                );
                returned = true;
              },
              child: const Text('Teklifi aç'),
            ),
          ),
        ),
        scale: 1.4,
      ),
    );

    await tester.tap(find.text('Teklifi aç'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Gitar (Seviye 6/7)'), findsOneWidget);
    expect(find.text('Python (Seviye 4/7)'), findsOneWidget);
    expect(find.text('Senin katkın 60 token.'), findsOneWidget);
    expect(find.text('Karşı tarafın katkısı 40 token.'), findsOneWidget);
    expect(returned, isFalse);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(returned, isTrue);
    expect(result, isNull);

    await tester.tap(find.text('Teklifi aç'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Teklif gönder'));
    await tester.pumpAndSettle();
    expect(result, _python);
    expect(tester.takeException(), isNull);
  });
}
