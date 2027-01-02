// 섹션 구분 «?» 가이드: 6줄 한국어 가이드·팁, 48dp 버튼, 320×568 오버플로 없음, en/es 문자열.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/section_guide.dart';
import 'package:open_stems/ui/section_marker_bar.dart';
import 'package:open_stems/ui/theme.dart';

void main() {
  setUp(() {
    spanish = false;
    korean = true;
    debugLocaleOverride = null;
  });
  tearDown(() {
    spanish = true;
    korean = false;
  });

  test('한국어 가이드 6줄과 팁 문구(인·절·프리·후렴·브릿지·아웃)', () {
    final entries = sectionGuideEntries();
    expect(entries.map((e) => e.type), SectionType.values);
    expect(entries.map((e) => e.title), [
      '인(Intro · 전주)',
      '절(Verse · 1절/2절)',
      '프리(Pre-Chorus)',
      '후렴(Chorus · 싸비)',
      '브릿지(Bridge)',
      '아웃(Outro · 후주)',
    ]);
    expect(entries[0].desc, contains('반주만 나오는 도입부'));
    expect(entries[1].desc, contains('잔잔하게 가는 구간'));
    expect(entries[1].desc, contains('가사가 바뀜'));
    expect(entries[2].desc, contains('분위기 점점 올리는'));
    expect(entries[3].desc, contains('제일 크고 귀에 박히는 메인'));
    expect(entries[3].desc, contains('반복'));
    expect(entries[4].desc, contains('분위기 확 바꾸고'));
    expect(entries[5].desc, contains('점점 잦아들면서 끝나는'));
    expect(sectionGuideTip(), contains('커진다=후렴(싸비)'));
    expect(sectionGuideTip(), contains('분위기 확 바뀐다=브릿지'));
    expect(sectionGuideTip(), contains('가사를 붙이면 반복되는 줄이 보여'));
  });

  test('영어·스페인어 기본 문자열도 유지된다', () {
    spanish = false;
    korean = false;
    final en = sectionGuideEntries();
    expect(en.map((e) => e.title), contains('Pre-Chorus'));
    expect(en.map((e) => e.title), contains('Bridge'));
    expect(en[3].desc, contains('catchiest'));
    expect(sectionGuideTip(), contains('chorus'));
    expect(sectionGuideTip(), contains('bridge'));

    spanish = true;
    final es = sectionGuideEntries();
    expect(es[2].title, 'Pre-coro');
    expect(es[4].title, 'Puente');
    expect(es[5].title, contains('Outro'));
    expect(sectionGuideTip(), contains('coro'));
    expect(sectionGuideTip(), contains('puente'));
  });

  testWidgets('SectionMarkerBar의 «?» 버튼은 48 dp이고 탭하면 6줄 가이드 시트가 열린다', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.theme(),
        home: Scaffold(
          body: SectionMarkerBar(
            book: SectionBook(),
            onAdd: (_) {},
            onSeek: (_) {},
            onDelete: (_) {},
            onRename: (_, _) {},
            onUndo: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    final btn = find.byKey(const ValueKey('section-guide-button'));
    expect(btn, findsOneWidget);
    final size = tester.getSize(btn);
    expect(size.width, greaterThanOrEqualTo(Sizes.minTouchTarget));
    expect(size.height, greaterThanOrEqualTo(Sizes.minTouchTarget));

    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('section-guide-sheet')), findsOneWidget);
    for (final t in SectionType.values) {
      expect(find.byKey(ValueKey('section-guide-${t.id}')), findsOneWidget);
    }
    expect(find.text('인(Intro · 전주)'), findsOneWidget);
    expect(find.text('후렴(Chorus · 싸비)'), findsOneWidget);
    expect(find.text('브릿지(Bridge)'), findsOneWidget);
    expect(find.byKey(const ValueKey('section-guide-tip')), findsOneWidget);
  });

  testWidgets('320×568에서 마커 바와 가이드 시트가 넘치지 않고 팁까지 스크롤된다', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.theme(),
        home: Scaffold(
          body: SectionMarkerBar(
            book: SectionBook(),
            onAdd: (_) {},
            onSeek: (_) {},
            onDelete: (_) {},
            onRename: (_, _) {},
            onUndo: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final btn = find.byKey(const ValueKey('section-guide-button'));
    expect(tester.getSize(btn).width, greaterThanOrEqualTo(48));
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('section-guide-tip')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('듣고 구분하기'), findsOneWidget);
  });

  testWidgets('가이드 시트 단독: 320×568에서 모든 줄이 있고 넘치지 않는다', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.theme(),
        home: const Scaffold(body: SectionGuideSheet()),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    for (final t in SectionType.values) {
      expect(find.byKey(ValueKey('section-guide-${t.id}')), findsOneWidget);
    }
    expect(find.text('인(Intro · 전주)'), findsOneWidget);
    expect(find.text('아웃(Outro · 후주)'), findsOneWidget);
  });
}
