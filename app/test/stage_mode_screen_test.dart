// Stage Mode 화면 위젯 테스트: NOW/NEXT 렌더링, 예약 점프 표시, 섹션 타일·루프·패드 콜백,
// 서비스 락(켜기·나가기/뒤로가기 차단·길게 눌러 해제 확인).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/engine/section_queue.dart';
import 'package:open_stems/engine/worship_pad.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/stage_mode_screen.dart';
import 'package:open_stems/ui/palette.dart';

/// 120 BPM 4/4, 8마디: 박 0.5초, 마디 2초.
BeatGrid _grid() {
  const beat = 0.5;
  final beats = [for (var i = 0; i < 32; i++) i * beat];
  final downs = [for (var i = 0; i < 32; i += 4) i * beat];
  return BeatGrid(beats, downs, 120, 16);
}

/// 인(1마디) · 절(2~3마디) · 후렴(4~6마디) · 브릿지(7~8마디).
SectionBook _book(BeatGrid g) {
  var b = SectionBook();
  b = b.add(SectionType.intro, 0.02, grid: g).book;
  b = b.add(SectionType.verse, 2.1, grid: g).book;
  b = b.add(SectionType.chorus, 6.1, grid: g).book;
  b = b.add(SectionType.bridge, 12.1, grid: g).book;
  return b;
}

/// [pos]초에서의 화면 상태. [pendingChorus]면 후렴으로 점프를 예약한다.
StageModeState _state({
  double pos = 3.25,
  bool playing = true,
  bool pendingChorus = false,
  WorshipPadState pad = const WorshipPadState(),
  bool locked = false,
}) {
  final g = _grid();
  final q = SectionQueue()..setBook(_book(g), grid: g);
  q.tick(posSec: pos, playing: playing, durationSec: 16);
  if (pendingChorus) {
    q.armJump(2);
    q.tick(posSec: pos, playing: playing, durationSec: 16);
  }
  return StageModeState(
    title: '테스트 찬양',
    snapshot: q.snapshot(posSec: pos, playing: playing, durationSec: 16),
    pad: pad,
    locked: locked,
  );
}

/// 부모(_MixerScreenState) 역할: 상태를 들고 콜백을 기록하며 화면에 흘려보낸다.
class _Harness extends StatefulWidget {
  const _Harness({required this.initial, required this.log});
  final StageModeState initial;
  final List<String> log;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  late final ValueNotifier<StageModeState> _state = ValueNotifier(
    widget.initial,
  );

  StageModeState get _s => _state.value;

  void _set({StageModeState? next, bool? locked, WorshipPadState? pad}) {
    _state.value =
        next ??
        StageModeState(
          title: _s.title,
          snapshot: _s.snapshot,
          pad: pad ?? _s.pad,
          locked: locked ?? _s.locked,
          tempoPct: _s.tempoPct,
        );
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: Palette.theme(),
    home: StageModeScreen(
      state: _state,
      onJump: (i) => widget.log.add('jump:$i'),
      onToggleLoop: () => widget.log.add('loop'),
      onPlayPause: () => widget.log.add('play'),
      onPadEnabled: (v) {
        widget.log.add('padEnabled:$v');
        _set(pad: _s.pad.setEnabled(v));
      },
      onPadKey: (k) {
        widget.log.add('padKey:${k.name}');
        _set(pad: _s.pad.setKey(k));
      },
      onPadKeep: (v) {
        widget.log.add('padKeep:$v');
        _set(pad: _s.pad.withKeepOnStop(v));
      },
      onLock: () {
        widget.log.add('lock');
        _set(locked: true);
      },
      onUnlock: () {
        widget.log.add('unlock');
        _set(locked: false);
      },
    ),
  );
}

Future<List<String>> _pumpScreen(
  WidgetTester tester,
  StageModeState initial,
) async {
  final log = <String>[];
  tester.view.physicalSize = const Size(800, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_Harness(initial: initial, log: log));
  await tester.pump();
  return log;
}

String _textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data ?? '';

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

  testWidgets('NOW/NEXT·마디·박자·섹션 타일·루프·패드 상태를 보여 준다', (tester) async {
    final pad = const WorshipPadState().setKey(PadKey.g).setEnabled(true);
    await _pumpScreen(tester, _state(pos: 3.25, pad: pad));

    expect(find.text('NOW'), findsOneWidget);
    expect(find.text('NEXT'), findsOneWidget);
    expect(_textOf(tester, 'stage-now-label'), '절');
    expect(_textOf(tester, 'stage-next-label'), '후렴');
    expect(_textOf(tester, 'stage-bar-count'), '마디 2 / 8');
    expect(_textOf(tester, 'stage-beat-count'), '3 / 4박');
    expect(_textOf(tester, 'stage-now-remaining'), '남은 2마디');
    expect(_textOf(tester, 'stage-to-boundary'), '다음 마디까지 1.5박');
    expect(_textOf(tester, 'stage-next-meta'), '2마디 뒤');

    // 원터치 섹션 점프 그리드: 마커마다 타일 하나, 지금 섹션에는 '지금' 표시.
    for (final id in ['intro', 'verse', 'chorus', 'bridge']) {
      expect(find.byKey(ValueKey('stage-jump-$id')), findsOneWidget);
    }
    expect(find.text('마디 2 · 지금'), findsOneWidget);
    expect(find.text('마디 4'), findsOneWidget);
    expect(find.text('아웃'), findsNothing);

    // 루프 토글(꺼짐), 패드 상태·빠른 제어, 재생 버튼.
    expect(find.text('현재 섹션 반복'), findsOneWidget);
    expect(_textOf(tester, 'stage-pad-status'), 'G 키 재생 중');
    expect(find.byKey(const ValueKey('stage-pad-toggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-pad-keep')), findsOneWidget);
    for (final k in PadKey.values) {
      expect(find.byKey(ValueKey('stage-pad-key-${k.name}')), findsOneWidget);
    }
    expect(find.text('일시정지'), findsOneWidget); // 재생 중이면 일시정지 버튼
    expect(find.byKey(const ValueKey('stage-lock-banner')), findsNothing);
  });

  testWidgets('예약 점프는 NEXT 자리에 대상과 "다음 마디에 실행"으로 보인다', (tester) async {
    await _pumpScreen(tester, _state(pos: 3.5, pendingChorus: true));

    expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);
    expect(find.text('다음 마디에 실행'), findsOneWidget);
    expect(_textOf(tester, 'stage-next-label'), '후렴');
    expect(_textOf(tester, 'stage-next-meta'), contains('예약됨 · 다음 마디 첫 박에 실행'));
    // 예약된 타일에도 표시가 붙는다.
    expect(find.text('마디 4 · 예약'), findsOneWidget);
  });

  testWidgets('루프 중이면 반복 중 표시와 끄기 문구가 보인다', (tester) async {
    final g = _grid();
    final q = SectionQueue()..setBook(_book(g), grid: g);
    q.tick(posSec: 3.0, playing: true, durationSec: 16);
    q.toggleLoop();
    q.tick(posSec: 3.0, playing: true, durationSec: 16);
    final s = StageModeState(
      title: '테스트 찬양',
      snapshot: q.snapshot(posSec: 3.0, playing: true, durationSec: 16),
      pad: const WorshipPadState(),
      locked: false,
    );
    await _pumpScreen(tester, s);

    expect(_textOf(tester, 'stage-loop-status'), '반복 중: 절');
    expect(find.text('섹션 반복 끄기 · 절'), findsOneWidget);
    expect(find.text('마디 2 · 지금 · 반복'), findsOneWidget);
  });

  testWidgets('마커가 없으면 안내만 있고 점프 타일은 없다', (tester) async {
    final q = SectionQueue();
    final s = StageModeState(
      title: '빈 곡',
      snapshot: q.snapshot(posSec: 0, playing: false, durationSec: 16),
      pad: const WorshipPadState(),
      locked: false,
    );
    await _pumpScreen(tester, s);
    expect(_textOf(tester, 'stage-now-label'), '마커 없음');
    expect(_textOf(tester, 'stage-next-label'), '—');
    expect(
      _textOf(tester, 'stage-next-meta'),
      contains('믹서 화면에서 섹션 마커를 먼저 찍어 주세요'),
    );
    expect(find.byKey(const ValueKey('stage-jump-verse')), findsNothing);
    expect(find.text('재생'), findsOneWidget);
  });

  testWidgets('섹션 타일·루프·재생·패드 콜백이 불린다', (tester) async {
    final pad = const WorshipPadState().setKey(PadKey.c).setEnabled(true);
    final log = await _pumpScreen(tester, _state(pos: 3.25, pad: pad));

    await tester.tap(find.byKey(const ValueKey('stage-jump-bridge')));
    await tester.pump();
    expect(log.last, 'jump:3');

    await tester.tap(find.byKey(const ValueKey('stage-jump-verse')));
    await tester.pump();
    expect(log.last, 'jump:1');

    await tester.tap(find.byKey(const ValueKey('stage-loop')));
    await tester.pump();
    expect(log.last, 'loop');

    await tester.tap(find.byKey(const ValueKey('stage-play')));
    await tester.pump();
    expect(log.last, 'play');

    // 패드 빠른 제어: 키 변경, Keep 켜기, 패드 끄기.
    await tester.tap(find.byKey(const ValueKey('stage-pad-key-g')));
    await tester.pump();
    expect(log.last, 'padKey:g');
    expect(_textOf(tester, 'stage-pad-status'), startsWith('G 키'));

    await tester.tap(find.byKey(const ValueKey('stage-pad-keep')));
    await tester.pump();
    expect(log.last, 'padKeep:true');

    await tester.tap(find.byKey(const ValueKey('stage-pad-toggle')));
    await tester.pump();
    expect(log.last, 'padEnabled:false');
    expect(_textOf(tester, 'stage-pad-status'), '꺼짐');
  });

  testWidgets('패드 상태 문구: 유지 중·페이드아웃·꺼짐', (tester) async {
    final base = const WorshipPadState().setKey(PadKey.d).setEnabled(true);
    final held = await _pumpScreen(
      tester,
      _state(pad: base.onStop()), // Keep Pad 꺼짐 → 페이드아웃
    );
    expect(held, isEmpty);
    expect(_textOf(tester, 'stage-pad-status'), '4초 페이드아웃 중');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    await _pumpScreen(
      tester,
      _state(pad: base.withKeepOnStop(true).onStop()), // 유지
    );
    expect(_textOf(tester, 'stage-pad-status'), 'D 키 유지 중');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    await _pumpScreen(tester, _state());
    expect(_textOf(tester, 'stage-pad-status'), '꺼짐');
  });

  group('서비스 락', () {
    testWidgets('켜면 배너가 보이고 나가기·시스템 뒤로가기가 막히며, 점프는 그대로 된다', (tester) async {
      final log = await _pumpScreen(tester, _state(pos: 3.25));

      await tester.tap(find.byKey(const ValueKey('stage-lock')));
      await tester.pump();
      expect(log.last, 'lock');
      expect(find.byKey(const ValueKey('stage-lock-banner')), findsOneWidget);
      expect(
        find.textContaining('서비스 락 켜짐 · 허용: 섹션 점프·반복·패드·재생/일시정지'),
        findsOneWidget,
      );

      // 나가기 버튼: 안내만 뜨고 화면은 그대로.
      await tester.tap(find.byKey(const ValueKey('stage-exit')));
      await tester.pump();
      expect(find.byKey(const ValueKey('stage-now-label')), findsOneWidget);
      expect(find.text('서비스 락 중이에요 — 자물쇠를 2초 길게 눌러 해제하세요'), findsOneWidget);

      // 시스템 뒤로가기도 막힌다.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byKey(const ValueKey('stage-now-label')), findsOneWidget);

      // 락 중에도 섹션 점프(안전한 제어)는 동작한다.
      await tester.tap(find.byKey(const ValueKey('stage-jump-chorus')));
      await tester.pump();
      expect(log.last, 'jump:2');

      // 짧게 눌러서는 풀리지 않는다(1초만 누름).
      final center = tester.getCenter(find.byKey(const ValueKey('stage-lock')));
      final short = await tester.startGesture(center);
      await tester.pump(const Duration(seconds: 1));
      await short.up();
      await tester.pumpAndSettle();
      expect(find.text('서비스 락을 해제할까요?'), findsNothing);
      expect(find.byKey(const ValueKey('stage-lock-banner')), findsOneWidget);
    });

    testWidgets('2초 길게 누르면 확인 대화상자가 뜨고, 취소하면 유지·해제하면 풀린다', (tester) async {
      final log = await _pumpScreen(tester, _state(locked: true));
      expect(find.byKey(const ValueKey('stage-lock-banner')), findsOneWidget);

      final center = tester.getCenter(find.byKey(const ValueKey('stage-lock')));

      // 길게 눌러 대화상자 → 취소.
      final g1 = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 2600));
      await g1.up();
      await tester.pumpAndSettle();
      expect(find.text('서비스 락을 해제할까요?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('service-lock-cancel')));
      await tester.pumpAndSettle();
      expect(log.contains('unlock'), isFalse);
      expect(find.byKey(const ValueKey('stage-lock-banner')), findsOneWidget);

      // 다시 길게 눌러 해제 확인.
      final g2 = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 2600));
      await g2.up();
      await tester.pumpAndSettle();
      expect(find.text('서비스 락을 해제할까요?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stage-lock-confirm')));
      await tester.pumpAndSettle();
      expect(log.last, 'unlock');
      expect(find.byKey(const ValueKey('stage-lock-banner')), findsNothing);
    });

    testWidgets('락 중에도 패드·재생은 조작할 수 있다', (tester) async {
      final log = await _pumpScreen(tester, _state(locked: true));
      await tester.tap(find.byKey(const ValueKey('stage-play')));
      await tester.pump();
      expect(log.last, 'play');
      await tester.tap(find.byKey(const ValueKey('stage-pad-toggle')));
      await tester.pump();
      expect(log.last, 'padEnabled:true');
      await tester.tap(find.byKey(const ValueKey('stage-loop')));
      await tester.pump();
      expect(log.last, 'loop');
    });
  });
}
