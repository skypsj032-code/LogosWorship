// Stage Mode 가사 표시(NOW/NEXT 아래 현재 줄·다음 줄, 태그 배지, 싱크 없는 스크롤 뷰),
// 짝 전환 버튼, 섹션 «?» 가이드 버튼, 320×568 오버플로 없음.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/lyrics.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/engine/section_queue.dart';
import 'package:open_stems/engine/track_kind.dart';
import 'package:open_stems/engine/worship_pad.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/stage_mode_screen.dart';
import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/theme.dart';

BeatGrid _grid() {
  const beat = 0.5;
  final beats = [for (var i = 0; i < 32; i++) i * beat];
  final downs = [for (var i = 0; i < 32; i += 4) i * beat];
  return BeatGrid(beats, downs, 120, 16);
}

SectionBook _book(BeatGrid g) {
  var b = SectionBook();
  b = b.add(SectionType.intro, 0.02, grid: g).book;
  b = b.add(SectionType.verse, 2.1, grid: g).book;
  b = b.add(SectionType.chorus, 6.1, grid: g).book;
  b = b.add(SectionType.bridge, 12.1, grid: g).book;
  return b;
}

Lyrics _timedLyrics() => Lyrics.parseLrc('''
[Verse]
[00:02.00]첫 절 가사 하나
[00:05.00]첫 절 가사 둘
[Chorus]
[00:08.00]후렴 가사 하나
[00:12.00]후렴 가사 둘
''');

StageModeState _state({
  double pos = 9.0,
  Lyrics? lyrics,
  TrackKind kind = TrackKind.mr,
  TrackKind? pairKind,
  bool locked = false,
  bool pendingChorus = false,
}) {
  final g = _grid();
  final q = SectionQueue()..setBook(_book(g), grid: g);
  q.tick(posSec: pos, playing: true, durationSec: 16);
  if (pendingChorus) {
    q.armJump(2);
    q.tick(posSec: pos, playing: true, durationSec: 16);
  }
  return StageModeState(
    title: '테스트 찬양',
    snapshot: q.snapshot(posSec: pos, playing: true, durationSec: 16),
    pad: const WorshipPadState(),
    locked: locked,
    kind: kind,
    lyrics: lyrics,
    posSec: pos,
    pairKind: pairKind,
  );
}

class _Rig {
  _Rig(this.tester, this.notifier, this.log);
  final WidgetTester tester;
  final ValueNotifier<StageModeState> notifier;
  final List<String> log;

  String text(String key) =>
      tester.widget<Text>(find.byKey(ValueKey(key))).data ?? '';

  Future<void> update(StageModeState next) async {
    notifier.value = next;
    await tester.pump();
  }
}

Future<_Rig> _pump(
  WidgetTester tester, {
  required StageModeState initial,
  Size size = const Size(360, 800),
  bool withPair = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final notifier = ValueNotifier<StageModeState>(initial);
  final log = <String>[];
  addTearDown(notifier.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: Palette.theme(),
      home: StageModeScreen(
        state: notifier,
        onJump: (i) => log.add('jump:$i'),
        onToggleLoop: () => log.add('loop'),
        onPlayPause: () => log.add('play'),
        onPadEnabled: (_) {},
        onPadKey: (_) {},
        onPadKeep: (_) {},
        onLock: () {},
        onUnlock: () {},
        onSwitchPair: withPair ? () => log.add('switch') : null,
      ),
    ),
  );
  await tester.pump();
  return _Rig(tester, notifier, log);
}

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

  testWidgets('가사가 없으면 가사 패널이 나오지 않는다(기존 레이아웃 그대로)', (tester) async {
    await _pump(tester, initial: _state());
    expect(find.byKey(const ValueKey('stage-lyrics-panel')), findsNothing);
    expect(find.byKey(const ValueKey('stage-now-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-next-panel')), findsOneWidget);
  });

  testWidgets('타임스탬프가 있으면 현재 줄과 다음 줄을 크게, 현재 줄 태그 배지를 보여 준다', (tester) async {
    final rig = await _pump(
      tester,
      initial: _state(pos: 9.0, lyrics: _timedLyrics()),
    );
    expect(find.byKey(const ValueKey('stage-lyrics-panel')), findsOneWidget);
    // NOW/NEXT 패널 아래에 가사 패널이 있다.
    final nowY = tester
        .getTopLeft(find.byKey(const ValueKey('stage-next-panel')))
        .dy;
    final lyricsY = tester
        .getTopLeft(find.byKey(const ValueKey('stage-lyrics-panel')))
        .dy;
    expect(lyricsY, greaterThan(nowY));

    expect(rig.text('stage-lyric-now'), '후렴 가사 하나');
    expect(rig.text('stage-lyric-next'), '후렴 가사 둘');
    // 현재 줄(후렴)의 태그 배지.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stage-lyric-tag')),
        matching: find.text('후렴'),
      ),
      findsOneWidget,
    );
    // 가사 패널이 원래 있던 NOW/NEXT 라벨을 가리지 않는다.
    expect(find.byKey(const ValueKey('stage-now-label')), findsOneWidget);

    // 8초 전으로 가면 절 가사로 바뀐다.
    await rig.update(_state(pos: 3.0, lyrics: _timedLyrics()));
    expect(rig.text('stage-lyric-now'), '첫 절 가사 하나');
    expect(rig.text('stage-lyric-next'), '첫 절 가사 둘');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stage-lyric-tag')),
        matching: find.text('절'),
      ),
      findsOneWidget,
    );

    // 첫 줄 전: «아직 시작 전» + 다음 줄로 첫 줄.
    await rig.update(_state(pos: 0.5, lyrics: _timedLyrics()));
    expect(rig.text('stage-lyric-now'), '아직 시작 전');
    expect(rig.text('stage-lyric-next'), '첫 절 가사 하나');

    // 마지막 줄에서는 다음 줄이 없다.
    await rig.update(_state(pos: 15.0, lyrics: _timedLyrics()));
    expect(rig.text('stage-lyric-now'), '후렴 가사 둘');
    expect(find.byKey(const ValueKey('stage-lyric-next')), findsNothing);
  });

  testWidgets('싱크 없는 가사는 스크롤되는 깔끔한 목록으로, 태그 배지와 함께 보여 준다', (tester) async {
    final text = Lyrics.parseText('''
[절]
시간 없는 가사 하나
시간 없는 가사 둘

[후렴]
시간 없는 후렴 하나
시간 없는 후렴 둘
''');
    final rig = await _pump(tester, initial: _state(pos: 9.0, lyrics: text));
    expect(find.byKey(const ValueKey('stage-lyrics-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-lyric-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-lyric-now')), findsNothing);
    expect(find.text('시간 없는 가사 하나'), findsOneWidget);
    expect(find.text('시간 없는 후렴 둘'), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-lyric-tag')), findsNWidgets(4));
    // 위치가 바뀌어도 목록은 그대로(자동 하이라이트 없음).
    await rig.update(_state(pos: 12.0, lyrics: text));
    expect(find.byKey(const ValueKey('stage-lyric-now')), findsNothing);
  });

  testWidgets('Whisper 가사(단어별 시간)도 현재 줄·다음 줄로 보여 준다', (tester) async {
    final heard = Lyrics([
      LyricLine([const LyricWord(2.0, '옛'), const LyricWord(2.5, '가사')], 5.0),
      LyricLine([const LyricWord(5.0, '다음'), const LyricWord(5.5, '줄')], 8.0),
    ], length: 16);
    final rig = await _pump(tester, initial: _state(pos: 3.0, lyrics: heard));
    expect(rig.text('stage-lyric-now'), '옛 가사');
    expect(rig.text('stage-lyric-next'), '다음 줄');
  });

  testWidgets('짝이 있으면 머리줄에 AR/MR 전환 버튼(48dp)이 생기고 한 번에 전환한다', (tester) async {
    final rig = await _pump(
      tester,
      initial: _state(pairKind: TrackKind.ar),
      withPair: true,
    );
    final btn = find.byKey(const ValueKey('stage-pair-switch'));
    expect(btn, findsOneWidget);
    expect(
      tester.getSize(btn).height,
      greaterThanOrEqualTo(Sizes.minTouchTarget),
    );
    expect(find.descendant(of: btn, matching: find.text('AR')), findsOneWidget);
    await tester.tap(btn);
    await tester.pump();
    expect(rig.log, contains('switch'));

    // 짝이 없으면 버튼도 없다.
    await rig.update(_state(pairKind: null));
    expect(find.byKey(const ValueKey('stage-pair-switch')), findsNothing);
  });

  testWidgets('섹션 «?» 버튼(48dp)을 누르면 가이드 시트가 열린다', (tester) async {
    await _pump(tester, initial: _state());
    final btn = find.byKey(const ValueKey('stage-section-guide'));
    expect(btn, findsOneWidget);
    final size = tester.getSize(btn);
    expect(size.width, greaterThanOrEqualTo(Sizes.minTouchTarget));
    expect(size.height, greaterThanOrEqualTo(Sizes.minTouchTarget));
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('section-guide-sheet')), findsOneWidget);
    expect(find.text('인(Intro · 전주)'), findsOneWidget);
    expect(find.text('후렴(Chorus · 싸비)'), findsOneWidget);
    expect(find.text('브릿지(Bridge)'), findsOneWidget);
  });

  testWidgets('320×568: 마커 6개·긴 가사·태그·짝 버튼이 함께 있어도 넘치지 않는다', (tester) async {
    final g = _grid();
    var b = SectionBook();
    b = b.add(SectionType.intro, 0.02, grid: g).book;
    b = b.add(SectionType.verse, 2.1, grid: g).book;
    b = b.add(SectionType.preChorus, 4.1, grid: g).book;
    b = b.add(SectionType.chorus, 6.1, grid: g).book;
    b = b.add(SectionType.bridge, 10.1, grid: g).book;
    b = b.add(SectionType.outro, 12.1, grid: g).book;
    final q = SectionQueue()..setBook(b, grid: g);
    q.tick(posSec: 6.5, playing: true, durationSec: 16);
    final long = Lyrics.parseLrc(
      '[Chorus]\n[00:06.00]아주 길고 긴 후렴 가사 테스트 가나다라마바사 아자차카타파하\n'
      '[00:09.00]다음 후렴 가사도 아주 길게 테스트 가나다라마바사 아자차카타파하',
    );
    final state = StageModeState(
      title: '아주 긴 제목의 찬양 테스트 가나다라마바사',
      snapshot: q.snapshot(posSec: 6.5, playing: true, durationSec: 16),
      pad: const WorshipPadState().setEnabled(true),
      locked: false,
      kind: TrackKind.mr,
      pairKind: TrackKind.ar,
      lyrics: long,
      posSec: 6.5,
    );
    await _pump(
      tester,
      initial: state,
      size: const Size(320, 568),
      withPair: true,
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('stage-lyrics-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-pair-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-section-guide')), findsOneWidget);

    // 싱크 없는 긴 가사도 320 폭에서 넘치지 않는다.
    final many = Lyrics.parseText(
      List.generate(10, (i) => '[후렴]<$i>\n아주 길고 긴 가사 $i 가나다라마바사').join('\n'),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pump(
      tester,
      initial: StageModeState(
        title: '긴 제목',
        snapshot: state.snapshot,
        pad: state.pad,
        locked: false,
        lyrics: many,
        posSec: 6.5,
      ),
      size: const Size(320, 568),
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('stage-lyric-list')), findsOneWidget);
  });
}
