// 예배 반주(MR) 원터치 프리셋: 순수 로직만(위젯·플레이어 없이 테스트할 수 있다).
//
// 4트랙·6트랙으로 나눈 곡과 이름이 자유로운 멀티트랙 시퀀스 모두에서 쓸 수 있다.
// 반주 트랙(드럼·베이스·기타·건반·그 외)만 다루고, 보컬은 끄며, 클릭·가이드는 절대 건드리지 않는다.
import 'engine/stem_player.dart';

/// 트랙이 맡는 역할. [StemRole.cue]는 어떤 프리셋도 켜지 않는 클릭·가이드다.
enum StemRole { vocals, drums, bass, guitar, keys, other, cue }

/// 믹서 위의 원터치 예배 프리셋 4종.
enum WorshipPreset { fullBand, medium, keysGuitar, keysOnly }

/// 프리셋이 한 트랙에 요구하는 것.
class PresetTarget {
  const PresetTarget.on(this.gain) : audible = true;
  const PresetTarget.off() : audible = false, gain = null;
  const PresetTarget.untouched() : audible = null, gain = null;

  /// true: 소리 켜기(음소거 해제 + [gain]), false: 음소거, null: 손대지 않음(클릭·가이드).
  final bool? audible;

  /// 켤 때의 볼륨(1 = 기본). 끌 때는 null.
  final double? gain;
}

/// 한 프리셋을 이 곡의 트랙들에 적용한 결과.
class PresetPlan {
  const PresetPlan(this.preset, this.targets);
  final WorshipPreset preset;
  final Map<Stem, PresetTarget> targets;

  /// 이 프리셋으로 소리가 나는 트랙이 하나라도 있는가.
  bool get hasAudible => targets.values.any((t) => t.audible == true);
}

/// 클릭·메트로놈·가이드. `Stem.isCue`와 같은 목록에 한국어 낱말을 더한다.
final _cueLatin = RegExp(
  r'(^|[^a-záéíóúñ])(click|clic|claqueta|metr[oó]nomo|metronome|metro|gu[ií]a|guide|cues?'
  r'|count[ -]?in|countin|contador)'
  r'($|[^a-záéíóúñ])',
  caseSensitive: false,
);
const _cueKorean = ['클릭', '메트로놈', '가이드', '카운트'];

const _b = r'[^a-z0-9áéíóúüñ]';
final _vocals = RegExp(
  '(^|$_b)(vocal|vocals|vox|voice|voices|voz|voces|coro|chorus|choir|cantante|singer)($_b|\$)',
  caseSensitive: false,
);
const _vocalsKorean = ['보컬', '인도', '코러스', '싱어'];
final _drums = RegExp(
  '(^|$_b)(drum|drums|bater[ií]a|bateria|percusi[oó]n|percusion|percussion|perc|kick|snare|'
  'hihat|hat|toms?|cymbals?|ride|crash|clap|shaker)($_b|\$)',
  caseSensitive: false,
);
const _drumsKorean = ['드럼', '킥', '스네어', '심벌', '퍼커션', '타악'];
final _bass = RegExp(
  '(^|$_b)(bass|bajo|baixo|contrabajo|contrabass|subbass)($_b|\$)',
  caseSensitive: false,
);
const _bassKorean = ['베이스'];
final _guitar = RegExp(
  '(^|$_b)(guitar|guitars|guitarra|guitarras|gtr|guit)($_b|\$)',
  caseSensitive: false,
);
const _guitarKorean = ['기타'];
final _keys = RegExp(
  '(^|$_b)(piano|pianos|keys?|keyboard|keyboards|teclado|teclados|tecla|organ|órgano|organo|'
  'synth|synths|sintetizador|sintetizadores|pad|pads|rhodes|wurli|clav)($_b|\$)',
  caseSensitive: false,
);
const _keysKorean = ['건반', '피아노', '키보드', '오르간', '신스', '신디', '패드'];

bool _hasKorean(String s, List<String> words) =>
    words.any((w) => s.contains(w));

/// 자유롭게 지은 트랙 이름으로 역할을 추정한다. 클릭·가이드를 먼저 본다.
///
/// 우선순위: 클릭/가이드 → 보컬 → 드럼 → 베이스 → 기타 → 건반 → 그 외.
/// (‘Bass Drum’은 드럼, ‘Bass Guitar’는 베이스, ‘Synth Bass’는 베이스, ‘Guitar Pad’는 기타.)
StemRole roleOfLabel(String label) {
  final s = label.toLowerCase();
  if (_cueLatin.hasMatch(s) || _hasKorean(s, _cueKorean)) return StemRole.cue;
  if (_vocals.hasMatch(s) || _hasKorean(s, _vocalsKorean)) {
    return StemRole.vocals;
  }
  if (_drums.hasMatch(s) || _hasKorean(s, _drumsKorean)) return StemRole.drums;
  if (_bass.hasMatch(s) || _hasKorean(s, _bassKorean)) return StemRole.bass;
  if (_guitar.hasMatch(s) || _hasKorean(s, _guitarKorean)) {
    return StemRole.guitar;
  }
  if (_keys.hasMatch(s) || _hasKorean(s, _keysKorean)) return StemRole.keys;
  return StemRole.other;
}

/// 나눈 곡(드럼·베이스·그 외·보컬·기타·피아노)이나 멀티트랙 트랙 하나의 역할.
StemRole roleOf(Stem s) {
  if (!s.isTrack) {
    return switch (s.name) {
      'vocals' => StemRole.vocals,
      'drums' => StemRole.drums,
      'bass' => StemRole.bass,
      'guitar' => StemRole.guitar,
      'piano' => StemRole.keys,
      _ => StemRole.other,
    };
  }
  return roleOfLabel(s.label);
}

class _Spec {
  const _Spec(this.on, this.off);
  final Map<StemRole, double> on;
  final Set<StemRole> off;
}

// 미디엄: 드럼·기타를 낮춘 중간 반주. 4트랙 곡은 기타가 ‘그 외’에 들어 있어 ‘그 외’도 조금 낮춘다.
const _specs = <WorshipPreset, _Spec>{
  WorshipPreset.fullBand: _Spec(
    {
      StemRole.drums: 1.0,
      StemRole.bass: 1.0,
      StemRole.guitar: 1.0,
      StemRole.keys: 1.0,
      StemRole.other: 1.0,
    },
    {StemRole.vocals},
  ),
  WorshipPreset.medium: _Spec(
    {
      StemRole.drums: 0.7,
      StemRole.bass: 1.0,
      StemRole.guitar: 0.65,
      StemRole.keys: 1.0,
      StemRole.other: 0.85,
    },
    {StemRole.vocals},
  ),
  WorshipPreset.keysGuitar: _Spec(
    {StemRole.keys: 1.0, StemRole.guitar: 1.0, StemRole.other: 1.0},
    {StemRole.vocals, StemRole.drums, StemRole.bass},
  ),
  WorshipPreset.keysOnly: _Spec(
    {StemRole.keys: 1.0},
    {
      StemRole.vocals,
      StemRole.drums,
      StemRole.bass,
      StemRole.guitar,
      StemRole.other,
    },
  ),
};

/// 이 곡에서 그 프리셋을 쓸 수 있으면 계획을, 소리를 낼 트랙이 하나도 없으면 null을 돌려준다.
///
/// 클릭·가이드 트랙은 언제나 [PresetTarget.untouched]다: 프리셋은 이들을 켜지도 끄지도 않는다.
PresetPlan? buildPresetPlan(WorshipPreset preset, List<Stem> stems) {
  final spec = _specs[preset]!;
  final targets = <Stem, PresetTarget>{};
  for (final s in stems) {
    final role = roleOf(s);
    if (role == StemRole.cue) {
      targets[s] = const PresetTarget.untouched();
    } else if (spec.on.containsKey(role)) {
      targets[s] = PresetTarget.on(spec.on[role]!);
    } else {
      targets[s] = const PresetTarget.off();
    }
  }
  final plan = PresetPlan(preset, targets);
  return plan.hasAudible ? plan : null;
}

/// 프리셋 [plan]을 지금 믹스([muted]·[solo]·[volume])에 적용한다. 화면이 하는 일과 같다.
///
/// 솔로는 모두 풀리지만, 클릭·가이드(목표가 [PresetTarget.untouched]인 트랙)는 프리셋을
/// 누르기 전의 실제 들림 상태를 그대로 지킨다. `_state`가 솔로 유무에 따라 달라지므로
/// 목표를 건너뛰기만 하면 안 된다:
///   - 솔로 밖에 있던 클릭·가이드는 솔로 때문에 묵음이었는데, 솔로를 풀면 소리가 나 버린다.
///   - 솔로에 있고 음소거도 되어 있던 클릭·가이드는 솔로 덕에 들렸는데, 솔로를 풀면 꺼져 버린다.
/// 그래서 솔로를 풀기 전에 각 클릭·가이드의 들림 여부를 기억해 두고, 푼 뒤 [muted]를 그것에 맞춘다.
void applyPresetPlan(
  PresetPlan plan, {
  required Set<Stem> muted,
  required Set<Stem> solo,
  required Map<Stem, double> volume,
}) {
  // 믹서의 _state와 같은 규칙: 솔로가 있으면 솔로에 든 것만 들린다(음소거여도).
  bool audible(Stem s) =>
      solo.isNotEmpty ? solo.contains(s) : !muted.contains(s);
  final cueAudible = <Stem, bool>{
    for (final e in plan.targets.entries)
      if (e.value.audible == null) e.key: audible(e.key),
  };
  solo.clear();
  for (final e in plan.targets.entries) {
    final t = e.value;
    if (t.audible == null) continue; // 클릭·가이드: 목표 없음
    if (t.audible!) {
      muted.remove(e.key);
      volume[e.key] = t.gain ?? 1;
    } else {
      muted.add(e.key);
    }
  }
  for (final e in cueAudible.entries) {
    if (e.value) {
      muted.remove(e.key);
    } else {
      muted.add(e.key);
    }
  }
}

/// 지금 믹스가 이 프리셋을 그대로 따르고 있는가(버튼 강조용).
///
/// 솔로가 걸려 있으면 거짓이고, 클릭·가이드 트랙의 상태는 보지 않는다.
bool isPresetActive(
  PresetPlan plan, {
  required Set<Stem> muted,
  required Map<Stem, double> volume,
  required Set<Stem> solo,
}) {
  if (solo.isNotEmpty) return false;
  for (final e in plan.targets.entries) {
    final t = e.value;
    if (t.audible == null) continue;
    if (t.audible!) {
      if (muted.contains(e.key)) return false;
      final g = volume[e.key] ?? 1.0;
      if ((g - (t.gain ?? 1.0)).abs() > 0.001) return false;
    } else if (!muted.contains(e.key)) {
      return false;
    }
  }
  return true;
}
