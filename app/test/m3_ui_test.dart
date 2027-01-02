// M3 UI 검증: Stage Mode / 워십 패드 바 / 섹션 마커 바 / 믹서 프리셋.
//  - 표면 톤 역할(테두리 대신 surface container·container/on-container 쌍)
//  - marcas·박자·시간 숫자의 tabular 숫자(tnum)
//  - 모든 인터랙티브 칩·버튼 48×48 dp 이상, 좁은 가로폭(320/360) 오버플로 없음
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/openstems_ffi.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/engine/section_queue.dart';
import 'package:open_stems/engine/stem_player.dart';
import 'package:open_stems/engine/worship_pad.dart';
import 'package:open_stems/engine/worship_pad_bridge.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/mixer_screen.dart';
import 'package:open_stems/stage_mode_screen.dart';
import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/section_marker_bar.dart';
import 'package:open_stems/ui/theme.dart';
import 'package:open_stems/ui/worship_pad_bar.dart';
import 'package:open_stems/worship_presets.dart';

/// 120 BPM 4/4, 8마디: 박 0.5초, 마디 2초.
BeatGrid _grid() {
  const beat = 0.5;
  final beats = [for (var i = 0; i < 32; i++) i * beat];
  final downs = [for (var i = 0; i < 32; i += 4) i * beat];
  return BeatGrid(beats, downs, 120, 16);
}

/// 인(1) · 절(2~3) · 프리(3~4) · 후렴(4~6) · 브릿지(7~8) · 아웃(8) — 마커 6개.
SectionBook _sixMarkers() {
  final g = _grid();
  var b = SectionBook();
  b = b.add(SectionType.intro, 0.02, grid: g).book;
  b = b.add(SectionType.verse, 2.1, grid: g).book;
  b = b.add(SectionType.preChorus, 4.1, grid: g).book;
  b = b.add(SectionType.chorus, 6.1, grid: g).book;
  b = b.add(SectionType.bridge, 12.1, grid: g).book;
  b = b.add(SectionType.outro, 14.1, grid: g).book;
  return b;
}

StageModeState _stageState({
  double pos = 3.25,
  bool pending = false,
  bool looping = false,
  bool locked = false,
  bool playing = true,
  WorshipPadState pad = const WorshipPadState(),
}) {
  final g = _grid();
  final q = SectionQueue()..setBook(_sixMarkers(), grid: g);
  q.tick(posSec: pos, playing: playing, durationSec: 16);
  if (looping) {
    q.toggleLoop();
    q.tick(posSec: pos, playing: playing, durationSec: 16);
  }
  // 반복을 켜면 대기 중인 점프가 풀리므로 예약은 마지막에 건다.
  if (pending) {
    q.armJump(3); // 후렴
    q.tick(posSec: pos, playing: playing, durationSec: 16);
  }
  return StageModeState(
    title: '테스트 찬양',
    snapshot: q.snapshot(posSec: pos, playing: playing, durationSec: 16),
    pad: pad,
    locked: locked,
  );
}

Widget _stageApp(StageModeState state) {
  final notifier = ValueNotifier<StageModeState>(state);
  return MaterialApp(
    theme: Palette.theme(),
    home: StageModeScreen(
      state: notifier,
      onJump: (_) {},
      onToggleLoop: () {},
      onPlayPause: () {},
      onPadEnabled: (_) {},
      onPadKey: (_) {},
      onPadKeep: (_) {},
      onLock: () {},
      onUnlock: () {},
    ),
  );
}

bool _tabular(TextStyle? style) =>
    style?.fontFeatures?.any((f) => f.feature == 'tnum') ?? false;

void _expectMinTarget(WidgetTester tester, Finder finder, String what) {
  final size = tester.getSize(finder);
  expect(
    size.width,
    greaterThanOrEqualTo(Sizes.minTouchTarget),
    reason: '$what width ${size.width}',
  );
  expect(
    size.height,
    greaterThanOrEqualTo(Sizes.minTouchTarget),
    reason: '$what height ${size.height}',
  );
}

BoxDecoration _decorationOf(WidgetTester tester, String key) =>
    tester.widget<Container>(find.byKey(ValueKey(key))).decoration!
        as BoxDecoration;

void main() {
  setUp(() {
    spanish = false;
    korean = true;
    debugLocaleOverride = null;
    Palette.light = false;
  });
  tearDown(() {
    spanish = true;
    korean = false;
    Palette.light = false;
  });

  group('Stage Mode — M3 표면 톤', () {
    testWidgets(
      'NOW=surfaceContainerHigh, NEXT=surfaceContainer, 예약 배지=primaryContainer/onPrimaryContainer',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_stageApp(_stageState()));
        await tester.pump();
        expect(
          _decorationOf(tester, 'stage-now-panel').color,
          DarkTokens.surfaceContainerHigh,
        );
        expect(
          _decorationOf(tester, 'stage-next-panel').color,
          DarkTokens.surfaceContainer,
        );
        expect(find.byKey(const ValueKey('stage-pending-badge')), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        await tester.pumpWidget(_stageApp(_stageState(pending: true)));
        await tester.pump();
        expect(
          _decorationOf(tester, 'stage-next-panel').color,
          DarkTokens.surfaceContainerHigh,
        );
        final badge = _decorationOf(tester, 'stage-pending-badge').color;
        expect(badge, DarkTokens.primaryContainer);
        final badgeText = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('stage-pending-badge')),
            matching: find.byType(Text),
          ),
        );
        expect(badgeText.style?.color, DarkTokens.onPrimaryContainer);
        // 예약 타일은 tertiaryContainer / onTertiaryContainer 쌍.
        final tile = tester.widget<Material>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('stage-jump-chorus')),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(tile.color, DarkTokens.tertiaryContainer);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('하단 엄지 존은 surfaceContainerLow 위에 재생·락·루프를 둔다', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_stageApp(_stageState()));
      await tester.pump();
      expect(
        _decorationOf(tester, 'stage-thumb-zone').color,
        DarkTokens.surfaceContainerLow,
      );
      for (final key in ['stage-play', 'stage-lock', 'stage-loop']) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      // 셋 다 같은 하단 존(엄지 존) 안에 있다.
      final zone = find.byKey(const ValueKey('stage-thumb-zone'));
      for (final key in ['stage-play', 'stage-lock', 'stage-loop']) {
        expect(
          find.descendant(of: zone, matching: find.byKey(ValueKey(key))),
          findsOneWidget,
          reason: '$key in thumb zone',
        );
      }
    });

    testWidgets('마디·박자·남은 마디·다음 마디까지 숫자는 tabular(tnum)를 쓴다', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_stageApp(_stageState(looping: true)));
      await tester.pump();
      for (final key in [
        'stage-bar-count',
        'stage-beat-count',
        'stage-now-remaining',
        'stage-to-boundary',
        'stage-loop-status',
        'stage-next-meta',
      ]) {
        final text = tester.widget<Text>(find.byKey(ValueKey(key)));
        expect(_tabular(text.style), isTrue, reason: key);
      }
    });
  });

  group('Stage Mode — 터치 영역·오버플로', () {
    testWidgets('모든 인터랙티브 타깃이 48×48 dp 이상', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _stageApp(_stageState(pad: const WorshipPadState())),
      );
      await tester.pump();

      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('stage-exit')),
        'stage-exit',
      );
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('stage-play')),
        'stage-play',
      );
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('stage-lock')),
        'stage-lock',
      );
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('stage-loop')),
        'stage-loop',
      );
      for (final k in PadKey.values) {
        _expectMinTarget(
          tester,
          find.byKey(ValueKey('stage-pad-key-${k.name}')),
          'stage-pad-key-${k.name}',
        );
      }
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('stage-pad-toggle')),
        'stage-pad-toggle',
      );
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('stage-pad-keep')),
        'stage-pad-keep',
      );
      for (final type in SectionType.values) {
        _expectMinTarget(
          tester,
          find.byKey(ValueKey('stage-jump-${type.id}')),
          'stage-jump-${type.id}',
        );
      }
    });

    testWidgets('320×568 좁은 화면 + 마커 6개 + 락 + 예약 + 루프에서도 오버플로 없음', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _stageApp(_stageState(pending: true, looping: true, locked: true)),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      // 예약 배지와 락 배너가 그대로 보인다.
      expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('stage-lock-banner')), findsOneWidget);
      // 예약 타일도 48 dp 이상.
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('stage-jump-chorus')),
        'stage-jump-chorus',
      );
    });
  });

  group('워십 패드 바 — M3 카드·48dp·오버플로', () {
    Widget app(WorshipPadState state) => MaterialApp(
      theme: Palette.theme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: WorshipPadBar(
            state: state,
            onEnabled: (_) {},
            onKey: (_) {},
            onTone: (_) {},
            onMotion: (_) {},
            onVolume: (_) {},
            onKeep: (_) {},
          ),
        ),
      ),
    );

    testWidgets('360 폭: 카드는 surfaceContainerLow, 12키·스위치·슬라이더 모두 48 dp 이상', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(app(const WorshipPadState()));
      await tester.pump();
      expect(tester.takeException(), isNull);

      final card = tester.widget<Material>(
        find.byKey(const ValueKey('pad-card')),
      );
      expect(card.color, DarkTokens.surfaceContainerLow);
      for (final k in PadKey.values) {
        _expectMinTarget(
          tester,
          find.byKey(ValueKey('pad-key-${k.name}')),
          'pad-key-${k.name}',
        );
      }
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('pad-toggle')),
        'pad-toggle',
      );
      _expectMinTarget(
        tester,
        find.byKey(const ValueKey('pad-keep')),
        'pad-keep',
      );
      for (final key in ['pad-tone', 'pad-motion', 'pad-volume']) {
        expect(
          tester.getSize(find.byKey(ValueKey(key))).height,
          greaterThanOrEqualTo(Sizes.minTouchTarget),
          reason: key,
        );
      }
      // 값 표시(80 %)는 tabular 숫자.
      final pct = tester.widget<Text>(find.text('80 %'));
      expect(_tabular(pct.style), isTrue);
    });

    testWidgets('320 폭에서도 넘치지 않는다', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(app(const WorshipPadState().setEnabled(true)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      for (final k in PadKey.values) {
        _expectMinTarget(
          tester,
          find.byKey(ValueKey('pad-key-${k.name}')),
          'pad-key-${k.name}',
        );
      }
    });
  });

  group('섹션 마커 바 — M3 카드·48dp·오버플로', () {
    Widget app(SectionBook book, {Duration? position}) => MaterialApp(
      theme: Palette.theme(),
      home: Scaffold(
        body: SectionMarkerBar(
          book: book,
          position: position,
          onAdd: (_) {},
          onSeek: (_) {},
          onDelete: (_) {},
          onRename: (_, _) {},
          onUndo: () {},
        ),
      ),
    );

    SectionBook twoMarkers() {
      final g = _grid();
      var b = SectionBook();
      b = b.add(SectionType.verse, 2.1, grid: g).book;
      b = b.add(SectionType.chorus, 6.1, grid: g).book;
      return b;
    }

    testWidgets(
      '360 폭: 6개 섹션 버튼·되돌리기·이름/삭제 모두 48 dp, 지금 마커는 primaryContainer',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          app(twoMarkers(), position: const Duration(seconds: 3)),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final card = tester.widget<Material>(
          find.byKey(const ValueKey('section-card')),
        );
        expect(card.color, DarkTokens.surfaceContainerLow);
        for (final type in SectionType.values) {
          _expectMinTarget(
            tester,
            find.byKey(ValueKey('section-add-${type.id}')),
            'section-add-${type.id}',
          );
        }
        _expectMinTarget(
          tester,
          find.byKey(const ValueKey('section-undo')),
          'section-undo',
        );
        for (final id in ['verse', 'chorus']) {
          _expectMinTarget(
            tester,
            find.byKey(ValueKey('section-chip-$id')),
            'section-chip-$id',
          );
          _expectMinTarget(
            tester,
            find.byKey(ValueKey('section-rename-$id')),
            'section-rename-$id',
          );
          _expectMinTarget(
            tester,
            find.byKey(ValueKey('section-delete-$id')),
            'section-delete-$id',
          );
        }
        // 지금 구간(절)은 primaryContainer / onPrimaryContainer 톤.
        final chip = tester.widget<Material>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('section-chip-verse')),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(chip.color, DarkTokens.primaryContainer);
        // 시각·마디 텍스트는 tabular 숫자.
        final meta = tester.widget<Text>(find.text('0:02 · 마디 2 스냅'));
        expect(_tabular(meta.style), isTrue);
      },
    );

    testWidgets('320 폭: 섹션 버튼 줄이 가로 스크롤로 바뀌어 48 dp를 지키고 넘치지 않는다', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(app(twoMarkers()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      for (final type in SectionType.values) {
        _expectMinTarget(
          tester,
          find.byKey(ValueKey('section-add-${type.id}')),
          'section-add-${type.id}',
        );
      }
    });
  });

  group('믹서 화면 — 프리셋 4종·M3 선택 피드백·오버플로', () {
    testWidgets(
      '360 폭 믹서: 프리셋 칩 4종 48 dp, 선택 시 primaryContainer+primary 테두리, 오버플로 없음',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final dir = Directory.systemTemp.createTempSync('lw_m3_mixer_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final fake = _FakePlayer();

        await tester.pumpWidget(
          MaterialApp(
            theme: Palette.theme(),
            home: MixerScreen(
              title: '테스트 곡',
              stemsDir: dir.path,
              modelsDir: '${dir.path}/models',
              threads: 2,
              player: fake,
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull);

        final card = tester.widget<Material>(
          find.byKey(const ValueKey('preset-card')),
        );
        expect(card.color, DarkTokens.surfaceContainerLow);

        for (final p in WorshipPreset.values) {
          final finder = find.byKey(ValueKey('preset-${p.name}'));
          expect(finder, findsOneWidget, reason: p.name);
          _expectMinTarget(tester, finder, 'preset-${p.name}');
        }

        // 풀밴드 선택 → primaryContainer / onPrimaryContainer + primary 테두리.
        await tester.tap(find.byKey(const ValueKey('preset-fullBand')));
        await tester.pump();
        final full = tester.widget<ChoiceChip>(
          find.byKey(const ValueKey('preset-fullBand')),
        );
        expect(full.selected, isTrue);
        expect(full.selectedColor, DarkTokens.primaryContainer);
        expect(full.labelStyle?.color, DarkTokens.onPrimaryContainer);
        expect(full.side?.color, DarkTokens.primary);
        expect(tester.takeException(), isNull);

        // 라이브 탭으로 가도 360 폭에서 넘치지 않고 패드 칩이 48 dp 이상.
        await tester.tap(find.text('라이브'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.byKey(const ValueKey('pad-key-c')));
        _expectMinTarget(
          tester,
          find.byKey(const ValueKey('pad-key-c')),
          'pad-key-c',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}

class _FakePlayer implements StemPlayer {
  @override
  final WorshipPadBridge pad = WorshipPadBridge(
    PadSymbols(
      available: (p) => 0,
      setEnabled: (p, v) {},
      setKey: (p, v) {},
      setTone: (p, v) {},
      setMotion: (p, v) {},
      setVolume: (p, v) {},
      setKeepOnStop: (p, v) {},
      setFadeSec: (p, v) {},
      setCrossfadeSec: (p, v) {},
      transportPlay: (p) {},
      transportStop: (p) {},
    ),
    Pointer<OsPlayer>.fromAddress(0x50),
  );

  bool _playing = false;
  int _pos = 0;

  @override
  final List<Stem> stems = const [
    Stem.drums,
    Stem.bass,
    Stem.other,
    Stem.vocals,
  ];

  @override
  bool get multitrack => true;

  @override
  int get length => 44100 * 30;

  @override
  Duration get duration => const Duration(seconds: 30);

  @override
  Duration get position => Duration(microseconds: _pos * 1000000 ~/ 44100);

  @override
  int get positionFrames => _pos;

  @override
  bool get playing => _playing;

  @override
  String? play() {
    _playing = true;
    return null;
  }

  @override
  void pause() => _playing = false;

  @override
  void seek(Duration d) => _pos = d.inMicroseconds * 44100 ~/ 1000000;

  @override
  void setGain(Stem s, double gain) {}

  @override
  void setSplit(bool on) {}

  @override
  void setSplitGain(Stem s, double left, double right) {}

  @override
  double level(Stem s) => 0;

  @override
  void setTempo(double tempo) {}

  @override
  void setPitch(int semitones) {}

  @override
  void setClicks(List<double> beats, List<double> downbeats) {}

  @override
  void setClickVolume(double v) {}

  @override
  void setLoop(Duration? start, Duration? end) {}

  @override
  void clearLoop() {}

  @override
  Future<Map<Stem, Float32List>> waveforms({int blocks = 800}) async => {
    for (final s in stems) s: Float32List(blocks),
  };

  @override
  Future<void> dispose() async {}
}
