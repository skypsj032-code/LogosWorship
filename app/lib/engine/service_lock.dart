// 3단계 — 예배 중 오조작을 막는 서비스 락(ServiceLock)의 순수 상태.
//
// 락은 '위험한 조작'(곡 나가기·마커 편집·삭제 등)을 막고, 예배 진행에 필요한 '안전한 제어'
// (섹션 점프·섹션 반복·패드·재생/일시정지)는 그대로 둔다. 해제는 자물쇠를 [holdToUnlock]
// 동안 길게 누른 뒤 확인 대화상자로만 한다(실수 탭으로 풀리지 않게).
//
// 화면(_MixerScreenState·StageModeScreen)이 하나를 들고 있고, 각 조작 전에
// [allows]로 물어본다. 이 파일은 Flutter 위젯에 기대지 않는다.
//
// 안내 문구는 화면에서 tr(es, en, ko)로 적는다:
//  - 락 중 허용: 섹션 점프·섹션 반복·패드·재생/일시정지
//  - 락 중 잠김: 곡 나가기(뒤로가기 포함)·마커 추가/삭제/이름 바꾸기/되돌리기·A-B 반복 설정
enum ServiceAction {
  // ── 락 중에도 허용되는 안전한 제어 ─────────────────────────────
  /// 섹션 점프 예약·취소(다음 마디 경계에 실행).
  jumpSection,

  /// 현재 섹션 반복(루프) 토글.
  loopSection,

  /// 워십 패드 켜기/끄기·키·Keep.
  padControl,

  /// 재생·일시정지.
  transport,

  // ── 락 중 막히는 위험한 조작 ──────────────────────────────────
  /// 곡 나가기(뒤로가기 버튼, 시스템 뒤로가기 포함).
  exitSong,

  /// 마커 추가(1회 탭).
  addMarker,

  /// 마커 삭제.
  deleteMarker,

  /// 마커 이름 바꾸기.
  renameMarker,

  /// 마커 되돌리기.
  undoMarker,

  /// A-B 반복·위치 드래그 같은 수동 탐색(구간을 잘못 잡으면 예배가 끊긴다).
  manualSeek,
}

class ServiceLock {
  /// 락을 풀려면 자물쇠를 이만큼 길게 눌러야 한다.
  static const Duration holdToUnlock = Duration(seconds: 2);

  /// 락 중에도 그대로 쓸 수 있는 안전한 제어.
  static const Set<ServiceAction> safeWhileLocked = {
    ServiceAction.jumpSection,
    ServiceAction.loopSection,
    ServiceAction.padControl,
    ServiceAction.transport,
  };

  bool _locked = false;

  bool get locked => _locked;
  bool get unlocked => !_locked;

  /// 서비스 락을 켠다(이미 켜져 있으면 그대로).
  void lock() {
    _locked = true;
  }

  /// 서비스 락을 푼다(확인 절차는 화면이 맡는다).
  void unlock() {
    _locked = false;
  }

  /// 지금 상태에서 [action]을 해도 되는가.
  bool allows(ServiceAction action) =>
      !_locked || safeWhileLocked.contains(action);

  @override
  String toString() => 'ServiceLock(${_locked ? 'locked' : 'unlocked'})';
}
