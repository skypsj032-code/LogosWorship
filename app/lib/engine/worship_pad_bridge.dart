// 12키 워십 패드의 네이티브 브리지 — engine/include/openstems/openstems_c.h 의
// os_player_*_pad_* 를 dart:ffi 로 부른다.
//
// 패드 심볼은 "선택"이다. 기본 빌드(OPENSTEMS_ENABLE_WORSHIP_PAD=OFF)는 같은 이름의 no-op
// 스텁을 내보내고, 이전 libopenstems.so에는 심볼 자체가 없을 수 있다. 그래서 하나씩 조용히
// 찾아 보고 없으면 null(=부르지 않음)로 둔다. 어떤 빌드에서도 앱은 죽지 않고, 소리만 나지
// 않는다.
import 'dart:ffi';

import 'openstems_ffi.dart';
import 'worship_pad.dart';

/// os_player_*_pad_* 심볼 묶음. 이 라이브러리에 없는 심볼은 null이다.
class PadSymbols {
  const PadSymbols({
    this.available,
    this.setEnabled,
    this.setKey,
    this.setTone,
    this.setMotion,
    this.setVolume,
    this.setKeepOnStop,
    this.setFadeSec,
    this.setCrossfadeSec,
    this.transportPlay,
    this.transportStop,
  });

  /// [lib]에서 패드 심볼을 하나씩 찾는다. 없으면 그 항목만 null(부르지 않음).
  factory PadSymbols.lookup(DynamicLibrary lib) {
    T? look<T>(String name, T Function(DynamicLibrary, String) resolve) {
      try {
        return resolve(lib, name);
      } on ArgumentError {
        return null; // 이 라이브러리에는 없는 심볼
      }
    }

    return PadSymbols(
      available: look(
        'os_player_pad_available',
        (l, n) =>
            l.lookupFunction<
              Int32 Function(Pointer<OsPlayer>),
              int Function(Pointer<OsPlayer>)
            >(n, isLeaf: true),
      ),
      setEnabled: look(
        'os_player_set_pad_enabled',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Int32),
              void Function(Pointer<OsPlayer>, int)
            >(n, isLeaf: true),
      ),
      setKey: look(
        'os_player_set_pad_key',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Int32),
              void Function(Pointer<OsPlayer>, int)
            >(n, isLeaf: true),
      ),
      setTone: look(
        'os_player_set_pad_tone',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Float),
              void Function(Pointer<OsPlayer>, double)
            >(n, isLeaf: true),
      ),
      setMotion: look(
        'os_player_set_pad_motion',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Float),
              void Function(Pointer<OsPlayer>, double)
            >(n, isLeaf: true),
      ),
      setVolume: look(
        'os_player_set_pad_volume',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Float),
              void Function(Pointer<OsPlayer>, double)
            >(n, isLeaf: true),
      ),
      setKeepOnStop: look(
        'os_player_set_pad_keep_on_stop',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Int32),
              void Function(Pointer<OsPlayer>, int)
            >(n, isLeaf: true),
      ),
      setFadeSec: look(
        'os_player_set_pad_fade_sec',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Float),
              void Function(Pointer<OsPlayer>, double)
            >(n, isLeaf: true),
      ),
      setCrossfadeSec: look(
        'os_player_set_pad_crossfade_sec',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>, Float),
              void Function(Pointer<OsPlayer>, double)
            >(n, isLeaf: true),
      ),
      transportPlay: look(
        'os_player_pad_transport_play',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>),
              void Function(Pointer<OsPlayer>)
            >(n, isLeaf: true),
      ),
      transportStop: look(
        'os_player_pad_transport_stop',
        (l, n) =>
            l.lookupFunction<
              Void Function(Pointer<OsPlayer>),
              void Function(Pointer<OsPlayer>)
            >(n, isLeaf: true),
      ),
    );
  }

  /// 심볼이 하나도 없는 라이브러리(패드 없는 빌드).
  static const none = PadSymbols();

  final int Function(Pointer<OsPlayer>)? available;
  final void Function(Pointer<OsPlayer>, int)? setEnabled;
  final void Function(Pointer<OsPlayer>, int)? setKey;
  final void Function(Pointer<OsPlayer>, double)? setTone;
  final void Function(Pointer<OsPlayer>, double)? setMotion;
  final void Function(Pointer<OsPlayer>, double)? setVolume;
  final void Function(Pointer<OsPlayer>, int)? setKeepOnStop;
  final void Function(Pointer<OsPlayer>, double)? setFadeSec;
  final void Function(Pointer<OsPlayer>, double)? setCrossfadeSec;
  final void Function(Pointer<OsPlayer>)? transportPlay;
  final void Function(Pointer<OsPlayer>)? transportStop;
}

/// 워십 패드 제어 브리지. [WorshipPadState]의 설정을 네이티브에 밀어 넣고 재생/정지를 알린다.
/// 심볼이 없는 빌드(기본 OFF)에서는 모든 호출이 조용히 no-op이 된다.
class WorshipPadBridge {
  const WorshipPadBridge(this._s, this._player);

  final PadSymbols _s;
  final Pointer<OsPlayer> _player;

  /// 이 libopenstems.so에 패드 엔진이 들어 있고 열려 있는가.
  /// 심볼이 없거나 OFF 빌드(스텁이 0을 돌려줌)면 false.
  bool get available => _s.available != null && _s.available!(_player) != 0;

  void setEnabled(bool on) => _s.setEnabled?.call(_player, on ? 1 : 0);
  void setKey(PadKey key) => _s.setKey?.call(_player, key.semitone);
  void setTone(double tone) => _s.setTone?.call(_player, _unit(tone));
  void setMotion(double motion) => _s.setMotion?.call(_player, _unit(motion));
  void setVolume(double volume) => _s.setVolume?.call(_player, _unit(volume));
  void setKeepOnStop(bool keep) =>
      _s.setKeepOnStop?.call(_player, keep ? 1 : 0);
  void setFadeSec(double sec) => _s.setFadeSec?.call(_player, _range(sec, 30));
  void setCrossfadeSec(double sec) =>
      _s.setCrossfadeSec?.call(_player, _range(sec, 15));

  /// 곡이 시작될 때(엔진도 Mixer.play()에서 같은 이벤트를 스스로 낸다 — 겹쳐도 무해).
  void transportPlay() => _s.transportPlay?.call(_player);

  /// 곡이 멈출 때(일시정지·곡 끝·멘트). Keep Pad면 엔진이 유지한다.
  void transportStop() => _s.transportStop?.call(_player);

  /// 설정 전체를 한 번에 밀어 넣는다(화면을 열 때 처음 한 번).
  void applyAll(WorshipPadState s) {
    setKey(s.key);
    setTone(s.tone);
    setMotion(s.motion);
    setVolume(s.volume);
    setKeepOnStop(s.keepOnStop);
    setFadeSec(s.fadeOutSec);
    setCrossfadeSec(s.crossfadeSec);
    setEnabled(s.enabled);
  }

  static double _unit(double v) => v.isNaN ? 0.0 : v.clamp(0.0, 1.0).toDouble();

  static double _range(double v, double max) =>
      v.isNaN ? 0.0 : v.clamp(0.0, max).toDouble();
}

/// [prev] → [next]에서 **바뀐 설정만** 브리지로 보낸다. 믹서 화면의 패드 상태 변경
/// (켜기/끄기, 12키, Tone/Motion/Volume, Keep Pad, 페이드 시간)마다 부른다.
void pushPadChanges(
  WorshipPadBridge bridge,
  WorshipPadState prev,
  WorshipPadState next,
) {
  if (next.enabled != prev.enabled) bridge.setEnabled(next.enabled);
  if (next.key != prev.key) bridge.setKey(next.key);
  if (next.tone != prev.tone) bridge.setTone(next.tone);
  if (next.motion != prev.motion) bridge.setMotion(next.motion);
  if (next.volume != prev.volume) bridge.setVolume(next.volume);
  if (next.keepOnStop != prev.keepOnStop) bridge.setKeepOnStop(next.keepOnStop);
  if (next.fadeOutSec != prev.fadeOutSec) bridge.setFadeSec(next.fadeOutSec);
  if (next.crossfadeSec != prev.crossfadeSec) {
    bridge.setCrossfadeSec(next.crossfadeSec);
  }
}
