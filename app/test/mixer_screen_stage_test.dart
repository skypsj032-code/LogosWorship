// 믹서 화면 ↔ 3단계(섹션 점프 예약·섹션 루프·Stage Mode·서비스 락) 연동 테스트.
// 네이티브 라이브러리 없이 가짜 재생자(StemPlayer 구현)를 넣어, Stage Mode에서 누른 섹션 타일과
// 루프가 다음 마디 경계에서 기존 엔진 API(seek / setLoop / clearLoop)로 나가는지 본다.
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/openstems_ffi.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/engine/stem_player.dart';
import 'package:open_stems/engine/worship_pad_bridge.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/mixer_screen.dart';
import 'package:open_stems/stage_mode_screen.dart';
import 'package:open_stems/ui/palette.dart';

/// 120 BPM 4/4, 8마디: 박 0.5초, 마디 2초, 곡 16초.
BeatGrid _grid() {
  const beat = 0.5;
  final beats = [for (var i = 0; i < 32; i++) i * beat];
  final downs = [for (var i = 0; i < 32; i += 4) i * beat];
  return BeatGrid(beats, downs, 120, 16);
}

SectionBook _book(BeatGrid g) {
  var b = SectionBook();
  b = b.add(SectionType.intro, 0.02, grid: g).book; // 1마디 (0~2초)
  b = b.add(SectionType.verse, 2.1, grid: g).book; // 2~3마디 (2~6초)
  b = b.add(SectionType.chorus, 6.1, grid: g).book; // 4~6마디 (6~12초)
  b = b.add(SectionType.bridge, 12.1, grid: g).book; // 7~8마디 (12~16초)
  return b;
}

WorshipPadBridge _noopPad() {
  void noop(Pointer<OsPlayer> p, int v) {}
  void noopD(Pointer<OsPlayer> p, double v) {}
  void none(Pointer<OsPlayer> p) {}
  return WorshipPadBridge(
    PadSymbols(
      available: (p) => 0,
      setEnabled: noop,
      setKey: noop,
      setTone: noopD,
      setMotion: noopD,
      setVolume: noopD,
      setKeepOnStop: noop,
      setFadeSec: noopD,
      setCrossfadeSec: noopD,
      transportPlay: none,
      transportStop: none,
    ),
    Pointer<OsPlayer>.fromAddress(0x40),
  );
}

/// 기록하는 가짜 재생자.
class _FakePlayer implements StemPlayer {
  @override
  final WorshipPadBridge pad = _noopPad();

  bool _playing = false;
  int _pos = 0;
  final seeks = <Duration>[];
  final loops = <(Duration, Duration)>[];
  int clearLoops = 0;

  static const _rate = 44100;

  /// 테스트에서 위치를 옮긴다(엔진의 재생 진행 대신).
  void moveTo(double sec) => _pos = (sec * _rate).round();

  double get posSec => _pos / _rate;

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
  int get length => 16 * _rate;

  @override
  Duration get duration => const Duration(seconds: 16);

  @override
  Duration get position => Duration(microseconds: _pos * 1000000 ~/ _rate);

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
  void seek(Duration d) {
    seeks.add(d);
    _pos = d.inMicroseconds * _rate ~/ 1000000;
  }

  @override
  void setLoop(Duration? start, Duration? end) {
    if (start != null && end != null) loops.add((start, end));
  }

  @override
  void clearLoop() => clearLoops++;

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
  Future<Map<Stem, Float32List>> waveforms({int blocks = 800}) async => {
    for (final s in stems) s: Float32List(blocks),
  };

  @override
  Future<void> dispose() async {}
}

class _Rig {
  _Rig(this.tester, this.dir, this.fake, this.book, this.grid);
  final WidgetTester tester;
  final Directory dir;
  final _FakePlayer fake;
  final SectionBook book;
  final BeatGrid grid;

  Finder get _stageNow => find.byKey(const ValueKey('stage-now-label'));

  bool get onStage => _stageNow.evaluate().isNotEmpty;

  String stageText(String key) =>
      tester.widget<Text>(find.byKey(ValueKey(key))).data ?? '';

  Future<void> openMixer() async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.theme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MixerScreen(
                      title: '테스트 찬양',
                      stemsDir: dir.path,
                      modelsDir: '${dir.path}/models',
                      threads: 1,
                      player: fake,
                      initialBook: book,
                      initialGrid: grid,
                    ),
                  ),
                ),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('열기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 40));
  }

  Future<void> goLiveTab() async {
    await tester.tap(find.text('라이브'));
    await tester.pumpAndSettle();
  }

  Future<void> enterStage() async {
    await tester.ensureVisible(find.byKey(const ValueKey('stage-mode-enter')));
    await tester.tap(find.byKey(const ValueKey('stage-mode-enter')));
    await tester.pumpAndSettle();
  }

  /// 33 ms 틱을 울린다.
  Future<void> tick([int ms = 40]) => tester.pump(Duration(milliseconds: ms));
}

Future<_Rig> _rig(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final dir = Directory.systemTemp.createTempSync('lw_stage_');
  addTearDown(() => dir.deleteSync(recursive: true));

  final g = _grid();
  final book = _book(g);
  final fake = _FakePlayer();
  final rig = _Rig(tester, dir, fake, book, g);
  await rig.openMixer();
  return rig;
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

  testWidgets('믹서 화면에서 무대 모드에 들어갔다 나오고, NOW/NEXT를 보여 준다', (tester) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.25);
    await rig.tick();

    await rig.goLiveTab();
    expect(find.byKey(const ValueKey('stage-mode-enter')), findsOneWidget);

    await rig.enterStage();
    expect(find.byType(StageModeScreen), findsOneWidget);
    expect(
      find.byType(MixerScreen, skipOffstage: false),
      findsOneWidget,
    ); // 아래에 그대로 남는다
    expect(rig.stageText('stage-now-label'), '절');
    expect(rig.stageText('stage-next-label'), '후렴');
    expect(rig.stageText('stage-bar-count'), '마디 2 / 8');
    expect(rig.stageText('stage-beat-count'), '3 / 4박');

    // 나가기: 무대 모드가 닫히고 믹서 화면으로 돌아온다.
    await tester.tap(find.byKey(const ValueKey('stage-exit')));
    await tester.pumpAndSettle();
    expect(find.byType(StageModeScreen), findsNothing);
    expect(find.byKey(const ValueKey('stage-mode-enter')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('섹션 타일 → 다음 마디 경계에 예약 점프 → 경계에서 그 섹션 시작으로 seek', (tester) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.0);
    rig.fake.play();
    await rig.tick();
    await rig.goLiveTab();
    await rig.enterStage();
    expect(rig.stageText('stage-now-label'), '절');

    // 후렴 타일: 아직 이동하지 않고 예약만 된다.
    await tester.tap(find.byKey(const ValueKey('stage-jump-chorus')));
    await tester.pump();
    expect(rig.fake.seeks, isEmpty);
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);
    expect(rig.stageText('stage-next-label'), '후렴');

    // 3.5초: 경계(4.0초) 전이라 그대로.
    rig.fake.moveTo(3.5);
    await rig.tick();
    expect(rig.fake.seeks, isEmpty);
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);

    // 4.0초(3마디 첫 박): 그때 후렴 시작(6.0초)으로 이동한다.
    rig.fake.moveTo(4.0);
    await rig.tick();
    expect(rig.fake.seeks, hasLength(1));
    expect(rig.fake.seeks.single, const Duration(seconds: 6));
    expect(rig.fake.posSec, closeTo(6.0, 1e-6));
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsNothing);
    expect(rig.stageText('stage-now-label'), '후렴');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('같은 타일을 다시 누르면 예약이 풀리고 경계가 지나도 이동하지 않는다', (tester) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.0);
    rig.fake.play();
    await rig.tick();
    await rig.goLiveTab();
    await rig.enterStage();

    await tester.tap(find.byKey(const ValueKey('stage-jump-chorus')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stage-jump-chorus')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsNothing);

    rig.fake.moveTo(4.0);
    await rig.tick();
    expect(rig.fake.seeks, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('무대 모드에서 일시정지하면 대기 중인 예약이 풀린다', (tester) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.0);
    rig.fake.play();
    await rig.tick();
    await rig.goLiveTab();
    await rig.enterStage();

    await tester.tap(find.byKey(const ValueKey('stage-jump-chorus')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stage-play'))); // 일시정지
    await tester.pump();
    await rig.tick();
    expect(rig.fake.playing, isFalse);
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsNothing);

    // 다시 재생해 경계를 지나도 점프하지 않는다.
    await tester.tap(find.byKey(const ValueKey('stage-play')));
    await tester.pump();
    rig.fake.moveTo(4.2);
    await rig.tick();
    expect(rig.fake.seeks, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('섹션 루프 토글: 엔진 setLoop로 현재 섹션 범위를 걸고, 다시 누르면 clearLoop', (
    tester,
  ) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.0);
    rig.fake.play();
    await rig.tick();
    await rig.goLiveTab();
    await rig.enterStage();

    await tester.tap(find.byKey(const ValueKey('stage-loop')));
    await tester.pump();
    await rig.tick();
    expect(rig.fake.loops, hasLength(1));
    expect(rig.fake.loops.single.$1, const Duration(seconds: 2)); // 절 시작
    expect(rig.fake.loops.single.$2, const Duration(seconds: 6)); // 후렴 시작
    await tester.pump();
    expect(rig.stageText('stage-loop-status'), '반복 중: 절');
    expect(find.text('섹션 반복 끄기 · 절'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stage-loop')));
    await tester.pump();
    await rig.tick();
    expect(rig.fake.clearLoops, 1);
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-loop-status')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('무대 모드 패드 빠른 제어가 패드 상태에 반영된다', (tester) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.0);
    await rig.tick();
    await rig.goLiveTab();
    await rig.enterStage();

    expect(rig.stageText('stage-pad-status'), '꺼짐');
    await tester.tap(find.byKey(const ValueKey('stage-pad-toggle')));
    await tester.pump();
    expect(rig.stageText('stage-pad-status'), 'C 키 재생 중');
    await tester.tap(find.byKey(const ValueKey('stage-pad-key-g')));
    await tester.pump();
    expect(rig.stageText('stage-pad-status'), 'G 키로 전환 중…');
    await tester.tap(find.byKey(const ValueKey('stage-pad-keep')));
    await tester.pump();
    expect(rig.stageText('stage-pad-status'), 'G 키로 전환 중…');
    expect(find.text('섹션 반복 끄기 · …'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('뒤로가기: 무대 모드에서 한 번 나가고, 믹서에서 한 번 더 나가면 곡 목록으로', (tester) async {
    final rig = await _rig(tester);
    await rig.tick();
    await rig.goLiveTab();
    await rig.enterStage();
    expect(find.byType(StageModeScreen), findsOneWidget);

    // 무대 모드의 뒤로가기 버튼 → 믹서.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(StageModeScreen), findsNothing);
    expect(find.byType(MixerScreen), findsOneWidget);

    // 믹서의 뒤로가기 → 처음 화면.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MixerScreen), findsNothing);
    expect(find.text('열기'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('무대 모드 서비스 락: 켜면 나가기·뒤로가기가 막히고, 2초 길게 눌러 풀면 나간다', (tester) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.0);
    rig.fake.play();
    await rig.tick();
    await rig.goLiveTab();
    await rig.enterStage();

    await tester.tap(find.byKey(const ValueKey('stage-lock')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-lock-banner')), findsOneWidget);

    // 나가기 버튼·시스템 뒤로가기 모두 막힌다.
    await tester.tap(find.byKey(const ValueKey('stage-exit')));
    await tester.pump();
    expect(rig.onStage, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(rig.onStage, isTrue);

    // 락 중에도 섹션 점프는 된다(안전한 제어).
    await tester.tap(find.byKey(const ValueKey('stage-jump-bridge')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stage-jump-bridge'))); // 취소
    await tester.pump();

    // 2초 길게 눌러 해제.
    final center = tester.getCenter(find.byKey(const ValueKey('stage-lock')));
    final g = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 2600));
    await g.up();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('stage-lock-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stage-lock-banner')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('stage-exit')));
    await tester.pumpAndSettle();
    expect(find.byType(StageModeScreen), findsNothing);
    expect(find.byType(MixerScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('믹서 화면 서비스 락: 라이브 탭 자물쇠로 잠그면 마커 추가·삭제와 나가기가 막힌다', (tester) async {
    final rig = await _rig(tester);
    rig.fake.moveTo(3.0);
    await rig.tick();
    await rig.goLiveTab();

    // 잠그기 전에는 마커 추가 버튼이 켜져 있다(이미 마커가 있어 삭제 버튼도 있다).
    expect(find.byKey(const ValueKey('section-chip-verse')), findsOneWidget);
    final addBefore = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('section-add-intro')),
    );
    expect(addBefore.onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('mixer-lock')));
    await tester.pump();
    final addLocked = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('section-add-intro')),
    );
    expect(addLocked.onPressed, isNull);
    final delLocked = tester.widget<IconButton>(
      find.byKey(const ValueKey('section-delete-verse')),
    );
    expect(delLocked.onPressed, isNull);
    // 마커 목록 탭(바로 시크)도 막힌다.
    rig.fake.seeks.clear();
    await tester.tap(find.byKey(const ValueKey('section-chip-chorus')));
    await tester.pump();
    expect(rig.fake.seeks, isEmpty);

    // 뒤로가기: 시스템 뒤로가기도, 화면의 뒤로가기 버튼도 막힌다.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(MixerScreen), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    expect(find.byType(MixerScreen), findsOneWidget);

    // 2초 길게 눌러 해제 → 이제 뒤로가기로 나간다.
    final center = tester.getCenter(find.byKey(const ValueKey('mixer-lock')));
    final g = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 2600));
    await g.up();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('service-lock-confirm')));
    await tester.pumpAndSettle();
    final addAfter = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('section-add-intro')),
    );
    expect(addAfter.onPressed, isNotNull);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(MixerScreen), findsNothing);
    expect(find.text('열기'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
