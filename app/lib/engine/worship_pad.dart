// 12키 워십 패드 — 샘플 없이 코드로 합성하는 스트링 패드의 순수 상태·합성 모델.
//
// 원작: marcuspee/string-pads (GPL-3.0)
//   https://github.com/marcuspee/string-pads — Web Audio 로 만든 12키 패드(index.html).
//   같은 GPL-3.0 이라 합성 설계를 LogosWorship 용으로 옮겼다: 4개 현 파트 × 디튠 오실레이터
//   13개(첼로·비올라·2바이올린·1바이올린), Tone(따뜻함~밝음)·Motion(정지~느린 변화) 커브,
//   등전력(equal-power) 크로스페이드, 4초 릴리즈 페이드아웃.
//   engine/src/pad_engine.hpp · .cpp (C++ 이식, 미컴파일)도 이 파일과 같은 상수를 쓴다.
//
// 위젯·플러그인·파일 입출력 없이 돌아가므로 믹서 화면과 단위 테스트가 함께 쓴다.
import 'dart:math' as math;

/// 12 반음 키 (C~B). 인덱스가 반음 번호다: C = 0 … B = 11.
enum PadKey { c, cSharp, d, dSharp, e, f, fSharp, g, gSharp, a, aSharp, b }

extension PadKeyX on PadKey {
  static const _labels = [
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
  ];
  static const _korean = [
    '도',
    '도♯',
    '레',
    '레♯',
    '미',
    '파',
    '파♯',
    '솔',
    '솔♯',
    '라',
    '라♯',
    '시',
  ];

  /// 반음 번호 0~11.
  int get semitone => index;

  /// 버튼과 상태 표시에 쓰는 이름 (C, C♯ … B). 원작 NOTES와 같은 표기다.
  String get label => _labels[index];

  /// 한국어 계이름 (도, 도♯ … 시). 키 버튼의 보조 이름으로 쓴다.
  String get koreanLabel => _korean[index];

  /// [steps] 반음 위(음수면 아래)의 키. 12키 안을 돈다: B + 1 = C.
  PadKey transposed(int steps) {
    const n = 12;
    return PadKey.values[((index + steps) % n + n) % n];
  }

  /// 이 키의 기본 주파수(Hz). 원작과 같이 C3 = 130.81 Hz가 기준이다 (C=130.81, A=220).
  double get rootHz => padBaseHz * math.pow(2, semitone / 12).toDouble();
}

/// «C», «C#», «Db», «Dm», «F♯m» 같은 이름에서 으뜸음을 읽는다. 못 읽으면 null.
/// 곡의 조(ChordChart.key.label 등)를 패드 키로 옮길 때 쓴다.
PadKey? padKeyFromName(String name) {
  final s = name.trim();
  if (s.isEmpty) return null;
  const natural = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11};
  final upper = s[0].toUpperCase();
  var pc = natural[upper];
  if (pc == null) return null;
  if (s.length > 1) {
    final second = s[1];
    if (second == '#' || second == '♯') pc += 1;
    if (second == 'b' || second == '♭') pc -= 1;
  }
  return PadKey.values[((pc % 12) + 12) % 12];
}

/// 원작의 기준음: C3 = 130.81 Hz.
const double padBaseHz = 130.81;

/// 키·프리셋을 바꿀 때 옛 키와 새 키가 겹치는 시간(초). 원작 XF = 3.5 s.
const double padCrossfadeSec = 3.5;

/// 페이드아웃 기본 시간(초). 원작의 4초 페이드아웃과 같다.
const double padFadeOutSec = 4.0;

/// 페이드아웃 곡선(원작 relCurve)의 감쇠 상수 k = 4.5.
const double padReleaseK = 4.5;

/// 등전력(equal-power) 크로스페이드와 페이드아웃 곡선.
abstract final class PadCurves {
  static const double _halfPi = math.pi / 2;

  static double _unit(double t) => t.isNaN ? 0.0 : t.clamp(0.0, 1.0).toDouble();

  /// 크로스페이드가 [t](0~1)만큼 진행됐을 때 새 키의 소리 크기: sin(t·π/2).
  static double fadeIn(double t) {
    final x = _unit(t);
    if (x <= 0) return 0.0;
    if (x >= 1) return 1.0;
    return math.sin(x * _halfPi);
  }

  /// 크로스페이드가 [t](0~1)만큼 진행됐을 때 옛 키의 소리 크기: cos(t·π/2).
  /// fadeIn² + fadeOut² = 1 이라 두 키가 겹치는 동안 소리 크기가 유지된다.
  static double fadeOut(double t) {
    final x = _unit(t);
    if (x <= 0) return 1.0;
    if (x >= 1) return 0.0;
    return math.cos(x * _halfPi);
  }

  /// 두 키의 소리 크기 (옛 키, 새 키).
  static PadCrossfade crossfade(double t) =>
      PadCrossfade(from: fadeOut(t), to: fadeIn(t));

  /// 페이드아웃 곡선(원작 relCurve): 시작은 1, 끝(4초)은 정확히 0.
  /// exp(-k·x) - exp(-k)·x, k = [padReleaseK]. 빠르게 시작해 꼬리가 길게 잦아든다.
  static double release(double t) {
    final x = _unit(t);
    if (x <= 0) return 1.0;
    if (x >= 1) return 0.0;
    final e = math.exp(-padReleaseK);
    return math.exp(-padReleaseK * x) - e * x;
  }
}

/// 등전력 크로스페이드 중 두 키의 소리 크기.
class PadCrossfade {
  const PadCrossfade({required this.from, required this.to});

  /// 옛 키의 크기 (1 → 0).
  final double from;

  /// 새 키의 크기 (0 → 1).
  final double to;

  /// 제곱해 더한 힘. 등전력이면 1이다.
  double get power => from * from + to * to;
}

/// 패드가 지금 하는 일.
enum PadPhase {
  /// 꺼져 있음(소리 없음).
  off,

  /// 소리 남. 곡 재생 중이거나, 정지 뒤 패드를 유지(Keep Pad) 중.
  sounding,

  /// 키를 바꾸며 옛 키에서 새 키로 크로스페이드 중.
  crossfading,

  /// 페이드아웃 중 ([WorshipPadState.progress] 0 → 1).
  fadingOut,
}

/// 워십 패드의 설정과 지금 상태. 불변 값이라 바꿀 때마다 새 상태가 돌아온다.
///
/// 소리는 C++ 패드 엔진(engine/src/pad_engine, Mixer의 독립 버스 — 미컴파일)이 맡는다.
/// 이 모델은 슬라이더·키·정지 시 동작을 값으로 옮겨 두고, 위젯과 테스트가 같은 규칙을 보게
/// 하며, 바뀐 설정은 WorshipPadBridge(os_player_set_pad_*)로 엔진에 전달된다.
class WorshipPadState {
  const WorshipPadState({
    this.enabled = false,
    this.key = PadKey.c,
    this.tone = 0.55,
    this.motion = 0.35,
    this.volume = 0.8,
    this.keepOnStop = false,
    this.fadeOutSec = padFadeOutSec,
    this.crossfadeSec = padCrossfadeSec,
    this.phase = PadPhase.off,
    this.held = false,
    this.fromKey,
    this.progress = 0,
  });

  /// 패드 스위치. 꺼 두면 어떤 것도 소리 내지 않는다.
  final bool enabled;

  /// 지금 키 (크로스페이드 중이면 새로 가는 키).
  final PadKey key;

  /// 음색: 0 = 따뜻함(커트 300 Hz), 1 = 밝음(약 12.5 kHz).
  final double tone;

  /// 움직임: 0 = 정지, 1 = 느린 변화(필터 스웰·트레몰로).
  final double motion;

  /// 볼륨 0~1 (원작처럼 1.6제곱해 0.9를 곱한다).
  final double volume;

  /// 정지·멘트 때 패드를 유지할지. 거짓이면 [fadeOutSec] 동안 페이드아웃한다.
  final bool keepOnStop;

  /// 페이드아웃 시간(초). 기본 4초.
  final double fadeOutSec;

  /// 키를 바꿀 때 크로스페이드 시간(초). 기본 3.5초.
  final double crossfadeSec;

  /// 지금 단계.
  final PadPhase phase;

  /// 곡은 멈췄지만 Keep Pad 로 패드를 유지 중인가.
  final bool held;

  /// 크로스페이드 중이면 옛 키.
  final PadKey? fromKey;

  /// 크로스페이드 또는 페이드아웃 진행 0~1.
  final double progress;

  bool get sounding => phase != PadPhase.off;
  bool get crossing => phase == PadPhase.crossfading;
  bool get fadingOut => phase == PadPhase.fadingOut;

  /// 곡은 멈췄는데 패드만 이어 가고 있는 상태.
  bool get isHeld => phase == PadPhase.sounding && held;

  /// 크로스페이드가 아닐 때의 전체 소리 크기 0~1. 페이드아웃 중이면 줄어든다.
  double get envelope => switch (phase) {
    PadPhase.off => 0,
    PadPhase.fadingOut => PadCurves.release(progress),
    _ => 1,
  };

  /// 키별 소리 크기(볼륨·음색과 무관한 0~1). 꺼져 있으면 비어 있다.
  Map<PadKey, double> get keyGains {
    if (phase == PadPhase.off) return const {};
    if (phase == PadPhase.crossfading) {
      final old = fromKey ?? key;
      final mix = PadCurves.crossfade(progress);
      return old == key ? {key: mix.to} : {old: mix.from, key: mix.to};
    }
    if (phase == PadPhase.fadingOut) {
      return {key: PadCurves.release(progress)};
    }
    return {key: 1};
  }

  /// 지금 실제로 내보내는 전체 이득 (볼륨 커브 × 봉투).
  double get outputLevel =>
      PadSynthParams.fromState(this).masterGain * envelope;

  /// 켜기/끄기. 켜면 바로 소리 내고(부드러운 어택은 합성이 맡는다), 끄면 페이드아웃한다.
  WorshipPadState setEnabled(bool on) {
    if (on) {
      if (enabled &&
          (phase == PadPhase.sounding || phase == PadPhase.crossfading)) {
        return this;
      }
      return _copy(
        enabled: true,
        phase: PadPhase.sounding,
        held: false,
        fromKey: null,
        progress: 0,
      );
    }
    if (!enabled && phase == PadPhase.off) return this;
    if (phase == PadPhase.off) return _copy(enabled: false);
    if (fadeOutSec <= 0) {
      return _copy(
        enabled: false,
        phase: PadPhase.off,
        held: false,
        fromKey: null,
        progress: 0,
      );
    }
    return _copy(
      enabled: false,
      phase: PadPhase.fadingOut,
      held: false,
      fromKey: null,
      progress: 0,
    );
  }

  /// 키를 바꾼다. 소리가 나고 있으면 등전력 크로스페이드로 옮겨 간다.
  /// 꺼져 있거나 페이드아웃 중이면 다음에 켤 키만 바꿔 둔다.
  WorshipPadState setKey(PadKey next) {
    if (next == key) return this;
    if (enabled &&
        (phase == PadPhase.sounding || phase == PadPhase.crossfading)) {
      if (crossfadeSec <= 0) {
        return _copy(
          key: next,
          fromKey: null,
          phase: PadPhase.sounding,
          progress: 0,
        );
      }
      return _copy(
        key: next,
        fromKey: key,
        phase: PadPhase.crossfading,
        progress: 0,
      );
    }
    return _copy(key: next);
  }

  /// 곡이 시작될 때. 켜져 있으면 패드를 다시 올리고(이미 소리 나면 그대로),
  /// 곡 정지로 유지하던 상태([held])는 풀린다.
  WorshipPadState onPlay() {
    if (!enabled) return this;
    if (phase == PadPhase.sounding && !held) return this;
    if (phase == PadPhase.crossfading) return _copy(held: false);
    return _copy(
      phase: PadPhase.sounding,
      held: false,
      fromKey: null,
      progress: 0,
    );
  }

  /// 곡이 멈출 때(일시정지·곡 끝·멘트).
  /// [keepOnStop]이면 패드를 그대로 유지하고, 아니면 [fadeOutSec] 동안 페이드아웃한다.
  WorshipPadState onStop() {
    if (!enabled || phase == PadPhase.off || phase == PadPhase.fadingOut) {
      return this;
    }
    if (keepOnStop) return _copy(held: true);
    if (fadeOutSec <= 0) {
      return _copy(
        phase: PadPhase.off,
        held: false,
        fromKey: null,
        progress: 0,
      );
    }
    return _copy(
      phase: PadPhase.fadingOut,
      held: false,
      fromKey: null,
      progress: 0,
    );
  }

  /// 시간을 [seconds]만큼 흘려보낸다. 크로스페이드·페이드아웃 진행에 쓰인다.
  WorshipPadState advance(double seconds) {
    if (!(seconds > 0) || phase == PadPhase.off || phase == PadPhase.sounding) {
      return this;
    }
    if (phase == PadPhase.crossfading) {
      final sec = crossfadeSec <= 0 ? 0.0 : crossfadeSec;
      final p = sec <= 0 ? 1.0 : progress + seconds / sec;
      if (p >= 1) {
        return _copy(phase: PadPhase.sounding, fromKey: null, progress: 0);
      }
      return _copy(progress: p);
    }
    // fadingOut
    final sec = fadeOutSec <= 0 ? 0.0 : fadeOutSec;
    final p = sec <= 0 ? 1.0 : progress + seconds / sec;
    if (p >= 1) {
      return _copy(
        phase: PadPhase.off,
        held: false,
        fromKey: null,
        progress: 0,
      );
    }
    return _copy(progress: p);
  }

  WorshipPadState withTone(double v) =>
      _copy(tone: v.isNaN ? tone : v.clamp(0.0, 1.0).toDouble());

  WorshipPadState withMotion(double v) =>
      _copy(motion: v.isNaN ? motion : v.clamp(0.0, 1.0).toDouble());

  WorshipPadState withVolume(double v) =>
      _copy(volume: v.isNaN ? volume : v.clamp(0.0, 1.0).toDouble());

  WorshipPadState withKeepOnStop(bool keep) => _copy(keepOnStop: keep);

  WorshipPadState withFadeOutSec(double sec) => _copy(
    fadeOutSec: sec.isNaN ? fadeOutSec : sec.clamp(0.0, 30.0).toDouble(),
  );

  WorshipPadState withCrossfadeSec(double sec) => _copy(
    crossfadeSec: sec.isNaN ? crossfadeSec : sec.clamp(0.0, 15.0).toDouble(),
  );

  static const _unset = Object();

  WorshipPadState _copy({
    bool? enabled,
    PadKey? key,
    double? tone,
    double? motion,
    double? volume,
    bool? keepOnStop,
    double? fadeOutSec,
    double? crossfadeSec,
    PadPhase? phase,
    bool? held,
    Object? fromKey = _unset,
    double? progress,
  }) => WorshipPadState(
    enabled: enabled ?? this.enabled,
    key: key ?? this.key,
    tone: tone ?? this.tone,
    motion: motion ?? this.motion,
    volume: volume ?? this.volume,
    keepOnStop: keepOnStop ?? this.keepOnStop,
    fadeOutSec: fadeOutSec ?? this.fadeOutSec,
    crossfadeSec: crossfadeSec ?? this.crossfadeSec,
    phase: phase ?? this.phase,
    held: held ?? this.held,
    fromKey: identical(fromKey, _unset) ? this.fromKey : fromKey as PadKey?,
    progress: progress ?? this.progress,
  );

  @override
  bool operator ==(Object other) =>
      other is WorshipPadState &&
      other.enabled == enabled &&
      other.key == key &&
      other.tone == tone &&
      other.motion == motion &&
      other.volume == volume &&
      other.keepOnStop == keepOnStop &&
      other.fadeOutSec == fadeOutSec &&
      other.crossfadeSec == crossfadeSec &&
      other.phase == phase &&
      other.held == held &&
      other.fromKey == fromKey &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(
    enabled,
    key,
    tone,
    motion,
    volume,
    keepOnStop,
    fadeOutSec,
    crossfadeSec,
    phase,
    held,
    fromKey,
    progress,
  );

  @override
  String toString() =>
      'WorshipPadState(${key.label}, $phase, enabled: $enabled, '
      'held: $held, from: ${fromKey?.label}, progress: $progress)';
}

/// 현 파트 하나. 원작 sections 표 그대로:
/// 배음 배수(0.5=첼로, 1=비올라, 1.5=2바이올린, 2=1바이올린), 오실레이터별 디튠(센트),
/// 파트 이득, 좌우 위치(-1~1).
class PadSection {
  const PadSection(this.multiple, this.detuneCents, this.amp, this.pan);

  final double multiple;
  final List<double> detuneCents;
  final double amp;
  final double pan;

  int get voices => detuneCents.length;
}

/// 원작의 4개 현 파트: 첼로 3개 · 비올라 4개 · 2바이올린 3개 · 1바이올린 3개 = 오실레이터 13개.
const List<PadSection> padSections = [
  PadSection(0.5, [-7, 0, 6], 0.0674, -0.15),
  PadSection(1.0, [-11, -4, 4, 12], 0.059, -0.35),
  PadSection(1.5, [-6, 2, 8], 0.0449, 0.35),
  PadSection(2.0, [-9, -1, 7], 0.0337, 0.5),
];

/// 패드 한 키의 오실레이터 수 (원작 sections의 detunes를 모두 합친 값).
const int padVoicesPerKey = 13;

/// 따뜻한 현 합성 파형의 최대 배음 수. 원작 warmWave(): n = 1..39 (N = 40).
const int padHarmonics = 39;

/// [n]번째 배음의 세기: n^-1.55, 12배음 위로는 exp(-(n-12)/8)로 더 빨리 줄여
/// 톱니처럼 날카롭지 않고 둥근 현 소리를 만든다.
double padHarmonicAmp(int n) {
  if (n < 1 || n > padHarmonics) return 0;
  final base = math.pow(n, -1.55).toDouble();
  return n > 12 ? base * math.exp(-(n - 12) / 8) : base;
}

/// Tone·Motion·Volume 슬라이더를 실제 합성 값으로 옮긴 것.
/// 원작 applyParams()·toneMap()과 같은 식이고, engine/src/pad_engine.cpp도 같은 상수를 쓴다.
class PadSynthParams {
  const PadSynthParams({
    required this.rootHz,
    required this.cutoffHz,
    required this.filter2Hz,
    required this.airDb,
    required this.raspDb,
    required this.lfoHz,
    required this.lfoCutHz,
    required this.tremoloDepth,
    required this.masterGain,
  });

  factory PadSynthParams.fromState(WorshipPadState s) {
    final tone = s.tone.clamp(0.0, 1.0).toDouble();
    final motion = s.motion.clamp(0.0, 1.0).toDouble();
    final vol = s.volume.clamp(0.0, 1.0).toDouble();
    // Tone: 60 %까지는 그대로, 그 위는 smoothstep 으로 커트가 더 열리고(doubles)
    // 고음 컷(air)과 2.7 kHz 컷(rasp)을 푼다. 0 = 300 Hz, 1 = 300·20.8·2 ≈ 12.48 kHz.
    final double u = math.max(0.0, (tone - 0.6) / 0.4);
    final double e = u * u * (3 - 2 * u);
    final cutoff = 300 * math.pow(20.8, tone) * math.pow(2, e);
    return PadSynthParams(
      rootHz: s.key.rootHz,
      cutoffHz: cutoff.toDouble(),
      filter2Hz: (cutoff * 1.25).toDouble(),
      airDb: -11 + 9 * e,
      raspDb: -5.5 + 3.5 * e,
      lfoHz: 0.06 + 0.35 * motion,
      lfoCutHz: (cutoff * 0.35 * motion).toDouble(),
      tremoloDepth: 0.18 * motion,
      masterGain: math.pow(vol, 1.6).toDouble() * 0.9,
    );
  }

  /// 키의 기본 주파수(Hz).
  final double rootHz;

  /// Tone 필터 커트 (Hz)와 두 번째 저역 필터(cutoff × 1.25).
  final double cutoffHz;
  final double filter2Hz;

  /// 4.3 kHz 하이셸프(air)와 2.7 kHz 피킹(rasp)의 이득(dB).
  final double airDb;
  final double raspDb;

  /// Motion: 필터 LFO 주파수(Hz)·깊이(Hz)와 트레몰로 깊이.
  final double lfoHz;
  final double lfoCutHz;
  final double tremoloDepth;

  /// 볼륨 커브: (volume)^1.6 × 0.9.
  final double masterGain;
}
