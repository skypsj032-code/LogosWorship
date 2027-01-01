import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/worship_pad.dart';

void main() {
  group('12키 이조', () {
    test('C~B 12개 키, 반음 번호 0~11', () {
      expect(PadKey.values.length, 12);
      expect(PadKey.values.map((k) => k.label).toList(), [
        'C',
        'C♯',
        'D',
        'D♯',
        'E',
        'F',
        'F♯',
        'G',
        'G♯',
        'A',
        'A♯',
        'B',
      ]);
      expect(PadKey.c.semitone, 0);
      expect(PadKey.b.semitone, 11);
      expect(PadKey.c.koreanLabel, '도');
      expect(PadKey.a.koreanLabel, '라');
    });

    test('반음 이조는 12키 안을 돈다', () {
      expect(PadKey.c.transposed(4), PadKey.e);
      expect(PadKey.e.transposed(-4), PadKey.c);
      expect(PadKey.b.transposed(1), PadKey.c);
      expect(PadKey.c.transposed(-1), PadKey.b);
      expect(PadKey.a.transposed(12), PadKey.a);
      expect(PadKey.c.transposed(-13), PadKey.b);
      // 곡 키 + 라이브 피치(반음): G + 2 = A, C − 2 = A♯.
      expect(padKeyFromName('G')!.transposed(2), PadKey.a);
      expect(padKeyFromName('C')!.transposed(-2), PadKey.aSharp);
    });

    test('기본 주파수는 C3=130.81 Hz 기준 (A=220 Hz)', () {
      expect(PadKey.c.rootHz, closeTo(130.81, 1e-9));
      expect(PadKey.a.rootHz, closeTo(220.0, 0.05));
      expect(PadKey.c.transposed(12).rootHz, closeTo(PadKey.c.rootHz, 1e-9));
      expect(PadKey.a.rootHz / PadKey.c.rootHz, closeTo(1.6818, 1e-3));
    });

    test('이름에서 으뜸음을 읽는다 (♯/♭/m 포함)', () {
      expect(padKeyFromName('C'), PadKey.c);
      expect(padKeyFromName('C#'), PadKey.cSharp);
      expect(padKeyFromName('Db'), PadKey.cSharp);
      expect(padKeyFromName('F♯m'), PadKey.fSharp);
      expect(padKeyFromName('Bm'), PadKey.b);
      expect(padKeyFromName('G'), PadKey.g);
      expect(padKeyFromName(''), isNull);
      expect(padKeyFromName('H'), isNull);
      expect(padKeyFromName('N'), isNull);
    });
  });

  group('등전력 크로스페이드 곡선', () {
    test('양 끝값과 가운데', () {
      expect(PadCurves.fadeIn(0), 0);
      expect(PadCurves.fadeIn(1), 1);
      expect(PadCurves.fadeOut(0), 1);
      expect(PadCurves.fadeOut(1), 0);
      final mid = PadCurves.crossfade(0.5);
      expect(mid.from, closeTo(math.sqrt1_2, 1e-9));
      expect(mid.to, closeTo(math.sqrt1_2, 1e-9));
    });

    test('겹치는 동안 두 키의 힘의 합이 1로 유지된다', () {
      for (var i = 0; i <= 20; i++) {
        final t = i / 20;
        final mix = PadCurves.crossfade(t);
        expect(mix.power, closeTo(1.0, 1e-9), reason: 't=$t');
        expect(mix.from, greaterThanOrEqualTo(0));
        expect(mix.to, greaterThanOrEqualTo(0));
      }
    });

    test('옛 키는 줄고 새 키는 늘며, 범위 밖·NaN은 잘린다', () {
      var lastFrom = 2.0, lastTo = -1.0;
      for (var i = 0; i <= 10; i++) {
        final t = i / 10;
        final mix = PadCurves.crossfade(t);
        expect(mix.from, lessThanOrEqualTo(lastFrom));
        expect(mix.to, greaterThanOrEqualTo(lastTo));
        lastFrom = mix.from;
        lastTo = mix.to;
      }
      expect(PadCurves.fadeIn(-1), 0);
      expect(PadCurves.fadeIn(2), 1);
      expect(PadCurves.fadeOut(-1), 1);
      expect(PadCurves.fadeOut(2), 0);
      expect(PadCurves.fadeIn(double.nan), 0);
    });
  });

  group('4초 페이드아웃', () {
    test('기본 페이드아웃은 4초, 곡선은 1에서 정확히 0으로', () {
      expect(padFadeOutSec, 4.0);
      expect(const WorshipPadState().fadeOutSec, 4.0);
      expect(PadCurves.release(0), 1.0);
      expect(PadCurves.release(1), 0.0);
      expect(PadCurves.release(1.5), 0.0);
      // k=4.5: x=0.5(2초) → exp(-2.25) - exp(-4.5)·0.5 ≈ 0.0998.
      expect(PadCurves.release(0.5), closeTo(0.09984, 1e-4));
      var last = 2.0;
      for (var i = 0; i <= 40; i++) {
        final v = PadCurves.release(i / 40);
        expect(v, lessThanOrEqualTo(last));
        last = v;
      }
    });

    test('정지하면 4초 동안 줄어 0이 된다', () {
      var s = const WorshipPadState().setEnabled(true);
      expect(s.phase, PadPhase.sounding);
      s = s.onStop();
      expect(s.phase, PadPhase.fadingOut);
      expect(s.envelope, 1.0);
      expect(s.progress, 0);

      s = s.advance(2.0);
      expect(s.fadingOut, isTrue);
      expect(s.progress, closeTo(0.5, 1e-9));
      expect(s.envelope, closeTo(PadCurves.release(0.5), 1e-9));

      s = s.advance(1.999);
      expect(s.fadingOut, isTrue);
      expect(s.envelope, greaterThan(0));

      s = s.advance(0.002);
      expect(s.phase, PadPhase.off);
      expect(s.envelope, 0);
      expect(s.outputLevel, 0);
      expect(s.keyGains, isEmpty);
      expect(s.enabled, isTrue); // 스위치는 켜져 있다: 다음 재생 때 다시 올라온다.
    });

    test('페이드아웃 중 키를 바꾸면 소리 없이 다음 키만 바꿔 둔다', () {
      var s = const WorshipPadState().setEnabled(true).onStop();
      s = s.setKey(PadKey.g);
      expect(s.phase, PadPhase.fadingOut);
      expect(s.key, PadKey.g);
      expect(s.fromKey, isNull);
    });

    test('페이드아웃 시간을 바꿀 수 있다', () {
      var s = const WorshipPadState()
          .withFadeOutSec(2.0)
          .setEnabled(true)
          .onStop();
      s = s.advance(1.0);
      expect(s.progress, closeTo(0.5, 1e-9));
      s = s.advance(1.0);
      expect(s.phase, PadPhase.off);
      // 0초 페이드아웃은 즉시 꺼진다.
      final instant = const WorshipPadState()
          .withFadeOutSec(0)
          .setEnabled(true)
          .onStop();
      expect(instant.phase, PadPhase.off);
      // 범위 밖은 잘린다.
      expect(const WorshipPadState().withFadeOutSec(-3).fadeOutSec, 0);
      expect(const WorshipPadState().withFadeOutSec(99).fadeOutSec, 30);
    });
  });

  group('패드 유지(Keep Pad)와 크로스페이드', () {
    test('Keep Pad를 켜면 정지해도 소리가 유지된다', () {
      var s = const WorshipPadState().withKeepOnStop(true).setEnabled(true);
      expect(s.phase, PadPhase.sounding);
      expect(s.isHeld, isFalse);
      final kept = s.onStop();
      expect(kept.phase, PadPhase.sounding);
      expect(kept.isHeld, isTrue);
      expect(kept.envelope, 1.0);
      expect(
        kept.outputLevel,
        closeTo(PadSynthParams.fromState(kept).masterGain, 1e-9),
      );
      // 시간이 지나도 그대로다.
      expect(kept.advance(30).isHeld, isTrue);
      // 다음 곡이 시작되면 유지 표시가 풀린다.
      final played = kept.onPlay();
      expect(played.isHeld, isFalse);
      expect(played.phase, PadPhase.sounding);
      expect(played.envelope, 1.0);
    });

    test('기본값은 Keep Pad 꺼짐, 페이드아웃', () {
      expect(const WorshipPadState().keepOnStop, isFalse);
      final s = const WorshipPadState().setEnabled(true).onStop();
      expect(s.phase, PadPhase.fadingOut);
      expect(s.held, isFalse);
    });

    test('키를 바꾸면 3.5초 등전력 크로스페이드로 옮겨 간다', () {
      var s = const WorshipPadState().setEnabled(true);
      expect(s.keyGains, {PadKey.c: 1.0});
      s = s.setKey(PadKey.e);
      expect(s.phase, PadPhase.crossfading);
      expect(s.fromKey, PadKey.c);
      expect(s.key, PadKey.e);
      expect(s.crossfadeSec, 3.5);
      expect(padCrossfadeSec, 3.5);
      var g = s.keyGains;
      expect(g[PadKey.c], 1.0);
      expect(g[PadKey.e], 0.0);

      s = s.advance(1.75);
      expect(s.crossing, isTrue);
      expect(s.progress, closeTo(0.5, 1e-9));
      g = s.keyGains;
      expect(g[PadKey.c], closeTo(math.sqrt1_2, 1e-9));
      expect(g[PadKey.e], closeTo(math.sqrt1_2, 1e-9));
      expect(s.envelope, 1.0); // 등전력이라 전체 크기는 그대로

      s = s.advance(1.75);
      expect(s.phase, PadPhase.sounding);
      expect(s.fromKey, isNull);
      expect(s.progress, 0);
      expect(s.keyGains, {PadKey.e: 1.0});
    });

    test('크로스페이드 도중 다시 키를 바꾸면 지금 목표 키에서 새 키로 간다', () {
      var s = const WorshipPadState()
          .setEnabled(true)
          .setKey(PadKey.d)
          .advance(1.0);
      s = s.setKey(PadKey.g);
      expect(s.fromKey, PadKey.d);
      expect(s.key, PadKey.g);
      expect(s.progress, 0);
      s = s.advance(3.5);
      expect(s.keyGains, {PadKey.g: 1.0});
    });

    test('유지 중에 키를 바꾸면 크로스페이드 뒤에도 유지 상태가 남는다', () {
      var s = const WorshipPadState()
          .withKeepOnStop(true)
          .setEnabled(true)
          .onStop();
      expect(s.isHeld, isTrue);
      s = s.setKey(PadKey.a);
      expect(s.crossing, isTrue);
      expect(s.held, isTrue);
      s = s.advance(3.5);
      expect(s.phase, PadPhase.sounding);
      expect(s.isHeld, isTrue);
      expect(s.key, PadKey.a);
      // 유지 중에 정지를 다시 불러도 그대로다.
      expect(s.onStop(), s);
    });

    test('같은 키를 다시 누르면 아무 일도 없다', () {
      final s = const WorshipPadState().setEnabled(true);
      expect(s.setKey(PadKey.c), same(s));
      expect(s.setEnabled(true), same(s));
    });

    test('스위치를 끄면 Keep Pad와 상관없이 페이드아웃한다', () {
      var s = const WorshipPadState()
          .withKeepOnStop(true)
          .setEnabled(true)
          .onStop();
      expect(s.isHeld, isTrue);
      s = s.setEnabled(false);
      expect(s.fadingOut, isTrue);
      expect(s.enabled, isFalse);
      s = s.advance(4.0);
      expect(s.phase, PadPhase.off);
      // 꺼진 채로 키를 바꾸면 다음에 켤 키만 바뀐다.
      final off = s.setKey(PadKey.f);
      expect(off.phase, PadPhase.off);
      expect(off.key, PadKey.f);
      // 다시 켜면 그 키로 시작한다.
      final on = off.setEnabled(true);
      expect(on.phase, PadPhase.sounding);
      expect(on.keyGains, {PadKey.f: 1.0});
    });

    test('재생 중지·재개: 페이드아웃 중 재생하면 다시 올라온다', () {
      var s = const WorshipPadState().setEnabled(true).onStop().advance(1.0);
      expect(s.fadingOut, isTrue);
      s = s.onPlay();
      expect(s.phase, PadPhase.sounding);
      expect(s.envelope, 1.0);
      expect(s.fromKey, isNull);
      expect(s.progress, 0);
      // 꺼져 있으면 재생·정지가 아무 일도 하지 않는다.
      const off = WorshipPadState();
      expect(off.onPlay(), same(off));
      expect(off.onStop(), same(off));
      expect(off.advance(1), same(off));
    });

    test('슬라이더 값은 0~1로 잘리고 NaN은 무시한다', () {
      const s = WorshipPadState();
      expect(s.withTone(2).tone, 1.0);
      expect(s.withTone(-1).tone, 0.0);
      expect(s.withMotion(0.7).motion, 0.7);
      expect(s.withVolume(5).volume, 1.0);
      expect(s.withTone(double.nan).tone, s.tone);
      expect(s.withKeepOnStop(true).keepOnStop, isTrue);
      expect(s.withCrossfadeSec(99).crossfadeSec, 15);
    });
  });

  group('합성 모델 (PadSynthParams)', () {
    test('Tone: 0이면 300 Hz 따뜻함, 1이면 약 12.5 kHz 밝음', () {
      final warm = PadSynthParams.fromState(
        const WorshipPadState(key: PadKey.c, tone: 0),
      );
      expect(warm.cutoffHz, closeTo(300, 1e-6));
      expect(warm.filter2Hz, closeTo(375, 1e-6));
      expect(warm.airDb, closeTo(-11, 1e-9));
      expect(warm.raspDb, closeTo(-5.5, 1e-9));

      final bright = PadSynthParams.fromState(
        const WorshipPadState(key: PadKey.c, tone: 1),
      );
      expect(bright.cutoffHz, closeTo(300 * 20.8 * 2, 1e-3));
      expect(bright.airDb, closeTo(-2, 1e-9));
      expect(bright.raspDb, closeTo(-2.0, 1e-9));

      // 60 %까지는 smoothstep 보정이 없다(u=0).
      final sixty = PadSynthParams.fromState(
        const WorshipPadState(key: PadKey.c, tone: 0.6),
      );
      expect(sixty.cutoffHz, closeTo(300 * math.pow(20.8, 0.6), 1e-6));
      expect(sixty.airDb, closeTo(-11, 1e-9));

      // 80 %에서는 보정이 켜진다(e = smoothstep(0.5) = 0.5).
      final eighty = PadSynthParams.fromState(
        const WorshipPadState(key: PadKey.c, tone: 0.8),
      );
      final plain = 300 * math.pow(20.8, 0.8);
      expect(eighty.cutoffHz, closeTo(plain * math.pow(2, 0.5), 1e-6));
      expect(eighty.airDb, closeTo(-6.5, 1e-9));
    });

    test('Motion과 Volume 커브', () {
      final still = PadSynthParams.fromState(
        const WorshipPadState(key: PadKey.a, motion: 0, volume: 0),
      );
      expect(still.rootHz, closeTo(220.0, 0.05));
      expect(still.lfoHz, closeTo(0.06, 1e-9));
      expect(still.lfoCutHz, 0);
      expect(still.tremoloDepth, 0);
      expect(still.masterGain, 0);

      final moving = PadSynthParams.fromState(
        const WorshipPadState(key: PadKey.a, tone: 0.5, motion: 1, volume: 1),
      );
      final cut = 300 * math.pow(20.8, 0.5);
      expect(moving.lfoHz, closeTo(0.41, 1e-9));
      expect(moving.lfoCutHz, closeTo(cut * 0.35, 1e-6));
      expect(moving.tremoloDepth, closeTo(0.18, 1e-9));
      expect(moving.masterGain, closeTo(0.9, 1e-9));

      final half = PadSynthParams.fromState(const WorshipPadState(volume: 0.5));
      expect(half.masterGain, closeTo(math.pow(0.5, 1.6) * 0.9, 1e-9));
    });

    test('4개 현 파트 · 오실레이터 13개 · 따뜻한 배음 법칙', () {
      expect(padSections.length, 4);
      expect(padSections.fold<int>(0, (n, s) => n + s.voices), padVoicesPerKey);
      expect(padVoicesPerKey, 13);
      expect(padSections[0].multiple, 0.5);
      expect(padSections[0].amp, closeTo(0.0674, 1e-9));
      expect(padSections[3].multiple, 2.0);
      expect(padSections[3].pan, 0.5);

      expect(padHarmonicAmp(1), 1.0);
      expect(padHarmonicAmp(2), closeTo(math.pow(2, -1.55), 1e-9));
      expect(
        padHarmonicAmp(20),
        closeTo(math.pow(20, -1.55) * math.exp(-8 / 8), 1e-9),
      );
      expect(padHarmonicAmp(0), 0);
      expect(padHarmonicAmp(40), 0);
    });

    test('outputLevel = 볼륨 커브 × 봉투', () {
      final s = const WorshipPadState(volume: 0.8).setEnabled(true);
      final p = PadSynthParams.fromState(s);
      expect(s.outputLevel, closeTo(p.masterGain, 1e-9));
      final fading = s.onStop().advance(2.0);
      expect(
        fading.outputLevel,
        closeTo(p.masterGain * PadCurves.release(0.5), 1e-9),
      );
    });
  });
}
