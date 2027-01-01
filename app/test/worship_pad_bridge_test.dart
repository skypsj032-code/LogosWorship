// 워십 패드 브리지 테스트: 심볼이 있는 빌드의 인자 전달·클램프·변경분만 밀어 넣기,
// 심볼이 없는(OFF/이전 .so) 빌드의 조용한 no-op, 그리고 패드 바 위젯 → 브리지 연결.
import 'dart:ffi';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/openstems_ffi.dart';
import 'package:open_stems/engine/worship_pad.dart';
import 'package:open_stems/engine/worship_pad_bridge.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/worship_pad_bar.dart';

/// 가짜 네이티브 심볼: 받은 호출을 순서대로 적는다.
class _Recorder {
  _Recorder({this.avail = 1});
  final int avail;
  final log = <String>[];

  /// 심볼 묶음. `available`을 부를 때마다 로그에 남는다.
  PadSymbols symbols() => PadSymbols(
    available: (p) {
      log.add('available:${p.address}');
      return avail;
    },
    setEnabled: (p, on) => log.add('enabled:$on'),
    setKey: (p, key) => log.add('key:$key'),
    setTone: (p, v) => log.add('tone:${_fmt(v)}'),
    setMotion: (p, v) => log.add('motion:${_fmt(v)}'),
    setVolume: (p, v) => log.add('volume:${_fmt(v)}'),
    setKeepOnStop: (p, keep) => log.add('keep:$keep'),
    setFadeSec: (p, sec) => log.add('fade:${_fmt(sec)}'),
    setCrossfadeSec: (p, sec) => log.add('crossfade:${_fmt(sec)}'),
    transportPlay: (p) => log.add('play'),
    transportStop: (p) => log.add('stop'),
  );

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(1) : v.toString();
}

/// 믹서 화면의 `_setPad` 와 같은 배선: 바뀐 설정만 브리지로 보내고 상태를 다시 그린다.
class _PadHost extends StatefulWidget {
  const _PadHost(this.bridge);
  final WorshipPadBridge bridge;

  @override
  State<_PadHost> createState() => _PadHostState();
}

class _PadHostState extends State<_PadHost> {
  WorshipPadState _pad = const WorshipPadState();

  void _set(WorshipPadState Function(WorshipPadState) change) {
    final next = change(_pad);
    if (next == _pad) return;
    pushPadChanges(widget.bridge, _pad, next);
    setState(() => _pad = next);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: Palette.theme(),
    home: Scaffold(
      body: SingleChildScrollView(
        child: WorshipPadBar(
          state: _pad,
          onEnabled: (v) => _set((s) => s.setEnabled(v)),
          onKey: (k) => _set((s) => s.setKey(k)),
          onTone: (v) => _set((s) => s.withTone(v)),
          onMotion: (v) => _set((s) => s.withMotion(v)),
          onVolume: (v) => _set((s) => s.withVolume(v)),
          onKeep: (v) => _set((s) => s.withKeepOnStop(v)),
        ),
      ),
    ),
  );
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

  group('WorshipPadBridge (FFI)', () {
    final player = Pointer<OsPlayer>.fromAddress(0x1234);

    test('심볼이 있으면 인자를 그대로 네이티브에 넘긴다', () {
      final r = _Recorder();
      final b = WorshipPadBridge(r.symbols(), player);
      expect(b.available, isTrue);
      expect(r.log, ['available:${player.address}']);
      r.log.clear();

      b.setEnabled(true);
      b.setEnabled(false);
      b.setKey(PadKey.g);
      b.setTone(0.75);
      b.setMotion(0.25);
      b.setVolume(0.6);
      b.setKeepOnStop(true);
      b.setFadeSec(4.0);
      b.setCrossfadeSec(3.5);
      b.transportPlay();
      b.transportStop();
      expect(r.log, [
        'enabled:1',
        'enabled:0',
        'key:7',
        'tone:0.75',
        'motion:0.25',
        'volume:0.6',
        'keep:1',
        'fade:4.0',
        'crossfade:3.5',
        'play',
        'stop',
      ]);
    });

    test('값은 0~1(페이드 0~30, 크로스페이드 0~15)로 자르고 NaN은 0으로 보낸다', () {
      final r = _Recorder();
      final b = WorshipPadBridge(r.symbols(), player);
      r.log.clear();
      b.setTone(1.7);
      b.setTone(-0.2);
      b.setMotion(double.nan);
      b.setVolume(2.0);
      b.setFadeSec(99);
      b.setFadeSec(double.nan);
      b.setCrossfadeSec(-5);
      expect(r.log, [
        'tone:1.0',
        'tone:0.0',
        'motion:0.0',
        'volume:1.0',
        'fade:30.0',
        'fade:0.0',
        'crossfade:0.0',
      ]);
    });

    test('applyAll은 설정 전체를 키→값→켜기 순서로 밀어 넣는다', () {
      final r = _Recorder();
      final b = WorshipPadBridge(r.symbols(), player);
      r.log.clear();
      const state = WorshipPadState(
        enabled: true,
        key: PadKey.a,
        tone: 0.9,
        motion: 0.1,
        volume: 0.5,
        keepOnStop: true,
        fadeOutSec: 6,
        crossfadeSec: 2,
        phase: PadPhase.sounding,
      );
      b.applyAll(state);
      expect(r.log, [
        'key:9',
        'tone:0.9',
        'motion:0.1',
        'volume:0.5',
        'keep:1',
        'fade:6.0',
        'crossfade:2.0',
        'enabled:1',
      ]);
    });

    test('OFF 빌드(available가 0)면 available만 false이고 호출은 그대로 나간다', () {
      final r = _Recorder(avail: 0);
      final b = WorshipPadBridge(r.symbols(), player);
      expect(b.available, isFalse);
      b.setEnabled(true);
      expect(r.log, ['available:${player.address}', 'enabled:1']);
    });

    test('심볼이 하나도 없는 라이브러리(이전 .so)에서도 크래시 없이 no-op', () {
      final b = WorshipPadBridge(PadSymbols.none, player);
      expect(b.available, isFalse);
      expect(() => b.setEnabled(true), returnsNormally);
      b.setKey(PadKey.b);
      b.setTone(0.4);
      b.setMotion(0.2);
      b.setVolume(0.8);
      b.setKeepOnStop(true);
      b.setFadeSec(3);
      b.setCrossfadeSec(1);
      b.transportPlay();
      b.transportStop();
      b.applyAll(const WorshipPadState(enabled: true, key: PadKey.fSharp));
    });

    test('일부 심볼만 있는 라이브러리: 있는 것만 부르고 나머지는 건너뛴다', () {
      final log = <String>[];
      final partial = PadSymbols(setEnabled: (p, on) => log.add('enabled:$on'));
      final b = WorshipPadBridge(partial, player);
      expect(b.available, isFalse); // available 심볼조차 없다
      b.setEnabled(true);
      b.setKey(PadKey.d);
      b.transportStop();
      expect(log, ['enabled:1']);
    });

    test('실제 라이브러리(패드 심볼이 없는 프로세스 핸들)에서 조용히 null로 떨어진다', () {
      // 테스트 호스트 프로세스에는 os_player_* 심볼이 없다: lookup이 던지지 않고 null이어야 한다.
      final symbols = PadSymbols.lookup(DynamicLibrary.process());
      expect(symbols.available, isNull);
      expect(symbols.setEnabled, isNull);
      expect(symbols.transportStop, isNull);
      final b = WorshipPadBridge(symbols, player);
      expect(b.available, isFalse);
      b.setEnabled(true);
      b.transportPlay();
      b.applyAll(const WorshipPadState(enabled: true));
    });
  });

  group('pushPadChanges', () {
    final player = Pointer<OsPlayer>.fromAddress(0x99);

    test('바뀐 항목만 보낸다 (켜기·키·슬라이더·Keep·페이드)', () {
      final r = _Recorder();
      final b = WorshipPadBridge(r.symbols(), player);
      r.log.clear();
      const a = WorshipPadState();

      final on = a.setEnabled(true);
      pushPadChanges(b, a, on);
      expect(r.log, ['enabled:1']);

      final k = on.setKey(PadKey.e);
      pushPadChanges(b, on, k);
      final t = k.withTone(0.9);
      pushPadChanges(b, k, t);
      final m = t.withMotion(0.6);
      pushPadChanges(b, t, m);
      final v = m.withVolume(0.4);
      pushPadChanges(b, m, v);
      final kp = v.withKeepOnStop(true);
      pushPadChanges(b, v, kp);
      final fd = kp.withFadeOutSec(9);
      pushPadChanges(b, kp, fd);
      final xf = fd.withCrossfadeSec(1.5);
      pushPadChanges(b, fd, xf);
      expect(r.log, [
        'enabled:1',
        'key:4',
        'tone:0.9',
        'motion:0.6',
        'volume:0.4',
        'keep:1',
        'fade:9.0',
        'crossfade:1.5',
      ]);
    });

    test('같은 상태면 아무것도 보내지 않고, 진행(크로스페이드·페이드아웃)은 설정으로 보내지 않는다', () {
      final r = _Recorder();
      final b = WorshipPadBridge(r.symbols(), player);
      r.log.clear();
      const s = WorshipPadState(
        enabled: true,
        phase: PadPhase.crossfading,
        fromKey: PadKey.c,
        key: PadKey.g,
      );
      pushPadChanges(b, s, s);
      final progressed = s.advance(1.0);
      expect(progressed, isNot(s)); // 진행은 바뀌었지만
      pushPadChanges(b, s, progressed);
      expect(r.log, isEmpty); // 브리지로는 아무것도 가지 않는다(엔진이 스스로 진행)
    });

    test('OFF 빌드(심볼 없음)에서도 pushPadChanges는 조용하다', () {
      final b = WorshipPadBridge(PadSymbols.none, player);
      const a = WorshipPadState();
      final next = a
          .setEnabled(true)
          .setKey(PadKey.b)
          .withTone(0.8)
          .withMotion(0.5)
          .withVolume(0.3)
          .withKeepOnStop(true);
      expect(() => pushPadChanges(b, a, next), returnsNormally);
    });
  });

  group('패드 바 위젯 → 브리지', () {
    testWidgets('켜기·12키·Tone/Motion/Volume·Keep Pad 조작이 브리지로 흐른다', (
      tester,
    ) async {
      final r = _Recorder();
      final bridge = WorshipPadBridge(
        r.symbols(),
        Pointer<OsPlayer>.fromAddress(0x10),
      );
      r.log.clear();
      await tester.pumpWidget(_PadHost(bridge));

      // 켜기.
      await tester.tap(find.byKey(const ValueKey('pad-toggle')));
      await tester.pump();
      expect(r.log.last, 'enabled:1');
      expect(find.text('C 키 재생 중'), findsOneWidget);

      // 12키: G.
      await tester.tap(find.byKey(const ValueKey('pad-key-g')));
      await tester.pump();
      expect(r.log.last, 'key:7');
      expect(find.text('G 키로 전환 중…'), findsOneWidget);

      // Tone 슬라이더: 오른쪽으로 끌면 값이 오른다.
      final toneBefore = r.log.length;
      await tester.drag(
        find.byKey(const ValueKey('pad-tone')),
        const Offset(120, 0),
      );
      await tester.pump();
      expect(
        r.log.skip(toneBefore).where((s) => s.startsWith('tone:')),
        isNotEmpty,
      );

      // Motion·Volume 슬라이더.
      final motionBefore = r.log.length;
      await tester.drag(
        find.byKey(const ValueKey('pad-motion')),
        const Offset(80, 0),
      );
      await tester.pump();
      expect(
        r.log.skip(motionBefore).where((s) => s.startsWith('motion:')),
        isNotEmpty,
      );
      final volBefore = r.log.length;
      await tester.drag(
        find.byKey(const ValueKey('pad-volume')),
        const Offset(-80, 0),
      );
      await tester.pump();
      expect(
        r.log.skip(volBefore).where((s) => s.startsWith('volume:')),
        isNotEmpty,
      );

      // Keep Pad.
      await tester.ensureVisible(find.byKey(const ValueKey('pad-keep')));
      await tester.tap(find.byKey(const ValueKey('pad-keep')));
      await tester.pump();
      expect(r.log.last, 'keep:1');

      // 끄기: 브리지로 enabled:0.
      await tester.ensureVisible(find.byKey(const ValueKey('pad-toggle')));
      await tester.tap(find.byKey(const ValueKey('pad-toggle')));
      await tester.pump();
      expect(r.log.last, 'enabled:0');
    });

    testWidgets('심볼 없는(OFF) 브리지여도 패드 바 조작이 크래시 없이 상태만 바꾼다', (tester) async {
      final bridge = WorshipPadBridge(
        PadSymbols.none,
        Pointer<OsPlayer>.fromAddress(0x20),
      );
      await tester.pumpWidget(_PadHost(bridge));
      await tester.tap(find.byKey(const ValueKey('pad-toggle')));
      await tester.pump();
      expect(find.text('C 키 재생 중'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pad-key-a')));
      await tester.pump();
      expect(find.text('A 키로 전환 중…'), findsOneWidget);
    });
  });
}
