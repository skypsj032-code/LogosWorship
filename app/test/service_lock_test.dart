// 3단계 서비스 락 순수 모델 테스트: 락 중 막히는 조작과 허용되는 안전한 제어.
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/service_lock.dart';

void main() {
  test('처음에는 풀려 있고 모든 조작을 허용한다', () {
    final lock = ServiceLock();
    expect(lock.locked, isFalse);
    expect(lock.unlocked, isTrue);
    for (final a in ServiceAction.values) {
      expect(lock.allows(a), isTrue, reason: '$a');
    }
  });

  test('락을 켜면 위험한 조작은 막고 안전한 제어는 허용한다', () {
    final lock = ServiceLock()..lock();
    expect(lock.locked, isTrue);

    // 막히는 것: 곡 나가기·마커 편집/삭제/되돌리기·수동 탐색.
    for (final a in [
      ServiceAction.exitSong,
      ServiceAction.addMarker,
      ServiceAction.deleteMarker,
      ServiceAction.renameMarker,
      ServiceAction.undoMarker,
      ServiceAction.manualSeek,
    ]) {
      expect(lock.allows(a), isFalse, reason: '$a은 락 중 막힌다');
    }

    // 허용되는 것: 섹션 점프·섹션 반복·패드·재생/일시정지.
    for (final a in [
      ServiceAction.jumpSection,
      ServiceAction.loopSection,
      ServiceAction.padControl,
      ServiceAction.transport,
    ]) {
      expect(lock.allows(a), isTrue, reason: '$a은 락 중에도 안전하다');
    }
  });

  test('안전한 제어 목록은 정확히 네 가지다', () {
    expect(ServiceLock.safeWhileLocked, {
      ServiceAction.jumpSection,
      ServiceAction.loopSection,
      ServiceAction.padControl,
      ServiceAction.transport,
    });
  });

  test('unlock() 뒤에는 모든 조작이 다시 허용된다', () {
    final lock = ServiceLock()..lock();
    lock.unlock();
    expect(lock.locked, isFalse);
    for (final a in ServiceAction.values) {
      expect(lock.allows(a), isTrue, reason: '$a');
    }
  });

  test('길게 눌러 해제하는 시간은 2초다', () {
    expect(ServiceLock.holdToUnlock, const Duration(seconds: 2));
  });
}
