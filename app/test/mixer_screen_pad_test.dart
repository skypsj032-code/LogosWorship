// 믹서 화면의 워십 패드 연동 테스트: 네이티브 라이브러리 없이 가짜 재생자(StemPlayer 구현)를
// 넣어, 라이브 탭의 패드 조작과 재생/정지가 브리지(네이티브 심볼)까지 흐르는지 본다.
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/openstems_ffi.dart';
import 'package:open_stems/engine/stem_player.dart';
import 'package:open_stems/engine/worship_pad_bridge.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/mixer_screen.dart';
import 'package:open_stems/ui/palette.dart';

/// 가짜 네이티브 심볼: 호출을 순서대로 적는다.
class _Recorder {
  final log = <String>[];

  PadSymbols symbols() => PadSymbols(
    available: (p) => 1,
    setEnabled: (p, on) => log.add('enabled:$on'),
    setKey: (p, key) => log.add('key:$key'),
    setTone: (p, v) => log.add('tone:${v.toStringAsFixed(2)}'),
    setMotion: (p, v) => log.add('motion:${v.toStringAsFixed(2)}'),
    setVolume: (p, v) => log.add('volume:${v.toStringAsFixed(2)}'),
    setKeepOnStop: (p, keep) => log.add('keep:$keep'),
    setFadeSec: (p, sec) => log.add('fade:${sec.toStringAsFixed(1)}'),
    setCrossfadeSec: (p, sec) => log.add('crossfade:${sec.toStringAsFixed(1)}'),
    transportPlay: (p) => log.add('play'),
    transportStop: (p) => log.add('stop'),
  );
}

/// 네이티브 없이 화면만 돌리기 위한 가짜 재생자.
class _FakePlayer implements StemPlayer {
  _FakePlayer(this.pad);

  @override
  final WorshipPadBridge pad;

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

  testWidgets('믹서 화면: 패드 설정·재생/정지가 브리지로 흐르고 UI 상태가 맞는다', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('lw_pad_screen_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final r = _Recorder();
    final bridge = WorshipPadBridge(
      r.symbols(),
      Pointer<OsPlayer>.fromAddress(0x30),
    );
    final fake = _FakePlayer(bridge);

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

    // 처음 열 때 기본 설정 전체가 한 번 밀려 들어간다.
    expect(r.log, [
      'key:0',
      'tone:0.55',
      'motion:0.35',
      'volume:0.80',
      'keep:0',
      'fade:4.0',
      'crossfade:3.5',
      'enabled:0',
    ]);

    // 라이브 탭으로.
    await tester.tap(find.text('라이브'));
    await tester.pumpAndSettle();
    expect(find.text('워십 패드'), findsOneWidget);

    // 켜기.
    await tester.ensureVisible(find.byKey(const ValueKey('pad-toggle')));
    await tester.tap(find.byKey(const ValueKey('pad-toggle')));
    await tester.pump();
    expect(r.log.last, 'enabled:1');
    expect(find.text('C 키 재생 중'), findsOneWidget);

    // 12키: G → 크로스페이드가 끝나면 'G 키 재생 중'.
    await tester.ensureVisible(find.byKey(const ValueKey('pad-key-g')));
    await tester.tap(find.byKey(const ValueKey('pad-key-g')));
    await tester.pump();
    expect(r.log.last, 'key:7');
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('G 키 재생 중'), findsOneWidget);

    // Tone 슬라이더.
    final beforeTone = r.log.length;
    await tester.ensureVisible(find.byKey(const ValueKey('pad-tone')));
    await tester.drag(
      find.byKey(const ValueKey('pad-tone')),
      const Offset(100, 0),
    );
    await tester.pump();
    expect(
      r.log.skip(beforeTone).where((s) => s.startsWith('tone:')),
      isNotEmpty,
    );

    // Keep Pad.
    await tester.ensureVisible(find.byKey(const ValueKey('pad-keep')));
    await tester.tap(find.byKey(const ValueKey('pad-keep')));
    await tester.pump();
    expect(r.log.last, 'keep:1');

    // 재생: 패드가 다시 올라가고 브리지에 play.
    await tester.tap(find.byTooltip('재생'));
    await tester.pump();
    expect(fake.playing, isTrue);
    expect(r.log.last, 'play');
    expect(find.byTooltip('일시정지'), findsOneWidget);

    // 일시정지: Keep Pad 가 켜져 있으므로 패드는 G 키에 유지된다.
    await tester.tap(find.byTooltip('일시정지'));
    await tester.pump();
    expect(fake.playing, isFalse);
    expect(r.log.last, 'stop');
    expect(find.text('G 키 유지 중'), findsOneWidget);

    // 패드 끄기.
    await tester.ensureVisible(find.byKey(const ValueKey('pad-toggle')));
    await tester.tap(find.byKey(const ValueKey('pad-toggle')));
    await tester.pump();
    expect(r.log.last, 'enabled:0');

    // 화면을 닫아 주기 타이머를 정리한다.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
