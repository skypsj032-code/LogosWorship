// 3단계 순수 모델 테스트: 마디 경계 계산, 예약 점프, 예약 취소·자동 해제, 섹션 루프(1마디 포함).
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/engine/section_queue.dart';

/// 120 BPM 4/4: 박 0.5초, 마디 2초, [bars]마디(길이 bars*2초).
BeatGrid _grid({int bars = 8}) {
  const beat = 0.5;
  final beats = [for (var i = 0; i < bars * 4; i++) i * beat];
  final downs = [for (var i = 0; i < bars * 4; i += 4) i * beat];
  return BeatGrid(beats, downs, 120, bars * 2.0);
}

/// 8마디 곡의 마커: 인(1마디) · 절(2~3마디) · 후렴(4~6마디) · 브릿지(7~8마디).
SectionBook _book(BeatGrid g) {
  var b = SectionBook();
  b = b.add(SectionType.intro, 0.02, grid: g).book; // 1마디 (0~2초)
  b = b.add(SectionType.verse, 2.1, grid: g).book; // 2마디 시작 (2초)
  b = b.add(SectionType.chorus, 6.1, grid: g).book; // 4마디 시작 (6초)
  b = b.add(SectionType.bridge, 12.1, grid: g).book; // 7마디 시작 (12초)
  return b;
}

SectionQueue _queue(SectionBook book, BeatGrid g) =>
    SectionQueue()..setBook(book, grid: g);

void main() {
  group('NOW / NEXT 와 마디·박자 계산', () {
    test('지금 섹션, 다음 섹션, 남은 마디, 다음 마디 경계까지 남은 시간·박자를 계산한다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      // 3.25초: 2마디(2~4초) 안, 3번째 박(3.0초)이 지나고 3.25초 지점.
      final s = q.snapshot(posSec: 3.25, playing: true, durationSec: 16);
      expect(s.nowIndex, 1);
      expect(s.now!.type, SectionType.verse);
      expect(s.nextIndex, 2);
      expect(s.next!.type, SectionType.chorus);
      expect(s.currentBar, 2);
      expect(s.totalBars, 8);
      expect(s.nowEndBar, 3);
      expect(s.barsLeftInNow, 2); // 2~3마디 중 2마디 남음
      expect(s.barsToNext, 2); // 후렴은 4마디 시작 → 2마디 뒤
      expect(s.toBoundarySec, closeTo(0.75, 1e-9)); // 다음 마디 경계 4.0초
      expect(s.toBoundaryBeats, closeTo(1.5, 1e-9)); // 0.75초 / 0.5초 박
      expect(s.beatInBar, 3);
      expect(s.beatsInBar, 4);
      expect(s.quantized, isTrue);
      expect(s.pendingIndex, isNull);
      expect(s.loopIndex, isNull);
      expect(s.crossfadeMs, SectionJumpConfig.defaultCrossfadeMs);
      expect(s.nextShownIndex, 2);
    });

    test('첫 마커 전에는 NOW가 없고(-1) NEXT가 첫 섹션이다', () {
      final g = _grid();
      var b = SectionBook();
      b = b.add(SectionType.verse, 2.1, grid: g).book;
      final q = _queue(b, g);
      final s = q.snapshot(posSec: 0.5, playing: true, durationSec: 16);
      expect(s.nowIndex, -1);
      expect(s.now, isNull);
      expect(s.nextIndex, 0);
      expect(s.currentBar, 1);
      expect(s.barsToNext, 1); // 첫 섹션은 2마디 시작
      expect(s.barsLeftInNow, isNull);
      expect(s.toBoundarySec, closeTo(1.5, 1e-9)); // 다음 경계 2.0초
      expect(s.toBoundaryBeats, closeTo(3.0, 1e-9));
    });

    test('마커가 없으면 NOW/NEXT 모두 없다', () {
      final g = _grid();
      final q = _queue(SectionBook(), g);
      final s = q.snapshot(posSec: 1.0, playing: false, durationSec: 16);
      expect(s.nowIndex, -1);
      expect(s.nextIndex, -1);
      expect(s.now, isNull);
      expect(s.nextShown, isNull);
      expect(s.currentBar, 1);
      expect(s.barsToNext, isNull);
    });

    test('마지막 섹션 뒤에는 NEXT가 없다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      final s = q.snapshot(posSec: 13.0, playing: true, durationSec: 16);
      expect(s.nowIndex, 3);
      expect(s.nextIndex, -1);
      expect(s.now!.type, SectionType.bridge);
      expect(s.barsLeftInNow, 2); // 7~8마디
      expect(s.currentBar, 7);
      expect(s.toBoundarySec, closeTo(1.0, 1e-9)); // 8마디 첫 박 14초
    });

    test('박자 그리드가 없으면 quantized가 거짓이고 경계 계산이 비어 있다', () {
      var b = SectionBook();
      b = b.add(SectionType.verse, 2.0).book;
      b = b.add(SectionType.chorus, 6.0).book;
      final q = SectionQueue()..setBook(b);
      final s = q.snapshot(posSec: 3.0, playing: true, durationSec: 16);
      expect(s.quantized, isFalse);
      expect(s.nowIndex, 0);
      expect(s.nextIndex, 1);
      expect(s.currentBar, isNull);
      expect(s.toBoundarySec, isNull);
      expect(s.toBoundaryBeats, isNull);
      expect(s.barsLeftInNow, isNull);
      expect(s.barsToNext, isNull);
    });
  });

  group('마디 경계 예약 점프', () {
    test('예약은 다음 마디 첫 박이 되기 전에는 실행되지 않는다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      expect(q.tick(posSec: 3.25, playing: true, durationSec: 16), isEmpty);

      expect(q.armJump(2), isTrue); // 후렴으로
      expect(q.hasPending, isTrue);
      expect(q.pendingId, 'chorus');

      // 3.5초(경계 4.0초 전): 아직 실행하지 않는다.
      expect(q.tick(posSec: 3.5, playing: true, durationSec: 16), isEmpty);
      expect(q.hasPending, isTrue);

      final s = q.snapshot(posSec: 3.5, playing: true, durationSec: 16);
      expect(s.pendingIndex, 2);
      expect(s.nextShownIndex, 2, reason: 'NEXT 자리에 예약 대상이 보인다');
      expect(s.nextShown!.type, SectionType.chorus);
      expect(s.pendingBar, 3); // 3마디 첫 박(4.0초)에 실행
      expect(s.barsToNext, 1);
    });

    test('다음 마디 경계에 대상 섹션 시작으로 이동하라는 점프를 돌려준다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.25, playing: true, durationSec: 16);
      q.armJump(2);
      expect(q.tick(posSec: 3.9, playing: true, durationSec: 16), isEmpty);

      final actions = q.tick(posSec: 4.0, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      final a = actions.single;
      expect(a.kind, SectionActionKind.jump);
      expect(a.markerId, 'chorus');
      expect(a.seekToSec, closeTo(6.0, 1e-9)); // 후렴 시작 = 4마디 첫 박
      expect(a.atBoundarySec, closeTo(4.0, 1e-9));
      expect(q.hasPending, isFalse);

      // 이미 지난 경계로 다시 실행되지 않는다.
      expect(q.tick(posSec: 6.05, playing: true, durationSec: 16), isEmpty);
    });

    test('같은 섹션을 다시 누르면 예약이 취소된다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.25, playing: true, durationSec: 16);
      expect(q.armJump(2), isTrue);
      expect(q.armJump(2), isFalse); // 두 번째 누름 = 취소
      expect(q.hasPending, isFalse);
      expect(q.tick(posSec: 4.0, playing: true, durationSec: 16), isEmpty);
    });

    test('다른 섹션을 누르면 예약 대상이 바뀐다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.25, playing: true, durationSec: 16);
      q.armJump(2);
      expect(q.armJump(3), isTrue);
      expect(q.pendingId, 'bridge');
      final actions = q.tick(posSec: 4.0, playing: true, durationSec: 16);
      expect(actions.single.atBoundarySec, closeTo(4.0, 1e-9));
      expect(actions.single.markerId, 'bridge');
      expect(actions.single.seekToSec, closeTo(12.0, 1e-9));
    });

    test('cancelJump()는 예약을 풀고, 예약이 없으면 거짓이다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      expect(q.cancelJump(), isFalse);
      q.armJump(3);
      expect(q.cancelJump(), isTrue);
      expect(q.cancelJump(), isFalse);
      expect(q.tick(posSec: 4.0, playing: true, durationSec: 16), isEmpty);
    });

    test('잘못된 번호는 무시한다', () {
      final q = _queue(_book(_grid()), _grid());
      expect(q.armJump(-1), isFalse);
      expect(q.armJump(99), isFalse);
      expect(q.hasPending, isFalse);
    });

    test('일시정지하면 대기 중인 예약이 자동으로 풀린다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.5, playing: true, durationSec: 16);
      q.armJump(2);
      expect(q.tick(posSec: 3.5, playing: true, durationSec: 16), isEmpty);
      expect(q.hasPending, isTrue);

      expect(q.tick(posSec: 3.5, playing: false, durationSec: 16), isEmpty);
      expect(q.hasPending, isFalse, reason: '일시정지로 예약 해제');

      // 다시 재생해 경계를 지나도 실행되지 않는다.
      expect(q.tick(posSec: 4.2, playing: true, durationSec: 16), isEmpty);
    });

    test('곡 끝에서는 예약이 실행되지 않고 풀린다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 15.0, playing: true, durationSec: 16);
      q.armJump(1);
      final actions = q.tick(posSec: 15.99, playing: true, durationSec: 16);
      expect(actions, isEmpty);
      expect(q.hasPending, isFalse);
    });

    test('예약 대상 마커가 사라지면 예약이 풀린다', () {
      final g = _grid();
      final book = _book(g);
      final q = _queue(book, g);
      q.tick(posSec: 3.25, playing: true, durationSec: 16);
      q.armJump(3); // bridge
      final less = book.remove(book.markers[3]);
      q.setBook(less, grid: g);
      expect(q.tick(posSec: 4.0, playing: true, durationSec: 16), isEmpty);
      expect(q.hasPending, isFalse);
    });

    test('박자 그리드가 없으면 다음 틱에 바로 이동한다(즉시 폴백)', () {
      var b = SectionBook();
      b = b.add(SectionType.verse, 2.0).book;
      b = b.add(SectionType.chorus, 6.0).book;
      final q = SectionQueue()..setBook(b);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.armJump(1);
      final actions = q.tick(posSec: 3.0, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      expect(actions.single.kind, SectionActionKind.jump);
      expect(actions.single.seekToSec, closeTo(6.0, 1e-9));
      expect(actions.single.atBoundarySec, isNull);
      expect(q.hasPending, isFalse);
    });

    test('박만 있고 마디(강박)가 없으면 경계를 모르므로 바로 이동한다', () {
      final beatsOnly = BeatGrid(
        [for (var i = 0; i < 32; i++) i * 0.5],
        const [],
        120,
        16,
      );
      expect(beatsOnly.bars, isEmpty);
      final book = _book(_grid());
      // 마커는 마디 번호로 됐지만 그리드에 마디가 없으면 시각(startSec)으로 계산한다.
      final q = _queue(book, beatsOnly);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.armJump(1);
      final actions = q.tick(posSec: 3.0, playing: true, durationSec: 16);
      expect(actions.single.kind, SectionActionKind.jump);
      expect(actions.single.atBoundarySec, isNull);
      expect(actions.single.seekToSec, closeTo(2.0, 1e-9));
    });

    test('경계 허용 오차 안(블록 한 칸)에서도 실행한다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.9, playing: true, durationSec: 16);
      q.armJump(2);
      // 4.0초 경계 10ms 전(허용 오차 15ms 안).
      final actions = q.tick(posSec: 3.99, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      expect(actions.single.kind, SectionActionKind.jump);
    });
  });

  group('현재 섹션 반복(루프)', () {
    test('켜면 현재 섹션의 시작~다음 섹션 시작 범위를 한 번만 건다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      expect(q.toggleLoop(), isTrue);
      expect(q.loopId, 'verse');

      final actions = q.tick(posSec: 3.0, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      final a = actions.single;
      expect(a.kind, SectionActionKind.setLoop);
      expect(a.markerId, 'verse');
      expect(a.loopStartSec, closeTo(2.0, 1e-9)); // 2마디 첫 박
      expect(a.loopEndSec, closeTo(6.0, 1e-9)); // 다음 섹션(후렴) 시작
      expect(a.seekToSec, isNull);

      // 같은 범위면 다시 걸지 않는다.
      expect(q.tick(posSec: 4.0, playing: true, durationSec: 16), isEmpty);

      final s = q.snapshot(posSec: 4.0, playing: true, durationSec: 16);
      expect(s.loopIndex, 1);
      expect(s.looping!.type, SectionType.verse);
    });

    test('끄면 clearLoop를 한 번만 돌려준다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.toggleLoop();
      q.tick(posSec: 3.0, playing: true, durationSec: 16);

      expect(q.toggleLoop(), isFalse);
      final actions = q.tick(posSec: 3.1, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      expect(actions.single.kind, SectionActionKind.clearLoop);
      expect(q.tick(posSec: 3.2, playing: true, durationSec: 16), isEmpty);
      expect(q.hasLoop, isFalse);
    });

    test('1마디 섹션 루프: 한 마디 그대로 돌고, 경계에서 다시 들어와도 중복 설정하지 않는다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      // 인: 1마디(0~2초)만.
      q.tick(posSec: 0.5, playing: true, durationSec: 16);
      expect(q.toggleLoop(), isTrue);
      final first = q.tick(posSec: 0.5, playing: true, durationSec: 16);
      expect(first, hasLength(1));
      expect(first.single.kind, SectionActionKind.setLoop);
      expect(first.single.loopStartSec, closeTo(0.0, 1e-9));
      expect(first.single.loopEndSec, closeTo(2.0, 1e-9));

      // 마디 끝 직전(1.99초): 새 동작 없음, NOW는 여전히 인(1마디).
      expect(q.tick(posSec: 1.99, playing: true, durationSec: 16), isEmpty);
      var s = q.snapshot(posSec: 1.99, playing: true, durationSec: 16);
      expect(s.nowIndex, 0);
      expect(s.loopIndex, 0);
      expect(s.currentBar, 1);
      expect(s.barsLeftInNow, 1);
      expect(s.toBoundarySec, closeTo(0.01, 1e-9));

      // 엔진 루프가 0.0초로 되돌린 직후(경계 재진입): 같은 루프를 다시 걸지 않는다.
      expect(q.tick(posSec: 0.0, playing: true, durationSec: 16), isEmpty);
      s = q.snapshot(posSec: 0.0, playing: true, durationSec: 16);
      expect(s.nowIndex, 0);
      expect(s.loopIndex, 0);
      expect(s.currentBar, 1);
      expect(s.toBoundarySec, closeTo(2.0, 1e-9));
      expect(q.tick(posSec: 0.02, playing: true, durationSec: 16), isEmpty);
    });

    test('마지막 섹션(곡 끝까지) 루프 범위는 곡 길이에서 끝난다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      // 브릿지: 7~8마디(12~16초), 마지막 마디까지.
      q.tick(posSec: 13.0, playing: true, durationSec: 16);
      expect(q.toggleLoop(), isTrue);
      final actions = q.tick(posSec: 13.0, playing: true, durationSec: 16);
      expect(actions.single.kind, SectionActionKind.setLoop);
      expect(actions.single.loopStartSec, closeTo(12.0, 1e-9));
      expect(actions.single.loopEndSec, closeTo(16.0, 1e-9));
    });

    test('마지막 한 마디 섹션도 한 마디 그대로 돈다', () {
      final g = _grid();
      var b = SectionBook();
      b = b.add(SectionType.bridge, 14.1, grid: g).book; // 8마디(14~16초) 하나
      final q = _queue(b, g);
      expect(b.markers.single.startBar, 8);
      expect(b.markers.single.endBar, 8);
      q.tick(posSec: 14.5, playing: true, durationSec: 16);
      expect(q.toggleLoop(), isTrue);
      final actions = q.tick(posSec: 14.5, playing: true, durationSec: 16);
      expect(actions.single.kind, SectionActionKind.setLoop);
      expect(actions.single.loopStartSec, closeTo(14.0, 1e-9));
      expect(actions.single.loopEndSec, closeTo(16.0, 1e-9));
    });

    test('루프를 켤 때 이미 범위를 지났으면 시작으로 되돌리는 seek가 함께 온다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      expect(q.toggleLoop(), isTrue); // 절: 2~6초
      q.tick(posSec: 3.0, playing: true, durationSec: 16);

      // 책이 바뀌어 절이 2~4초(2마디)로 줄고, 지금 위치(5초)가 범위 끝을 지났다.
      var b = SectionBook();
      b = b.add(SectionType.verse, 2.1, grid: g).book; // 2마디
      b = b.add(SectionType.chorus, 4.1, grid: g).book; // 3마디 → 절 endBar 2
      final verse = b.markers.firstWhere((m) => m.type == SectionType.verse);
      expect(verse.endBar, 2);
      q.setBook(b, grid: g);

      final actions = q.tick(posSec: 5.0, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      final a = actions.single;
      expect(a.kind, SectionActionKind.setLoop);
      expect(a.loopStartSec, closeTo(2.0, 1e-9));
      expect(a.loopEndSec, closeTo(4.0, 1e-9));
      expect(a.seekToSec, closeTo(2.0, 1e-9)); // 범위를 지났으니 시작으로
    });

    test('첫 마커 전에는 반복을 켤 수 없다', () {
      final g = _grid();
      var b = SectionBook();
      b = b.add(SectionType.verse, 2.1, grid: g).book;
      final q = _queue(b, g);
      q.tick(posSec: 0.5, playing: true, durationSec: 16);
      expect(q.toggleLoop(), isFalse);
      expect(q.hasLoop, isFalse);
    });

    test('반복 중인 섹션 마커가 사라지면 루프를 풀고 clearLoop를 돌려준다', () {
      final g = _grid();
      final book = _book(g);
      final q = _queue(book, g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.toggleLoop();
      q.tick(posSec: 3.0, playing: true, durationSec: 16);

      q.setBook(book.remove(book.markers[1]), grid: g); // 절 삭제
      final actions = q.tick(posSec: 3.0, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      expect(actions.single.kind, SectionActionKind.clearLoop);
      expect(q.hasLoop, isFalse);
    });

    test('예약 점프를 걸면 루프가 풀리고 clearLoop가 따라온다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.toggleLoop();
      q.tick(posSec: 3.0, playing: true, durationSec: 16);

      expect(q.armJump(2), isTrue);
      expect(q.hasLoop, isFalse);
      final actions = q.tick(posSec: 3.1, playing: true, durationSec: 16);
      expect(actions, hasLength(1));
      expect(actions.single.kind, SectionActionKind.clearLoop);

      // 경계에서는 점프가 한 번 실행된다.
      final jump = q.tick(posSec: 4.0, playing: true, durationSec: 16);
      expect(jump, hasLength(1));
      expect(jump.single.kind, SectionActionKind.jump);
      expect(jump.single.markerId, 'chorus');
    });

    test('반복을 켜면 대기 중인 점프 예약이 풀린다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.armJump(2);
      expect(q.hasPending, isTrue);
      expect(q.toggleLoop(), isTrue);
      expect(q.hasPending, isFalse);
      expect(q.hasLoop, isTrue);
    });

    test('일시정지 중에는 루프를 유지하고, 곡 끝에서만 루프를 푼다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.toggleLoop();
      q.tick(posSec: 3.0, playing: true, durationSec: 16);

      // 일시정지: 루프 유지, clearLoop 없음.
      expect(q.tick(posSec: 3.0, playing: false, durationSec: 16), isEmpty);
      expect(q.hasLoop, isTrue);

      // 곡 끝(15.99초, 정지): 루프 해제.
      final actions = q.tick(posSec: 15.99, playing: false, durationSec: 16);
      expect(actions, hasLength(1));
      expect(actions.single.kind, SectionActionKind.clearLoop);
      expect(q.hasLoop, isFalse);
    });
  });

  group('설정값·리셋', () {
    test('crossfadeMs는 30~80ms로 제한되고 기본 50ms다', () {
      expect(SectionQueue().crossfadeMs, 50);
      expect(SectionQueue(crossfadeMs: 5).crossfadeMs, 30);
      expect(SectionQueue(crossfadeMs: 500).crossfadeMs, 80);
      expect(SectionQueue(crossfadeMs: 65).crossfadeMs, 65);
      final q = SectionQueue(crossfadeMs: 70);
      final s = q.snapshot(posSec: 0, playing: false, durationSec: 0);
      expect(s.crossfadeMs, 70);
    });

    test('reset()은 예약·루프·책·그리드를 모두 비운다', () {
      final g = _grid();
      final q = _queue(_book(g), g);
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.toggleLoop();
      q.tick(posSec: 3.0, playing: true, durationSec: 16);
      q.armJump(3);

      q.reset();
      expect(q.hasPending, isFalse);
      expect(q.hasLoop, isFalse);
      expect(q.book.isEmpty, isTrue);
      expect(q.grid, isNull);
      // 리셋 뒤에는 해제할 루프도 없다.
      expect(q.tick(posSec: 3.0, playing: true, durationSec: 16), isEmpty);
    });
  });
}
