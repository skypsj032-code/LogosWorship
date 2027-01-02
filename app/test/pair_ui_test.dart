// AR/MR 짝: 믹서 상단 짝 막대에서 버튼 한 번 전환(플레이어 교체·위치 유지·공유 메타 복사),
// 곡 목록의 AR+MR 표시, «더 보기»에서 짝 연결/해제.
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/openstems_ffi.dart';
import 'package:open_stems/engine/song_pair.dart';
import 'package:open_stems/engine/stem_player.dart';
import 'package:open_stems/engine/track_kind.dart';
import 'package:open_stems/engine/worship_pad_bridge.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/main.dart';
import 'package:open_stems/mixer_screen.dart';
import 'package:open_stems/ui/palette.dart';

class _FakePlayer implements StemPlayer {
  _FakePlayer(this.name);
  final String name;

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
  bool disposed = false;
  int plays = 0;
  final seeks = <Duration>[];

  static const _rate = 44100;
  void moveTo(double sec) => _pos = (sec * _rate).round();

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
  int get length => 30 * _rate;

  @override
  Duration get duration => const Duration(seconds: 30);

  @override
  Duration get position => Duration(microseconds: _pos * 1000000 ~/ _rate);

  @override
  int get positionFrames => _pos;

  @override
  bool get playing => _playing;

  @override
  String? play() {
    _playing = true;
    plays++;
    return null;
  }

  @override
  void pause() => _playing = false;

  @override
  void seek(Duration d) {
    _pos = d.inMicroseconds * _rate ~/ 1000000;
    seeks.add(d);
  }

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
  Future<void> dispose() async => disposed = true;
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

  group('MixerScreen — 짝 막대와 버튼 한 번 전환', () {
    late Directory root;
    late Directory a;
    late Directory b;

    setUp(() {
      root = Directory.systemTemp.createTempSync('lw_pair_ui_');
      a = Directory('${root.path}/stems/은혜 AR')..createSync(recursive: true);
      b = Directory('${root.path}/stems/은혜 MR')..createSync(recursive: true);
      TrackKindStore.save(a.path, TrackKind.ar);
      TrackKindStore.save(b.path, TrackKind.mr);
      SongPairStore.link(a.path, b.path);
    });
    tearDown(() => root.deleteSync(recursive: true));

    Future<({_FakePlayer a, _FakePlayer b, List<String> opened})> pump(
      WidgetTester tester, {
      Size size = const Size(360, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fakeA = _FakePlayer('A');
      final fakeB = _FakePlayer('B');
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: MixerScreen(
            title: '은혜 AR',
            stemsDir: a.path,
            modelsDir: '${root.path}/models',
            threads: 1,
            playerFactory: (dir) {
              opened.add(dir);
              return dir == b.path ? fakeB : fakeA;
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      return (a: fakeA, b: fakeB, opened: opened);
    }

    testWidgets('짝 막대가 보이고, 전환하면 짝 플레이어로 바뀌며 위치·재생·공유 메타가 이어진다', (
      tester,
    ) async {
      final fakes = await pump(tester);
      expect(find.byKey(const ValueKey('pair-card')), findsOneWidget);
      expect(find.text('AR ↔ MR 짝 연결됨'), findsOneWidget);
      expect(find.text('은혜 MR'), findsOneWidget);
      final switchBtn = find.byKey(const ValueKey('pair-switch'));
      expect(switchBtn, findsOneWidget);
      expect(tester.getSize(switchBtn).height, greaterThanOrEqualTo(48));
      expect(
        find.descendant(of: switchBtn, matching: find.text('MR로 전환')),
        findsOneWidget,
      );

      // A에만 있던 섹션·가사를 심어 두고, 10초 지점에서 재생 중이게 한다.
      File('${a.path}/sections.json').writeAsStringSync('{"v":"A"}');
      File('${a.path}/lyrics.json').writeAsStringSync('{"v":"A"}');
      File('${a.path}/lyrics.lrc').writeAsStringSync('[00:01.00] A');
      fakes.a.moveTo(10);
      fakes.a.play();
      await tester.pump(const Duration(milliseconds: 40));

      await tester.tap(switchBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      // 처음 곡도 공장으로 열고, 전환할 때 짝 폴더로 새로 열었다(옛 플레이어는 닫음).
      expect(fakes.opened, [a.path, b.path]);
      expect(fakes.a.disposed, isTrue);
      expect(find.text('은혜 MR'), findsOneWidget); // 제목이 짝 곡으로 바뀜
      // 짝 막대에는 이제 반대쪽(원래 곡) 이름이 보인다.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pair-card')),
          matching: find.text('은혜 AR'),
        ),
        findsOneWidget,
      );
      // 버튼은 이제 반대쪽(AR) 전환.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pair-switch')),
          matching: find.text('AR로 전환'),
        ),
        findsOneWidget,
      );
      // 위치 유지 + 재생 중이었으면 이어서 재생.
      expect(fakes.b.position.inMilliseconds, closeTo(10000, 50));
      expect(fakes.b.playing, isTrue);
      expect(fakes.b.plays, 1);
      // 공유 메타가 짝 폴더로 복사됐다.
      expect(File('${b.path}/sections.json').readAsStringSync(), '{"v":"A"}');
      expect(File('${b.path}/lyrics.json').readAsStringSync(), '{"v":"A"}');
      expect(File('${b.path}/lyrics.lrc').existsSync(), isTrue);
      // 이 곡의 kind는 그대로 MR.
      expect(TrackKindStore.load(b.path), TrackKind.mr);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('320 폭에서도 짝 막대가 넘치지 않는다', (tester) async {
      await pump(tester, size: const Size(320, 568));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('pair-card')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('짝이 없으면 막대가 없다(단일 곡 100% 그대로)', (tester) async {
      SongPairStore.unlink(a.path, stemsRoot: '${root.path}/stems');
      await pump(tester);
      expect(find.byKey(const ValueKey('pair-card')), findsNothing);
      expect(find.byKey(const ValueKey('pair-switch')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('LibraryScreen — AR+MR 표시와 짝 연결/해제', () {
    late Directory dir;

    void song(String name, {String? kind}) {
      final d = Directory('${dir.path}/stems/$name')
        ..createSync(recursive: true);
      for (final s in ['drums', 'bass', 'other', 'vocals']) {
        File('${d.path}/$s.wav').writeAsBytesSync(List.filled(200, 0));
      }
      if (kind != null) TrackKindStore.save(d.path, TrackKind.parse(kind));
    }

    Future<void> pumpLibrary(WidgetTester tester) async {
      Directory('${dir.path}/models').createSync(recursive: true);
      File('${dir.path}/models/htdemucs_fp16w.ort').writeAsBytesSync([0]);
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
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: Palette.theme(), home: const LibraryScreen()),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('짝이 있는 두 곡에 AR+MR 표시, «더 보기»에서 짝 해제', (tester) async {
      dir = Directory.systemTemp.createTempSync('lw_pair_lib_');
      addTearDown(() => dir.deleteSync(recursive: true));
      song('은혜 AR', kind: 'ar');
      song('은혜 MR', kind: 'mr');
      song('혼자 곡');
      SongPairStore.link('${dir.path}/stems/은혜 AR', '${dir.path}/stems/은혜 MR');
      await pumpLibrary(tester);
      expect(tester.takeException(), isNull);
      // 짝인 두 곡에만 AR+MR 표시.
      expect(find.textContaining('AR+MR'), findsNWidgets(2));

      await tester.tap(find.byTooltip('은혜 AR 더 보기'));
      await tester.pumpAndSettle();
      final pairAction = find.byKey(const ValueKey('song-pair-action'));
      expect(pairAction, findsOneWidget);
      expect(find.textContaining('짝 버전 연결 (AR/MR)'), findsOneWidget);
      expect(find.textContaining('「은혜 MR」과(와) 연결됨'), findsOneWidget);
      await tester.tap(pairAction);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pair-unlink')), findsOneWidget);
      // 이미 짝인 상대는 후보에서 빠지고, 짝이 없는 «혼자 곡»만 고를 수 있다.
      expect(find.byKey(const ValueKey('pair-pick-은혜 MR')), findsNothing);
      expect(find.byKey(const ValueKey('pair-pick-혼자 곡')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pair-unlink')));
      await tester.pumpAndSettle();

      expect(SongPairStore.pairIdOf('${dir.path}/stems/은혜 AR'), isNull);
      expect(SongPairStore.pairIdOf('${dir.path}/stems/은혜 MR'), isNull);
      expect(find.textContaining('AR+MR'), findsNothing);
      // 해제해도 유형은 남는다.
      expect(TrackKindStore.load('${dir.path}/stems/은혜 AR'), TrackKind.ar);
      expect(TrackKindStore.load('${dir.path}/stems/은혜 MR'), TrackKind.mr);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('«더 보기»에서 다른 곡을 골라 AR/MR 짝으로 연결한다', (tester) async {
      dir = Directory.systemTemp.createTempSync('lw_pair_lib2_');
      addTearDown(() => dir.deleteSync(recursive: true));
      song('따로 하나');
      song('따로 둘', kind: 'mr');
      await pumpLibrary(tester);
      expect(find.textContaining('AR+MR'), findsNothing);

      await tester.tap(find.byTooltip('따로 하나 더 보기'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-pair-action')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pair-pick-따로 둘')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pair-pick-따로 둘')));
      await tester.pumpAndSettle();

      final idA = SongPairStore.pairIdOf('${dir.path}/stems/따로 하나');
      final idB = SongPairStore.pairIdOf('${dir.path}/stems/따로 둘');
      expect(idA, isNotNull);
      expect(idA, idB);
      // 짝은 AR과 MR: 두 곡의 유형이 서로 반대로 맞춰진다.
      final ka = TrackKindStore.load('${dir.path}/stems/따로 하나');
      final kb = TrackKindStore.load('${dir.path}/stems/따로 둘');
      expect({ka, kb}, {TrackKind.mr, TrackKind.ar});
      expect(find.textContaining('AR+MR'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
