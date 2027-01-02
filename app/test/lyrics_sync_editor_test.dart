// 수동 싱크 편집기: 재생 위치로 줄 시간 찍기 · 지금 찍기 · 되돌리기 · 지우기 · 섹션 태그 ·
// 섹션 마커로 찍기 · 구간 자동 추천 시트 · 320×568 오버플로 없음.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/lyrics.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/ui/lyrics_sync_editor.dart';
import 'package:open_stems/ui/palette.dart';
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

  Lyrics threeLines() => Lyrics.parseText('첫째 줄 가사\n둘째 줄 가사\n셋째 줄 가사');

  Future<void> pumpEditor(
    WidgetTester tester, {
    required Lyrics lyrics,
    required ValueNotifier<Duration> position,
    required List<Lyrics> changes,
    List<(SectionType, double)>? markers,
    Size size = const Size(360, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.theme(),
        home: LyricsSyncEditor(
          lyrics: lyrics,
          position: position,
          onChanged: changes.add,
          onAddSectionMarker: (t, s) => markers?.add((t, s)),
        ),
      ),
    );
    await tester.pump();
  }

  test('fmtSyncTime은 분:초.십분의1초로 고정 폭 표시', () {
    expect(fmtSyncTime(0), '0:00.0');
    expect(fmtSyncTime(12.34), '0:12.3');
    expect(fmtSyncTime(62.5), '1:02.5');
    expect(fmtSyncTime(125.06), '2:05.1');
  });

  testWidgets('줄을 누르면 지금 재생 시간이 그 줄에 찍히고, 지금 찍기는 다음 빈 줄에 찍는다', (tester) async {
    final pos = ValueNotifier<Duration>(Duration.zero);
    final changes = <Lyrics>[];
    await pumpEditor(
      tester,
      lyrics: threeLines(),
      position: pos,
      changes: changes,
    );
    expect(find.text('수동 싱크'), findsOneWidget);
    // 처음에는 시간이 없어 모두 «미싱크».
    expect(find.text('미싱크'), findsNWidgets(3));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('lyric-sync-position')))
          .data,
      '0:00.0',
    );

    // 재생 위치가 바뀌면 위 시간 표시도 바뀐다.
    pos.value = const Duration(milliseconds: 12340);
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('lyric-sync-position')))
          .data,
      '0:12.3',
    );

    // «지금 찍기» → 첫 번째 빈 줄(0)에 12.34초.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-now')));
    await tester.pump();
    expect(changes, isNotEmpty);
    expect(changes.last.lines[0].at, closeTo(12.34, 1e-6));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('lyric-sync-time-0'))).data,
      '0:12.3',
    );

    // 줄 2를 직접 누르면 그 줄에 지금 위치(20초).
    pos.value = const Duration(seconds: 20);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('lyric-sync-line-2')));
    await tester.pump();
    expect(changes.last.lines[2].at, 20.0);
    expect(changes.last.lines[1].at, isNull);

    // 다시 «지금 찍기» → 남은 빈 줄(1)에 20초.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-now')));
    await tester.pump();
    expect(changes.last.lines[1].at, 20.0);
    // 끝(줄 2)에 있을 때는 다음 줄이 없다는 안내.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-now')));
    await tester.pump();
    expect(find.textContaining('찍을 다음 줄이 없어요'), findsOneWidget);
  });

  testWidgets('모든 줄에 시간이 있으면 지금 줄의 다음 줄을 다시 찍는다', (tester) async {
    final pos = ValueNotifier<Duration>(const Duration(seconds: 2));
    final changes = <Lyrics>[];
    final timed = Lyrics.parseText('첫째\n둘째\n셋째')
        .withLineTime(0, 1.0)
        .withLineTime(1, 5.0)
        .withLineTime(2, 9.0);
    await pumpEditor(tester, lyrics: timed, position: pos, changes: changes);
    expect(find.text('미싱크'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('lyric-sync-now')));
    await tester.pump();
    // 2초 → 지금 줄은 0번(1초). 다음 줄 1번이 2초로 다시 찍힌다.
    expect(changes.last.lines[1].at, 2.0);
    expect(changes.last.lines[0].at, 1.0);
  });

  testWidgets('되돌리기 · 시간 지우기 · 싱크 전체 지우기', (tester) async {
    final pos = ValueNotifier<Duration>(const Duration(seconds: 4));
    final changes = <Lyrics>[];
    await pumpEditor(
      tester,
      lyrics: threeLines(),
      position: pos,
      changes: changes,
    );
    // 처음에는 되돌리기·전체 지우기가 꺼져 있다.
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('lyric-sync-undo')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey('lyric-sync-reset-all')),
          )
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const ValueKey('lyric-sync-line-0')));
    await tester.pump();
    expect(changes.last.lines[0].at, 4.0);

    // 줄 0의 시간 지우기.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-clear-0')));
    await tester.pump();
    expect(changes.last.lines[0].at, isNull);

    // 되돌리기 → 다시 4초.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-undo')));
    await tester.pump();
    expect(changes.last.lines[0].at, 4.0);

    // 줄 1도 찍고 전체 지우기.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-line-1')));
    await tester.pump();
    expect(changes.last.lines[1].at, 4.0);
    await tester.tap(find.byKey(const ValueKey('lyric-sync-reset-all')));
    await tester.pump();
    expect(changes.last.hasTiming, isFalse);
    expect(find.text('미싱크'), findsNWidgets(3));
    // 전체 지우기도 되돌릴 수 있다.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-undo')));
    await tester.pump();
    expect(changes.last.lines[0].at, 4.0);
    expect(changes.last.lines[1].at, 4.0);
  });

  testWidgets('줄의 태그를 눌러 섹션을 붙이고 바꾸고 지운다 · 섹션 마커로 찍기', (tester) async {
    final pos = ValueNotifier<Duration>(const Duration(seconds: 7));
    final changes = <Lyrics>[];
    final markers = <(SectionType, double)>[];
    await pumpEditor(
      tester,
      lyrics: threeLines(),
      position: pos,
      changes: changes,
      markers: markers,
    );
    // 태그 버튼은 48×48 dp 이상.
    final tagBtn = find.byKey(const ValueKey('lyric-sync-tag-1'));
    final size = tester.getSize(tagBtn);
    expect(size.width, greaterThanOrEqualTo(Sizes.minTouchTarget));
    expect(size.height, greaterThanOrEqualTo(Sizes.minTouchTarget));

    await tester.tap(tagBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lyric-section-sheet')), findsOneWidget);
    for (final t in SectionType.values) {
      expect(find.byKey(ValueKey('lyric-section-${t.id}')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('lyric-section-none')), findsOneWidget);
    // 싸비 = 후렴.
    expect(find.textContaining('싸비'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('lyric-section-chorus')));
    await tester.pumpAndSettle();
    expect(changes.last.lines[1].section, SectionType.chorus);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lyric-sync-tag-1')),
        matching: find.text('후렴'),
      ),
      findsOneWidget,
    );
    // 시간이 없으면 «섹션 마커로 찍기»가 없다.
    expect(find.byKey(const ValueKey('lyric-sync-marker-1')), findsNothing);

    // 시간을 찍으면 마커 버튼이 생기고, 원터치로 sections.json에 반영된다.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-line-1')));
    await tester.pump();
    expect(changes.last.lines[1].at, 7.0);
    final markerBtn = find.byKey(const ValueKey('lyric-sync-marker-1'));
    expect(markerBtn, findsOneWidget);
    expect(
      tester.getSize(markerBtn).height,
      greaterThanOrEqualTo(Sizes.minTouchTarget),
    );
    await tester.tap(markerBtn);
    await tester.pump();
    expect(markers, [(SectionType.chorus, 7.0)]);

    // 태그를 «태그 없음»으로 지운다.
    await tester.tap(find.byKey(const ValueKey('lyric-sync-tag-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lyric-section-none')));
    await tester.pumpAndSettle();
    expect(changes.last.lines[1].section, isNull);
    expect(find.byKey(const ValueKey('lyric-sync-marker-1')), findsNothing);
  });

  testWidgets('320×568 좁은 화면에서도 편집기·태그 시트·추천 시트가 넘치지 않는다', (tester) async {
    final pos = ValueNotifier<Duration>(const Duration(seconds: 3));
    final changes = <Lyrics>[];
    final long = Lyrics.parseText(
      List.generate(8, (i) => '아주 길고 긴 가사 줄 테스트 가나다라마바사 $i').join('\n'),
    );
    await pumpEditor(
      tester,
      lyrics: long,
      position: pos,
      changes: changes,
      size: const Size(320, 568),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('lyric-sync-tag-0')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('lyric-section-sheet')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10)); // 시트 밖을 눌러 닫기
    await tester.pumpAndSettle();

    // 구간 자동 추천 시트도 같은 폭에서 넘치지 않는다.
    final blocks = long.suggestSectionBlocks();
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.theme(),
        home: Scaffold(
          body: LyricSectionSuggestionSheet(lyrics: long, blocks: blocks),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('구간 자동 추천 시트', () {
    Lyrics sample() => Lyrics.parseText('''
절 하나
절 둘
절 셋
절 넷

후렴 하나
후렴 둘

절 다섯
절 여섯
절 일곱
절 여덟

후렴 하나
후렴 둘

짧은 끝
''');

    testWidgets('문단마다 추천 태그(후렴·절·브릿지)를 보여 주고 적용/취소를 돌려준다', (tester) async {
      final l = sample();
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => LyricSectionSuggestionSheet(
                        lyrics: l,
                        blocks: l.suggestSectionBlocks(),
                      ),
                    );
                  },
                  child: const Text('열기'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('lyric-suggestion-sheet')),
        findsOneWidget,
      );
      expect(find.text('구간 자동 추천'), findsOneWidget);
      expect(find.textContaining('적용'), findsWidgets);
      // 5개 문단: 절·후렴·절·후렴·브릿지.
      expect(find.text('후렴'), findsNWidgets(2));
      expect(find.text('절'), findsNWidgets(2));
      expect(find.text('브릿지'), findsOneWidget);
      expect(find.text('2줄 · 반복'), findsNWidgets(2));
      // 확인 전에는 아무것도 바뀌지 않았다.
      expect(l.hasSectionTags, isFalse);

      await tester.ensureVisible(
        find.byKey(const ValueKey('lyrics-suggestion-apply')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('lyrics-suggestion-apply')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('취소하면 false', (tester) async {
      final l = sample();
      bool? result = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showModalBottomSheet<bool>(
                      context: context,
                      builder: (_) => LyricSectionSuggestionSheet(
                        lyrics: l,
                        blocks: l.suggestSectionBlocks(),
                      ),
                    );
                  },
                  child: const Text('열기'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('lyrics-suggestion-cancel')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('lyrics-suggestion-cancel')));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });
  });
}
