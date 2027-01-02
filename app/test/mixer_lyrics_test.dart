// 믹서 가사 탭: 붙여넣기·파일(.lrc) 불러오기·저장, 수동 싱크 열기, 섹션 태그·구간 자동 추천·
// 되돌리기, 320×568 오버플로 없음. 네이티브 없이 가짜 플레이어와 파일로만 돈다.
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/openstems_ffi.dart';
import 'package:open_stems/engine/stem_player.dart';
import 'package:open_stems/engine/worship_pad_bridge.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/mixer_screen.dart';
import 'package:open_stems/ui/palette.dart';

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
  bool get multitrack => false;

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
    return null;
  }

  @override
  void pause() => _playing = false;

  @override
  void seek(Duration d) => _pos = d.inMicroseconds * _rate ~/ 1000000;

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

  late Directory dir;
  late _FakePlayer fake;
  Map<String, Object?>? pickedLyrics;

  Future<void> pumpMixer(WidgetTester tester) async {
    dir = Directory.systemTemp.createTempSync('lw_mix_lyrics_');
    addTearDown(() => dir.deleteSync(recursive: true));
    // 박자·코드 파일이 있으면 네이티브 분석 없이 바로 읽는다.
    File('${dir.path}/beats.json').writeAsStringSync(
      '{"beats":[0.5,1.0,1.5,2.0,2.5,3.0,3.5,4.0],"downbeats":[0.5,2.5],'
      '"bpm":120,"length":30}',
    );
    File('${dir.path}/chords.json').writeAsStringSync(
      '{"length":30,"chords":[{"t":0.5,"label":"C","notes":[60,64,67]},'
      '{"t":4.0,"label":"G","notes":[55,59,62]}]}',
    );
    fake = _FakePlayer();
    pickedLyrics = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('open_stems/platform'),
      (call) async {
        if (call.method == 'pickLyrics') return pickedLyrics;
        return null;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('open_stems/background'),
      (call) async {
        if (call.method == 'requestPermission' || call.method == 'enabled') {
          return true;
        }
        return null;
      },
    );
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.theme(),
        home: MixerScreen(
          title: '은혜',
          stemsDir: dir.path,
          modelsDir: '${dir.path}/models',
          threads: 1,
          player: fake,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('가사'));
    await tester.pumpAndSettle();
  }

  Future<void> flushIo(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }

  testWidgets('빈 가사 화면: 붙여넣기·파일 불러오기·AI 뽑기 버튼이 있고, .lrc를 불러오면 저장된다', (
    tester,
  ) async {
    await pumpMixer(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('가사를 붙여 보세요'), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-paste')), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-import')), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-whisper')), findsOneWidget);

    pickedLyrics = {
      'name': '은혜.lrc',
      'text':
          '[Verse]\n[00:01.00]첫 절 가사 하나\n[00:04.00]첫 절 가사 둘\n'
          '[Chorus]\n[00:08.00]후렴 가사 하나\n[00:12.00]후렴 가사 둘',
    };
    await tester.tap(find.byKey(const ValueKey('lyrics-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    await flushIo(tester);

    // 화면에 가사와 섹션 태그가 붙는다.
    expect(find.text('첫 절 가사 하나'), findsOneWidget);
    expect(find.text('후렴 가사 둘'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lyric-tag-3')),
        matching: find.text('후렴'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('가사를 불러왔어요 · 4줄'), findsOneWidget);
    // 파일: lyrics.json + lyrics.lrc.
    expect(File('${dir.path}/lyrics.json').existsSync(), isTrue);
    expect(File('${dir.path}/lyrics.lrc').existsSync(), isTrue);
    final json = File('${dir.path}/lyrics.json').readAsStringSync();
    expect(json, contains('"source":"lrc"'));
    expect(json, contains('"section":"chorus"'));

    // 수동 싱크 편집기가 열린다.
    await tester.tap(find.byKey(const ValueKey('lyrics-sync')));
    await tester.pumpAndSettle();
    expect(find.text('수동 싱크'), findsOneWidget);
    expect(find.byKey(const ValueKey('lyric-sync-now')), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.text('첫 절 가사 하나'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('붙여넣기 → 구간 자동 추천 적용 → 되돌리기, 줄 태그 수동 변경', (tester) async {
    await pumpMixer(tester);
    await tester.tap(find.byKey(const ValueKey('lyrics-paste')));
    await tester.pumpAndSettle();
    expect(find.text('가사 붙여넣기·편집'), findsOneWidget);

    const text = '''
첫 절 가사 하나
첫 절 가사 둘
첫 절 가사 셋
첫 절 가사 넷

후렴 가사 하나
후렴 가사 둘

둘째 절 가사 하나
둘째 절 가사 둘
둘째 절 가사 셋
둘째 절 가사 넷

후렴 가사 하나
후렴 가사 둘

브릿지 짧은 줄
''';
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    await flushIo(tester);
    expect(find.text('첫 절 가사 하나'), findsOneWidget);
    expect(find.text('브릿지 짧은 줄'), findsOneWidget);
    // 아직 태그 없음(자동으로 덮어쓰지 않는다).
    expect(find.byKey(const ValueKey('lyric-tag-4')), findsNothing);
    expect(File('${dir.path}/lyrics.lrc').existsSync(), isFalse);

    // 구간 자동 추천 → 미리보기 → 적용.
    await tester.tap(find.byKey(const ValueKey('lyrics-suggest')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('lyric-suggestion-sheet')),
      findsOneWidget,
    );
    expect(find.text('후렴'), findsNWidgets(2));
    expect(find.text('브릿지'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('lyrics-suggestion-apply')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lyrics-suggestion-apply')));
    await tester.pumpAndSettle();
    await flushIo(tester);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lyric-tag-4')),
        matching: find.text('후렴'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lyric-tag-12')),
        matching: find.text('브릿지'),
      ),
      findsOneWidget,
    );
    expect(
      File('${dir.path}/lyrics.json').readAsStringSync(),
      contains('"section":"chorus"'),
    );

    // 되돌리기 → 태그가 사라진다.
    await tester.tap(find.byKey(const ValueKey('lyrics-undo')));
    await tester.pump();
    await flushIo(tester);
    expect(find.byKey(const ValueKey('lyric-tag-4')), findsNothing);
    expect(
      File('${dir.path}/lyrics.json').readAsStringSync(),
      isNot(contains('"section"')),
    );

    // 섹션 태그 편집 모드: 줄을 눌러 직접 태그를 붙이고 지운다.
    await tester.tap(find.byKey(const ValueKey('lyrics-tag-mode')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lyrics-tag-hint')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lyric-tag-0')),
        matching: find.text('+ 태그'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('첫 절 가사 하나'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lyric-section-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lyric-section-verse')));
    await tester.pumpAndSettle();
    await flushIo(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lyric-tag-0')),
        matching: find.text('절'),
      ),
      findsOneWidget,
    );
    expect(
      File('${dir.path}/lyrics.json').readAsStringSync(),
      contains('"section":"verse"'),
    );
    // 다시 눌러 «태그 없음».
    await tester.tap(find.text('첫 절 가사 하나'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lyric-section-none')));
    await tester.pumpAndSettle();
    await flushIo(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('lyric-tag-0')),
        matching: find.text('+ 태그'),
      ),
      findsOneWidget,
    );
    expect(
      File('${dir.path}/lyrics.json').readAsStringSync(),
      isNot(contains('"section"')),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('320×568에서 가사 화면·추천 시트·태그 시트가 넘치지 않는다', (tester) async {
    await pumpMixer(tester);
    tester.view.physicalSize = const Size(320, 568);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('lyrics-paste')));
    await tester.pumpAndSettle();
    final long = List.generate(10, (i) => '아주 길고 긴 가사 줄 테스트 $i').join('\n');
    await tester.enterText(find.byType(TextField), long);
    await tester.pump();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('lyrics-tag-mode')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('lyrics-suggest')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
