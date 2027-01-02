// MR/AR UI 테스트: 배지 색·48 dp 터치 영역, 가져오기 대화상자(2택 토글·추천 힌트),
// 믹서 상단 배지 탭 변경·저장, Stage Mode NOW/NEXT 배지, 320폭 오버플로 없음,
// 백그라운드 재생 알림(숨김/재생/일시정지) 연동.
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/background_service.dart';
import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/openstems_ffi.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/engine/section_queue.dart';
import 'package:open_stems/engine/stem_player.dart';
import 'package:open_stems/engine/track_kind.dart';
import 'package:open_stems/engine/worship_pad.dart';
import 'package:open_stems/engine/worship_pad_bridge.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/main.dart';
import 'package:open_stems/mixer_screen.dart';
import 'package:open_stems/stage_mode_screen.dart';
import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/theme.dart';
import 'package:open_stems/ui/track_kind_badge.dart';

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
    Pointer<OsPlayer>.fromAddress(0x70),
  );
}

class _FakePlayer implements StemPlayer {
  @override
  final WorshipPadBridge pad = _noopPad();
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
  int get length => 44100 * 16;
  @override
  Duration get duration => const Duration(seconds: 16);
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

StageModeState _stageState({
  TrackKind kind = TrackKind.unknown,
  bool pending = false,
}) {
  final g = _grid();
  final q = SectionQueue()..setBook(_book(g), grid: g);
  q.tick(posSec: 3.25, playing: true, durationSec: 16);
  if (pending) {
    q.armJump(2);
    q.tick(posSec: 3.25, playing: true, durationSec: 16);
  }
  return StageModeState(
    title: '테스트 찬양',
    snapshot: q.snapshot(posSec: 3.25, playing: true, durationSec: 16),
    pad: const WorshipPadState(),
    locked: false,
    kind: kind,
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

Color? _pillColor(WidgetTester tester, Finder badge) {
  final box = tester.widget<Container>(
    find.descendant(of: badge, matching: find.byType(Container)).first,
  );
  return (box.decoration as BoxDecoration).color;
}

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

  group('TrackKindBadge', () {
    testWidgets(
      'MR=primaryContainer, AR=tertiaryContainer, ?=surfaceContainerHighest',
      (tester) async {
        Future<Color?> colorOf(TrackKind k) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: Palette.theme(),
              home: Scaffold(
                body: Center(child: TrackKindBadge(kind: k)),
              ),
            ),
          );
          return _pillColor(tester, find.byType(TrackKindBadge));
        }

        expect(await colorOf(TrackKind.mr), DarkTokens.primaryContainer);
        expect(await colorOf(TrackKind.ar), DarkTokens.tertiaryContainer);
        expect(
          await colorOf(TrackKind.unknown),
          DarkTokens.surfaceContainerHighest,
        );
        expect(find.text('?'), findsOneWidget);
      },
    );

    testWidgets('onTap이 있으면 48×48 dp 이상이고 탭이 먹는다', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: Scaffold(
            body: Center(
              child: TrackKindBadge(
                key: const ValueKey('badge'),
                kind: TrackKind.mr,
                onTap: () => taps++,
              ),
            ),
          ),
        ),
      );
      final size = tester.getSize(find.byKey(const ValueKey('badge')));
      expect(size.width, greaterThanOrEqualTo(Sizes.minTouchTarget));
      expect(size.height, greaterThanOrEqualTo(Sizes.minTouchTarget));
      await tester.tap(find.byKey(const ValueKey('badge')));
      expect(taps, 1);
    });

    testWidgets('접근성 라벨은 유형 이름', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: const Scaffold(body: TrackKindBadge(kind: TrackKind.ar)),
        ),
      );
      expect(find.bySemanticsLabel('AR · 원곡'), findsOneWidget);
    });
  });

  group('TrackKindSheet — 가져올 때 MR/AR 선택', () {
    testWidgets('추천(MR)이 미리 선택되고, AR로 바꿔 확인하면 AR을 돌려준다', (tester) async {
      TrackKind? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: Scaffold(
            body: Builder(
              builder: (c) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showTrackKindSheet(
                      c,
                      name: '은혜 (반주).mp3',
                      initial: TrackKind.mr,
                      guess: const TrackKindGuess(
                        TrackKind.mr,
                        TrackKindHint.name,
                      ),
                      confirmLabel: '이 파일로 반주 만들기',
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

      expect(find.text('MR인가요, AR인가요?'), findsOneWidget);
      expect(find.text('은혜 (반주).mp3'), findsOneWidget);
      expect(find.textContaining('MR · 반주'), findsWidgets);
      expect(find.text('MR 반주'), findsOneWidget);
      expect(find.text('AR 원곡'), findsOneWidget);
      expect(find.text('이 파일로 반주 만들기'), findsOneWidget);

      final toggle = tester.widget<SegmentedButton<TrackKind>>(
        find.byKey(const ValueKey('kind-sheet-toggle')),
      );
      expect(toggle.selected, {TrackKind.mr});
      expect(
        tester.getSize(find.byKey(const ValueKey('kind-sheet-toggle'))).height,
        greaterThanOrEqualTo(Sizes.minTouchTarget),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('kind-confirm'))).height,
        greaterThanOrEqualTo(Sizes.minTouchTarget),
      );

      await tester.tap(find.text('AR 원곡'));
      await tester.pump();
      final after = tester.widget<SegmentedButton<TrackKind>>(
        find.byKey(const ValueKey('kind-sheet-toggle')),
      );
      expect(after.selected, {TrackKind.ar});

      await tester.tap(find.byKey(const ValueKey('kind-confirm')));
      await tester.pumpAndSettle();
      expect(result, TrackKind.ar);
    });

    testWidgets('취소하면 null, 힌트가 없으면 안내 문구가 다르다', (tester) async {
      TrackKind? result = TrackKind.mr;
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: Scaffold(
            body: Builder(
              builder: (c) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showTrackKindSheet(
                      c,
                      name: '은혜',
                      initial: TrackKind.mr,
                      guess: const TrackKindGuess(
                        TrackKind.unknown,
                        TrackKindHint.none,
                      ),
                      confirmLabel: '열기',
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
      expect(find.textContaining('이름에 힌트가 없어요'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kind-cancel')));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('320폭에서도 넘치지 않는다', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: Scaffold(
            body: Builder(
              builder: (c) => Center(
                child: ElevatedButton(
                  onPressed: () => showTrackKindSheet(
                    c,
                    name: '아주 길고 긴 찬양 제목의 반주 파일 이름 (MR).mp3',
                    initial: TrackKind.ar,
                    guess: const TrackKindGuess(
                      TrackKind.ar,
                      TrackKindHint.name,
                    ),
                    confirmLabel: '이 파일로 반주 만들기',
                  ),
                  child: const Text('열기'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('AR 원곡'), findsOneWidget);
    });
  });

  group('Stage Mode — NOW/NEXT MR·AR 배지', () {
    testWidgets('MR이면 NOW·NEXT 카드에 MR 배지(primaryContainer)', (tester) async {
      await tester.pumpWidget(_stageApp(_stageState(kind: TrackKind.mr)));
      await tester.pump();
      expect(find.byKey(const ValueKey('stage-now-kind')), findsOneWidget);
      expect(find.byKey(const ValueKey('stage-next-kind')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stage-now-kind')),
          matching: find.text('MR'),
        ),
        findsOneWidget,
      );
      expect(
        _pillColor(tester, find.byKey(const ValueKey('stage-now-kind'))),
        DarkTokens.primaryContainer,
      );
      expect(
        _pillColor(tester, find.byKey(const ValueKey('stage-next-kind'))),
        DarkTokens.primaryContainer,
      );
    });

    testWidgets('AR이면 AR 배지(tertiaryContainer), unknown이면 숨긴다', (tester) async {
      await tester.pumpWidget(_stageApp(_stageState(kind: TrackKind.ar)));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stage-now-kind')),
          matching: find.text('AR'),
        ),
        findsOneWidget,
      );
      expect(
        _pillColor(tester, find.byKey(const ValueKey('stage-now-kind'))),
        DarkTokens.tertiaryContainer,
      );

      await tester.pumpWidget(_stageApp(_stageState()));
      await tester.pump();
      expect(find.byKey(const ValueKey('stage-now-kind')), findsNothing);
      expect(find.byKey(const ValueKey('stage-next-kind')), findsNothing);
    });

    testWidgets('320폭에서 예약 배지와 MR 배지가 함께 있어도 넘치지 않는다', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _stageApp(_stageState(kind: TrackKind.mr, pending: true)),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('stage-pending-badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('stage-next-kind')), findsOneWidget);
    });
  });

  group('MixerScreen — 상단 MR/AR 배지·탭 변경·저장', () {
    late Directory dir;
    late List<MethodCall> bgCalls;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('lw_kind_mixer_');
      bgCalls = [];
      resetBackgroundSlot();
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('open_stems/background'),
            (call) async {
              bgCalls.add(call);
              if (call.method == 'requestPermission') return true;
              if (call.method == 'enabled') return true;
              return null;
            },
          );
    });

    tearDown(() {
      resetBackgroundSlot();
      dir.deleteSync(recursive: true);
    });

    late _FakePlayer lastFake;

    Future<_FakePlayer> pumpMixer(
      WidgetTester tester, {
      required String title,
      Size size = const Size(360, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final g = _grid();
      lastFake = _FakePlayer();
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: MixerScreen(
            title: title,
            stemsDir: dir.path,
            modelsDir: '${dir.path}/models',
            threads: 1,
            player: lastFake,
            initialBook: _book(g),
            initialGrid: g,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      return lastFake;
    }

    String badgeText(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('mixer-kind-badge')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    testWidgets('저장된 유형(song.json)을 배지로 보여 주고, 탭→AR→저장하면 바뀌어 저장된다', (
      tester,
    ) async {
      TrackKindStore.save(dir.path, TrackKind.mr);
      await pumpMixer(tester, title: '은혜');
      expect(badgeText(tester), 'MR');
      expect(
        _pillColor(tester, find.byKey(const ValueKey('mixer-kind-badge'))),
        DarkTokens.primaryContainer,
      );

      await tester.tap(find.byKey(const ValueKey('mixer-kind-badge')));
      await tester.pumpAndSettle();
      expect(find.text('MR인가요, AR인가요?'), findsOneWidget);
      expect(find.text('은혜'), findsWidgets);

      await tester.tap(find.text('AR 원곡'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('kind-confirm')));
      await tester.pumpAndSettle();

      expect(badgeText(tester), 'AR');
      expect(
        _pillColor(tester, find.byKey(const ValueKey('mixer-kind-badge'))),
        DarkTokens.tertiaryContainer,
      );
      expect(
        File('${dir.path}/song.json').readAsStringSync(),
        contains('"ar"'),
      );
      expect(find.textContaining('AR · 원곡'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('유형을 모르는 옛 곡은 ?로 보이고, 탭해서 고르면 저장된다', (tester) async {
      await pumpMixer(tester, title: '은혜');
      expect(badgeText(tester), '?');
      expect(
        _pillColor(tester, find.byKey(const ValueKey('mixer-kind-badge'))),
        DarkTokens.surfaceContainerHighest,
      );

      await tester.tap(find.byKey(const ValueKey('mixer-kind-badge')));
      await tester.pumpAndSettle();
      // 이름에 힌트가 없으면 MR이 미리 선택된다.
      final toggle = tester.widget<SegmentedButton<TrackKind>>(
        find.byKey(const ValueKey('kind-sheet-toggle')),
      );
      expect(toggle.selected, {TrackKind.mr});
      expect(find.textContaining('이름에 힌트가 없어요'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kind-confirm')));
      await tester.pumpAndSettle();
      expect(badgeText(tester), 'MR');
      expect(
        File('${dir.path}/song.json').readAsStringSync(),
        contains('"mr"'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('이름에 MR 힌트가 있으면 옛 곡도 MR로 추천해 보여 준다', (tester) async {
      await pumpMixer(tester, title: '주님의 은혜 MR');
      expect(badgeText(tester), 'MR');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('320폭에서 긴 제목과 배지가 함께 있어도 넘치지 않는다', (tester) async {
      TrackKindStore.save(dir.path, TrackKind.mr);
      await pumpMixer(
        tester,
        title: '아주 길고 긴 찬양 제목 테스트 가나다라마바사',
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('mixer-kind-badge')), findsOneWidget);
      expect(badgeText(tester), 'MR');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('Stage Mode에도 같은 배지가 흘러간다', (tester) async {
      TrackKindStore.save(dir.path, TrackKind.ar);
      tester.view.physicalSize = const Size(800, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final g = _grid();
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: MixerScreen(
            title: '은혜',
            stemsDir: dir.path,
            modelsDir: '${dir.path}/models',
            threads: 1,
            player: _FakePlayer(),
            initialBook: _book(g),
            initialGrid: g,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(find.text('라이브'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('stage-mode-enter')),
      );
      await tester.tap(find.byKey(const ValueKey('stage-mode-enter')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stage-now-kind')),
          matching: find.text('AR'),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('앱을 숨겨도 재생은 계속되고 재생 알림이 뜬다; 알림의 일시정지는 재생을 멈춘다', (tester) async {
      TrackKindStore.save(dir.path, TrackKind.ar);
      final fake = await pumpMixer(tester, title: '은혜');

      // 재생 시작: 앱이 보일 때는 알림 없음.
      await tester.tap(find.byTooltip('재생'));
      await tester.pump(const Duration(milliseconds: 40));
      expect(fake.playing, isTrue);
      expect(find.byTooltip('일시정지'), findsOneWidget);
      expect(bgCalls.where((c) => c.method == 'show'), isEmpty);

      // 앱이 가려짐 (홈/다른 앱/화면 꺼짐): 일시정지하지 않고 재생 알림을 띄운다.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(fake.playing, isTrue); // sigue sonando

      final shows = bgCalls.where((c) => c.method == 'show').toList();
      expect(shows, isNotEmpty);
      final args = shows.last.arguments as Map;
      expect(args['mode'], 'playback');
      expect(args['title'], '은혜');
      expect(args['text'], '재생 중 · AR');
      expect(args['pauseLabel'], '일시정지');
      expect(args.containsKey('percent'), isFalse);

      // 알림의 «일시정지» 버튼: 재생이 멈추고 알림도 내려간다.
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'open_stems/background',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onAction', 'pause'),
        ),
        (_) {},
      );
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump(const Duration(milliseconds: 10));
      expect(fake.playing, isFalse);
      expect(bgCalls.where((c) => c.method == 'stop'), isNotEmpty);

      // 다시 앱으로 돌아오면: 일시정지 상태가 보이고 알림은 이미 없다.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byTooltip('재생'), findsOneWidget);

      // 다시 재생 → 숨김 → 알림 → 복귀하면 음악은 계속되고 알림만 사라진다.
      final stopsBefore = bgCalls.where((c) => c.method == 'stop').length;
      await tester.tap(find.byTooltip('재생'));
      await tester.pump(const Duration(milliseconds: 40));
      expect(fake.playing, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(
        bgCalls.where((c) => c.method == 'show').length,
        greaterThanOrEqualTo(2),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(fake.playing, isTrue);
      expect(find.byTooltip('일시정지'), findsOneWidget);
      expect(
        bgCalls.where((c) => c.method == 'stop').length,
        greaterThan(stopsBefore),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('LibraryScreen — 곡 목록 MR/AR 배지', () {
    late Directory dir;

    Future<void> pumpLibrary(WidgetTester tester) async {
      dir = Directory.systemTemp.createTempSync('lw_kind_lib_');
      addTearDown(() => dir.deleteSync(recursive: true));
      Directory('${dir.path}/models').createSync();
      File('${dir.path}/models/htdemucs_fp16w.ort').writeAsBytesSync([0]);
      void song(String name, {String? kind}) {
        final d = Directory('${dir.path}/stems/$name')
          ..createSync(recursive: true);
        for (final s in ['drums', 'bass', 'other', 'vocals']) {
          File('${d.path}/$s.wav').writeAsBytesSync(List.filled(200, 0));
        }
        if (kind != null) TrackKindStore.save(d.path, TrackKind.parse(kind));
      }

      song('주님의 은혜 MR');
      song('은혜 원곡', kind: 'mr'); // guardado manda sobre el nombre
      song('아주 길고 긴 제목의 찬양 곡 이름 테스트');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('open_stems/platform'),
        (call) async => call.method == 'info'
            ? {
                'filesDir': dir.path,
                'cacheDir': dir.path,
                'totalRam': 8 << 30,
                'cores': 8,
              }
            : null,
      );
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: Palette.theme(), home: const LibraryScreen()),
      );
      await tester.pumpAndSettle();
    }

    String kindText(WidgetTester tester, String name) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(ValueKey('song-kind-$name')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    testWidgets('이름 힌트·저장 값·미지정(?)이 배지로 보이고 320폭에서도 넘치지 않는다', (tester) async {
      await pumpLibrary(tester);
      expect(tester.takeException(), isNull);
      expect(kindText(tester, '주님의 은혜 MR'), 'MR');
      expect(kindText(tester, '은혜 원곡'), 'MR');
      expect(kindText(tester, '아주 길고 긴 제목의 찬양 곡 이름 테스트'), '?');
      expect(find.byIcon(Icons.more_vert), findsNWidgets(3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
