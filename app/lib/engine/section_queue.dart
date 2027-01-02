// 3단계 — 마디 경계 섹션 점프·루프 예약(SectionQueue)의 순수 상태 모델.
//
// sections.json(SectionBook)의 마커와 beats.json(BeatGrid)의 마디·박자로:
//  - 지금 재생 위치의 NOW 섹션, 다음 NEXT 섹션, 다음 마디 경계(1박)까지 남은 시간·박자를 계산하고,
//  - 섹션 점프를 누르면 즉시 튀지 않고 **다음 마디 첫 박(다운비트)**에 실행되도록 예약하며
//    (다시 누르면 취소, 일시정지·곡 끝·트랙 변경 시 자동 해제),
//  - 현재 섹션 반복(루프)의 시작·끝 시각을 계산한다(1마디 섹션도 한 마디 그대로 반복).
//
// 이 파일은 재생자(플레이어)를 직접 부르지 않는다. 화면(_MixerScreenState)이 33 ms 마다
// [tick]을 불러 돌려받은 [SectionAction]을 기존 엔진 API(os_player_seek / os_player_set_loop)로
// 실행한다. 네이티브 경계는 docs/SECTION_JUMP_STAGE.md 참고.
import 'dart:math' as math;

import 'beats.dart';
import 'section_markers.dart';

/// 섹션 점프·루프를 실행할 때 화면이 엔진에 하라는 일.
enum SectionActionKind {
  /// 대상 섹션의 시작 시각으로 이동([SectionAction.seekToSec]).
  jump,

  /// 엔진 루프(os_player_set_loop)를 [loopStartSec]~[loopEndSec]으로 건다.
  /// [seekToSec]가 있으면 건 뒤 그 시각으로 이동한다(이미 루프 범위를 지나쳤을 때).
  setLoop,

  /// 엔진 루프를 끈다(os_player_set_loop(0, 0)).
  clearLoop,
}

/// [SectionQueue.tick]이 돌려준 일 하나.
class SectionAction {
  const SectionAction(
    this.kind, {
    this.markerId,
    this.seekToSec,
    this.loopStartSec,
    this.loopEndSec,
    this.atBoundarySec,
  });

  final SectionActionKind kind;

  /// 대상 섹션 마커의 id.
  final String? markerId;

  /// 이동할 시각(곡 시간, 초). jump, 그리고 범위를 지나쳐 루프를 켠 setLoop에 있다.
  final double? seekToSec;

  /// 루프 시작·끝(곡 시간, 초). setLoop에 있다.
  final double? loopStartSec;
  final double? loopEndSec;

  /// 점프를 실행하는 마디 경계 시각(곡 시간, 초). 박자 그리드가 없으면 null(즉시 점프).
  final double? atBoundarySec;

  @override
  String toString() =>
      'SectionAction($kind, marker: $markerId, seek: $seekToSec, '
      'loop: $loopStartSec–$loopEndSec, at: $atBoundarySec)';
}

/// 반복할 섹션의 구간(곡 시간, 초).
class SectionRange {
  const SectionRange(this.startSec, this.endSec);

  final double startSec;
  final double endSec;

  double get lengthSec => endSec - startSec;

  @override
  bool operator ==(Object other) =>
      other is SectionRange &&
      other.startSec == startSec &&
      other.endSec == endSec;

  @override
  int get hashCode => Object.hash(startSec, endSec);

  @override
  String toString() => 'SectionRange($startSec–$endSec)';
}

/// 점프·루프 설정값 — 등전력 크로스페이드 의도(docs/SECTION_JUMP_STAGE.md).
abstract final class SectionJumpConfig {
  /// 점프 순간 의도하는 등전력 크로스페이드 길이(밀리초). 블루프린트 6.3의 30~80 ms.
  ///
  /// 현재 Dart 경로는 기존 엔진 seek(약 10 ms 다운/업 램프)를 쓰므로 이 값은 아직 소리에
  /// 반영되지 않는다. 네이티브 `request_section`이 생기면 이 값을 그대로 넘긴다.
  static const int defaultCrossfadeMs = 50;
  static const int minCrossfadeMs = 30;
  static const int maxCrossfadeMs = 80;

  /// 마디 경계를 넘긴 것으로 보는 허용 오차(초). 44.1 kHz·512프레임 블록이 약 11.6 ms라
  /// 경계 직전에 읽힌 위치도 놓치지 않도록 한 블록 남짓을 둔다.
  static const double boundaryEpsilonSec = 0.015;

  /// 곡 끝으로 보는 여유(초) — 곡이 끝나면 대기 중인 예약·루프를 푼다.
  static const double endEpsilonSec = 0.05;
}

/// 다음 마디 경계 하나.
class BarBoundary {
  const BarBoundary(this.sec, this.barNumber);

  /// 그 마디 첫 박의 시각(곡 시간, 초).
  final double sec;

  /// 그 마디 번호(1부터).
  final int barNumber;

  @override
  String toString() => 'BarBoundary(bar $barNumber @ ${sec}s)';
}

/// [posSec] 뒤에 오는 가장 가까운 마디 첫 박(다운비트) 경계. 마디가 없거나 마지막 마디면 null.
BarBoundary? nextBarBoundary(BeatGrid grid, double posSec) {
  final bars = grid.bars;
  for (var i = 0; i < bars.length; i++) {
    if (bars[i].start > posSec + 1e-6) {
      return BarBoundary(bars[i].start, i + 1);
    }
  }
  return null;
}

/// 3단계 스케줄러: NOW/NEXT·마디 경계·예약 점프·섹션 루프의 순수 상태.
///
/// 사용 순서: [setBook]으로 마커 책(과 박자 그리드)을 넣고, 화면이 주기적으로 [tick]을 불러
/// 돌려받은 [SectionAction]을 실행한다. [setGrid]·마커 편집 뒤에도 다음 [tick]이 필요한
/// 변경(루프 범위 갱신 등)을 돌려준다.
class SectionQueue {
  SectionQueue({
    int crossfadeMs = SectionJumpConfig.defaultCrossfadeMs,
    this.boundaryEpsilonSec = SectionJumpConfig.boundaryEpsilonSec,
    this.endEpsilonSec = SectionJumpConfig.endEpsilonSec,
  }) : crossfadeMs = crossfadeMs.clamp(
         SectionJumpConfig.minCrossfadeMs,
         SectionJumpConfig.maxCrossfadeMs,
       );

  /// 점프 순간 의도하는 등전력 크로스페이드(밀리초, 30~80으로 제한).
  final int crossfadeMs;

  /// 마디 경계를 넘긴 것으로 보는 허용 오차(초).
  final double boundaryEpsilonSec;

  /// 곡 끝으로 보는 여유(초).
  final double endEpsilonSec;

  SectionBook _book = SectionBook();
  BeatGrid? _grid;
  String? _pendingId;
  int? _pendingBar; // 예약 점프가 기다리는 마디 번호(1부터, 박자 그리드가 있을 때)
  String? _loopId;
  double _posSec = 0;

  // 엔진에 이미 넘긴 루프(중복 setLoop·불필요한 clearLoop를 막는다).
  String? _loopSentId;
  double? _loopSentStart;
  double? _loopSentEnd;

  SectionBook get book => _book;
  BeatGrid? get grid => _grid;

  /// 다음 마디 경계에 실행되도록 예약된 대상 마커 id.
  String? get pendingId => _pendingId;

  /// 지금 반복 중인 섹션 마커 id.
  String? get loopId => _loopId;

  bool get hasPending => _pendingId != null;
  bool get hasLoop => _loopId != null;

  /// 예약 점프가 기다리는 마디 번호(1부터). 박자 그리드가 없으면 null.
  int? get pendingBar => _pendingBar;

  /// 마커 책(과 있으면 박자 그리드)을 바꾼다. 마커가 사라진 예약·루프는 다음 [tick]에서 풀린다.
  void setBook(SectionBook book, {BeatGrid? grid}) {
    _book = book;
    if (grid != null) _grid = grid;
  }

  /// 박자 그리드를 바꾸거나 지운다(«Marca el 1» 보정, 박자 다시 검출).
  void setGrid(BeatGrid? grid) {
    _grid = grid;
  }

  /// [index]번째 마커로의 점프를 예약한다. 같은 마커를 다시 누르면 예약을 취소한다.
  ///
  /// 반환값은 예약됐는지 여부(true = 새로 예약, false = 취소 또는 잘못된 번호).
  /// 점프를 예약하면 반복 중이던 섹션 루프는 풀린다(루프 속에서 경계를 다투지 않게).
  bool armJump(int index) {
    final markers = _book.markers;
    if (index < 0 || index >= markers.length) return false;
    final id = markers[index].id;
    if (_pendingId == id) {
      _pendingId = null;
      _pendingBar = null;
      return false;
    }
    _pendingId = id;
    // 예약 시점의 위치에서 '다음 마디 경계'를 잡아 둔다. 그 뒤 위치가 옮겨져도
    // (수동 탐색·루프 재진입) 이 마디 경계에 맞춰 실행된다.
    final grid = _grid;
    _pendingBar = grid != null && grid.bars.isNotEmpty
        ? nextBarBoundary(grid, _posSec)?.barNumber
        : null;
    _loopId = null;
    return true;
  }

  /// 예약된 점프를 취소한다. 취소할 예약이 없으면 false.
  bool cancelJump() {
    if (_pendingId == null) return false;
    _pendingId = null;
    _pendingBar = null;
    return true;
  }

  /// 지금 재생 위치([tick]이 마지막으로 받은 위치)의 섹션으로 반복을 켜거나 끈다.
  ///
  /// 반환값은 루프가 켜졌는지 여부. 첫 마커 전이면 반복할 섹션이 없어 아무것도 하지 않는다.
  /// 루프를 켜면 대기 중인 점프 예약은 풀린다.
  bool toggleLoop() {
    if (_loopId != null) {
      _loopId = null;
      return false;
    }
    final now = _book.playingIndex(_posSec);
    if (now < 0) return false;
    _loopId = _book.markers[now].id;
    _pendingId = null;
    _pendingBar = null;
    return true;
  }

  /// 섹션 루프를 끈다(다음 [tick]이 엔진 루프를 해제한다).
  void clearLoop() {
    _loopId = null;
  }

  /// 대기 중인 점프 예약을 푼다(일시정지·트랙 변경 등).
  void clearPending() {
    _pendingId = null;
    _pendingBar = null;
  }

  /// 트랙을 바꾸거나 화면을 닫을 때: 예약·루프와 엔진에 넘긴 기록을 모두 비운다.
  void reset() {
    _pendingId = null;
    _pendingBar = null;
    _loopId = null;
    _loopSentId = null;
    _loopSentStart = null;
    _loopSentEnd = null;
    _book = SectionBook();
    _grid = null;
    _posSec = 0;
  }

  /// 위치·재생 상태를 받아 지금 해야 할 일을 돌려준다.
  ///
  /// - 일시정지 상태가 되면 대기 중인 예약을 푼다.
  /// - 예약이 있고 재생 중이면 다음 마디 경계(박자 그리드가 없으면 즉시)에 대상 시작으로
  ///   이동([SectionActionKind.jump])하고 예약을 푼다.
  /// - 루프가 바뀌거나 범위가 달라지면 [SectionActionKind.setLoop], 꺼지면
  ///   [SectionActionKind.clearLoop]를 돌려준다.
  List<SectionAction> tick({
    required double posSec,
    required bool playing,
    required double durationSec,
  }) {
    _posSec = posSec;
    final actions = <SectionAction>[];
    final markers = _book.markers;

    // ── 예약 점프 ──────────────────────────────────────────────
    if (_pendingId != null) {
      final target = _indexOf(_pendingId!);
      if (target < 0) {
        _pendingId = null; // 마커가 사라졌다
        _pendingBar = null;
      } else if (!playing) {
        _pendingId = null; // 일시정지: 대기 중인 예약 자동 해제
        _pendingBar = null;
      } else if (durationSec > 0 && posSec >= durationSec - endEpsilonSec) {
        _pendingId = null; // 곡 끝: 예약 자동 해제
        _pendingBar = null;
      } else {
        final m = markers[target];
        final grid = _grid;
        final bars = grid?.bars ?? const <Bar>[];
        if (grid == null || bars.isEmpty) {
          // 박자 그리드가 없다(수동 시각 마커): 다음 마디를 기다릴 수 없어 바로 이동.
          actions.add(
            SectionAction(
              SectionActionKind.jump,
              markerId: m.id,
              seekToSec: _startOf(target),
            ),
          );
          _pendingId = null;
          _pendingBar = null;
          _loopId = null;
        } else {
          final pb = _pendingBar ?? nextBarBoundary(grid, posSec)?.barNumber;
          final boundarySec = pb != null && pb >= 1 && pb <= bars.length
              ? bars[pb - 1].start
              : null;
          if (boundarySec == null) {
            // 마지막 마디를 이미 지났다: 기다릴 경계가 없으니 바로 이동.
            actions.add(
              SectionAction(
                SectionActionKind.jump,
                markerId: m.id,
                seekToSec: _startOf(target),
              ),
            );
            _pendingId = null;
            _pendingBar = null;
            _loopId = null;
          } else if (posSec >= boundarySec - boundaryEpsilonSec) {
            actions.add(
              SectionAction(
                SectionActionKind.jump,
                markerId: m.id,
                seekToSec: _startOf(target),
                atBoundarySec: boundarySec,
              ),
            );
            _pendingId = null;
            _pendingBar = null;
            _loopId = null;
          }
        }
      }
    }

    // ── 섹션 루프 ──────────────────────────────────────────────
    if (_loopId != null) {
      final li = _indexOf(_loopId!);
      final range = li < 0 ? null : rangeForIndex(li, durationSec: durationSec);
      final ended =
          !playing && durationSec > 0 && posSec >= durationSec - endEpsilonSec;
      if (range == null || ended) {
        _queueLoopClear(actions);
        _loopId = null;
      } else {
        final same =
            _loopSentId == _loopId &&
            _loopSentStart == range.startSec &&
            _loopSentEnd == range.endSec;
        if (!same) {
          double? seekTo;
          if (posSec >= range.endSec - 1e-6) seekTo = range.startSec;
          actions.add(
            SectionAction(
              SectionActionKind.setLoop,
              markerId: _loopId,
              loopStartSec: range.startSec,
              loopEndSec: range.endSec,
              seekToSec: seekTo,
            ),
          );
          _loopSentId = _loopId;
          _loopSentStart = range.startSec;
          _loopSentEnd = range.endSec;
        }
      }
    } else {
      _queueLoopClear(actions);
    }
    return actions;
  }

  void _queueLoopClear(List<SectionAction> actions) {
    if (_loopSentId != null) {
      actions.add(const SectionAction(SectionActionKind.clearLoop));
      _loopSentId = null;
      _loopSentStart = null;
      _loopSentEnd = null;
    }
  }

  int _indexOf(String id) {
    final markers = _book.markers;
    for (var i = 0; i < markers.length; i++) {
      if (markers[i].id == id) return i;
    }
    return -1;
  }

  /// [i]번째 마커의 시작 시각(곡 시간, 초). 마디가 있으면 그 마디 첫 박.
  double _startOf(int i) {
    final m = _book.markers[i];
    final grid = _grid;
    final bars = grid?.bars ?? const <Bar>[];
    final sb = m.startBar;
    if (sb != null && sb >= 1 && sb <= bars.length) return bars[sb - 1].start;
    return m.startSec;
  }

  /// [i]번째 섹션을 반복할 구간. 끝은 다음 섹션 시작(마지막 섹션이면 곡 끝)이다.
  ///
  /// 마디 번호가 있는 1마디 섹션은 [start, 다음 마디 첫 박]이 되어 그 한 마디를 그대로 돈다.
  SectionRange? rangeForIndex(int i, {required double durationSec}) {
    final markers = _book.markers;
    if (i < 0 || i >= markers.length) return null;
    final m = markers[i];
    final grid = _grid;
    final bars = grid?.bars ?? const <Bar>[];
    final start = _startOf(i);
    double? end;
    final eb = m.endBar;
    final sb = m.startBar;
    if (eb != null && eb >= 1 && bars.isNotEmpty) {
      if (eb < bars.length) {
        end = bars[eb].start;
      } else {
        // 마지막 마디까지: 곡 길이(또는 마지막 마디 끝)에서 자른다.
        final lastEnd = bars.last.end;
        final gLen = grid!.length;
        end = durationSec > 0 ? durationSec : (gLen > 0 ? gLen : lastEnd);
        if (end <= start) end = gLen > start ? gLen : lastEnd;
      }
    } else if (sb != null && sb >= 1 && sb <= bars.length) {
      // endBar가 없는 1마디 마커: 다음 마디 첫 박까지.
      end = sb < bars.length
          ? bars[sb].start
          : (durationSec > 0 ? durationSec : bars[sb - 1].end);
    }
    if (end == null) {
      // 마디가 없는(시각 그대로 찍은) 마커: 다음 마커 시작 또는 곡 끝까지.
      if (i + 1 < markers.length) {
        end = _startOf(i + 1);
      } else if (durationSec > 0) {
        end = durationSec;
      }
    }
    if (end == null || end <= start + 0.02) return null;
    return SectionRange(start, end);
  }

  /// 지금 화면에 보여 줄 NOW/NEXT·마디·박자 계산 결과.
  SectionSnapshot snapshot({
    required double posSec,
    required bool playing,
    required double durationSec,
  }) {
    final markers = _book.markers;
    final nowIndex = _book.playingIndex(posSec);
    final nextIndex = nowIndex + 1 < markers.length ? nowIndex + 1 : -1;
    final pendingIndex = _pendingId == null ? null : _indexOf(_pendingId!);
    final loopIndex = _loopId == null ? null : _indexOf(_loopId!);
    final grid = _grid;
    final bars = grid?.bars ?? const <Bar>[];

    int? currentBar;
    int? totalBars;
    int? barsLeftInNow;
    int? barsToNext;
    int? pendingBar;
    double? toBoundarySec;
    double? toBoundaryBeats;
    int? beatInBar;
    int? beatsInBar;
    final quantized = grid != null && bars.isNotEmpty;

    if (quantized) {
      totalBars = bars.length;
      final bi = grid.barAt(posSec);
      if (bi >= 0) {
        currentBar = bi + 1;
        beatsInBar = bars[bi].beats > 0 ? bars[bi].beats : grid.meter;
        final b = grid.beatInBar(posSec);
        if (b >= 0) beatInBar = b + 1;
        final nb = nextBarBoundary(grid, posSec);
        if (nb != null) {
          toBoundarySec = math.max(0.0, nb.sec - posSec);
          toBoundaryBeats = _beatsUntil(grid, posSec, nb.sec);
        }
      } else if (posSec < bars.first.start) {
        // 첫 마디 전(픽업): 다음 경계는 첫 마디 첫 박.
        toBoundarySec = math.max(0.0, bars.first.start - posSec);
      }

      if (nowIndex >= 0 && currentBar != null) {
        final eb = markers[nowIndex].endBar;
        if (eb != null && eb >= currentBar) {
          barsLeftInNow = eb - currentBar + 1;
        }
      }
      final shownNext = pendingIndex ?? nextIndex;
      if (shownNext >= 0 && currentBar != null) {
        if (pendingIndex != null) {
          barsToNext = 1; // 다음 마디 경계 하나만 더 가면 실행된다
        } else {
          final sb = markers[shownNext].startBar;
          if (sb != null) barsToNext = math.max(0, sb - currentBar);
        }
      }
      if (pendingIndex != null) {
        final pb = _pendingBar;
        pendingBar = pb != null && pb >= 1 && pb <= bars.length
            ? pb
            : nextBarBoundary(grid, posSec)?.barNumber;
      }
    }

    return SectionSnapshot(
      markers: markers,
      nowIndex: nowIndex,
      nextIndex: nextIndex,
      pendingIndex: pendingIndex,
      loopIndex: loopIndex,
      playing: playing,
      quantized: quantized,
      currentBar: currentBar,
      totalBars: totalBars,
      nowEndBar: nowIndex >= 0 ? markers[nowIndex].endBar : null,
      barsLeftInNow: barsLeftInNow,
      barsToNext: barsToNext,
      pendingBar: pendingBar,
      toBoundarySec: toBoundarySec,
      toBoundaryBeats: toBoundaryBeats,
      beatInBar: beatInBar,
      beatsInBar: beatsInBar,
      crossfadeMs: crossfadeMs,
    );
  }

  /// [boundarySec]까지 남은 박 수(소수 포함). 경계는 다운비트라 그 박의 시작이다.
  static double? _beatsUntil(BeatGrid grid, double posSec, double boundarySec) {
    final beats = grid.beats;
    if (beats.isEmpty) return null;
    final i = grid.beatIndexAt(posSec);
    // 지금 박의 길이(다음 박과의 간격). 마지막 박이면 앞 박의 간격.
    double? period;
    if (i >= 0 && i + 1 < beats.length) {
      period = beats[i + 1] - beats[i];
    } else if (i > 0) {
      period = beats[i] - beats[i - 1];
    }
    if (period == null || period <= 1e-6) return null;
    return math.max(0.0, boundarySec - posSec) / period;
  }
}

/// NOW/NEXT Stage Mode와 라이브 화면이 함께 쓰는 스냅샷(불변).
class SectionSnapshot {
  const SectionSnapshot({
    required this.markers,
    required this.nowIndex,
    required this.nextIndex,
    required this.pendingIndex,
    required this.loopIndex,
    required this.playing,
    required this.quantized,
    required this.crossfadeMs,
    this.currentBar,
    this.totalBars,
    this.nowEndBar,
    this.barsLeftInNow,
    this.barsToNext,
    this.pendingBar,
    this.toBoundarySec,
    this.toBoundaryBeats,
    this.beatInBar,
    this.beatsInBar,
  });

  /// 이 스냅샷을 만든 마커 목록(섹션 순서 그대로).
  final List<SectionMarker> markers;

  /// 지금 재생 중인 섹션 차례(-1 = 첫 마커 전).
  final int nowIndex;

  /// 다음 섹션 차례(-1 = 없음, 마지막 섹션 뒤).
  final int nextIndex;

  /// 다음 마디 경계에 실행될 예약 점프 대상 차례(null = 예약 없음).
  final int? pendingIndex;

  /// 반복 중인 섹션 차례(null = 루프 없음).
  final int? loopIndex;

  final bool playing;

  /// 마디 그리드가 있어 경계 계산이 가능한가.
  final bool quantized;

  /// 지금 마디 번호(1부터, 모르면 null).
  final int? currentBar;

  /// 곡의 마지막 마디 번호.
  final int? totalBars;

  /// NOW 섹션의 끝 마디.
  final int? nowEndBar;

  /// NOW 섹션에 남은 마디 수(지금 마디 포함).
  final int? barsLeftInNow;

  /// NEXT(또는 예약 대상) 섹션까지 남은 마디 수. 예약이 있으면 1(다음 경계).
  final int? barsToNext;

  /// 예약 점프가 실행될 마디 번호(다음 마디).
  final int? pendingBar;

  /// 다음 마디 경계까지 남은 시간(곡 시간, 초).
  final double? toBoundarySec;

  /// 다음 마디 경계까지 남은 박 수(소수 포함).
  final double? toBoundaryBeats;

  /// 지금 마디에서 몇 번째 박인가(1부터).
  final int? beatInBar;

  /// 지금 마디의 박 수.
  final int? beatsInBar;

  /// 점프 시 의도하는 등전력 크로스페이드(밀리초).
  final int crossfadeMs;

  SectionMarker? markerAt(int? i) =>
      i == null || i < 0 || i >= markers.length ? null : markers[i];

  SectionMarker? get now => markerAt(nowIndex);
  SectionMarker? get next => markerAt(nextIndex);
  SectionMarker? get pending => markerAt(pendingIndex);
  SectionMarker? get looping => markerAt(loopIndex);

  bool get hasPending => pendingIndex != null;
  bool get hasLoop => loopIndex != null;

  /// NEXT 자리에 보여 줄 차례: 예약 점프가 있으면 그 대상, 없으면 다음 섹션.
  int get nextShownIndex => pendingIndex ?? nextIndex;
  SectionMarker? get nextShown => markerAt(nextShownIndex);

  @override
  bool operator ==(Object other) =>
      other is SectionSnapshot &&
      identical(other.markers, markers) &&
      other.nowIndex == nowIndex &&
      other.nextIndex == nextIndex &&
      other.pendingIndex == pendingIndex &&
      other.loopIndex == loopIndex &&
      other.playing == playing &&
      other.quantized == quantized &&
      other.crossfadeMs == crossfadeMs &&
      other.currentBar == currentBar &&
      other.totalBars == totalBars &&
      other.nowEndBar == nowEndBar &&
      other.barsLeftInNow == barsLeftInNow &&
      other.barsToNext == barsToNext &&
      other.pendingBar == pendingBar &&
      other.toBoundarySec == toBoundarySec &&
      other.toBoundaryBeats == toBoundaryBeats &&
      other.beatInBar == beatInBar &&
      other.beatsInBar == beatsInBar;

  @override
  int get hashCode => Object.hashAll([
    identityHashCode(markers),
    nowIndex,
    nextIndex,
    pendingIndex,
    loopIndex,
    playing,
    quantized,
    crossfadeMs,
    currentBar,
    totalBars,
    nowEndBar,
    barsLeftInNow,
    barsToNext,
    pendingBar,
    toBoundarySec,
    toBoundaryBeats,
    beatInBar,
    beatsInBar,
  ]);

  @override
  String toString() =>
      'SectionSnapshot(now: $nowIndex, next: $nextIndex, pending: $pendingIndex, '
      'loop: $loopIndex, bar: $currentBar/$totalBars, left: $barsLeftInNow, '
      'toNext: $barsToNext, toBoundary: $toBoundarySec)';
}
