# 3단계 — 마디 경계 섹션 점프·루프 + NOW/NEXT Stage Mode + 서비스 락

> 블루프린트 6.3(`/workspace/LogosWorship/docs/STEMO_CUSTOM_BLUEPRINT.md`) 구현.
> 2단계에서 찍어 둔 `sections.json` 마커와 `beats.json` 마디 그리드를 쓴다.

## 들어온 것

| 위치 | 내용 | 상태 |
| :--- | :--- | :--- |
| `app/lib/engine/section_queue.dart` *(신설)* | 순수 스케줄러 `SectionQueue`·스냅샷 `SectionSnapshot`·동작 `SectionAction`. NOW/NEXT 섹션, 지금 마디/전체 마디, 남은 마디, 다음 마디 경계까지 남은 시간·박자, 다음 마디 경계 예약 점프(취소·자동 해제), 현재 섹션 반복(1마디 섹션 포함) 구간 계산. `SectionJumpConfig`(등전력 크로스페이드 의도 값 30~80 ms, 기본 50 ms) | **구현·유닛 테스트 완료** |
| `app/lib/engine/service_lock.dart` *(신설)* | 서비스 락 순수 상태 `ServiceLock`·조작 목록 `ServiceAction`. 락 중 허용(섹션 점프·섹션 반복·패드·재생/일시정지)과 차단(곡 나가기·마커 추가/삭제/이름 바꾸기/되돌리기·수동 탐색)을 구분 | **구현·유닛 테스트 완료** |
| `app/lib/stage_mode_screen.dart` *(신설)* | NOW/NEXT Stage Mode 화면. 검은 바탕·흰 글씨 고정 고대비, 초대형 NOW 섹션 이름, 지금 마디/전체 마디·박자 점·남은 마디·다음 마디까지 남은 박, NEXT(예약이면 대상과 "다음 마디에 실행" 배지), 원터치 섹션 타일 그리드, 현재 섹션 반복 토글, 패드 상태·빠른 제어(켜기·12키·Keep), 재생/일시정지, 서비스 락(2초 길게 눌러 해제) | **구현·위젯 테스트 완료** |
| `app/lib/ui/service_lock_button.dart` *(신설)* | 자물쇠 버튼. 풀려 있으면 한 번 눌러 잠그고, 잠겨 있으면 2초 길게 눌러(고리 진행) 확인 대화상자 `confirmServiceUnlock()`로 해제 | **구현·위젯 테스트 완료** |
| `app/lib/mixer_screen.dart` | 라이브 탭에 `무대 모드` 버튼·자물쇠 버튼 추가. 33 ms `_update()`가 `SectionQueue.tick()`을 돌려 예약 점프·루프를 기존 엔진 API(`os_player_seek`·`os_player_set_loop`)로 실행. 다음 마디 경계에 맞춘 한 번짜리 타이머. 일시정지·곡 끝·트랙 변경(dispose) 시 예약 해제. 락 중 마커 편집·삭제·되돌리기·바로 시크·나가기(버튼+`PopScope` 시스템 뒤로가기) 차단. 테스트용 `initialBook`/`initialGrid` 주입 | **구현·위젯 테스트 완료** |
| `engine/src/player_api.cpp` | PR #4 이후 Codex P2 2건: ① 패드 OFF 빌드(`OPENSTEMS_ENABLE_WORSHIP_PAD=OFF`)에서 `os_player_set_pad_enabled`가 무음 AAudio 스트림을 여는 문제 — `Mixer::padSupported()` 가드 추가. ② 페이드아웃 끝 무렵 패드를 다시 켜면 stale `pad_idler`가 방금 켠 스트림을 `requestPause`하던 경합 — `pad_gen`/`pad_watch_gen` 세대 번호로 이전 vigilante 무효화, watcher가 `mu` 안에서 세대·`padActive()`·`playing()` 재확인 | **미컴파일**(아래) |
| `app/test/section_queue_test.dart`, `service_lock_test.dart`, `stage_mode_screen_test.dart`, `mixer_screen_stage_test.dart` | 마디 경계 계산·예약/취소/자동 해제·1마디 루프·경계 재진입·락 허용/차단·Stage Mode 렌더링/콜백/락·믹서↔가짜 재생자 연동(경계 seek·setLoop·clearLoop) | **통과** |

## 동작 규칙

### NOW / NEXT·마디·박자 (`SectionSnapshot`)
- `nowIndex`: `startSec <= 현재 위치`인 마지막 마커(−1 = 첫 마커 전). `nextIndex`: 그 다음 마커(−1 = 마지막 섹션).
- 마디 그리드가 있으면(강박이 있어 `BeatGrid.bars`가 비어 있지 않으면) `quantized = true`:
  - `currentBar`: 지금 마디(1부터), `totalBars`: 마지막 마디.
  - `barsLeftInNow`: NOW 마커의 `endBar − currentBar + 1`.
  - `barsToNext`: NEXT 마커의 `startBar − currentBar`(예약이 있으면 1 = 다음 경계).
  - `toBoundarySec`: 다음 마디 첫 박까지 남은 곡 시간(초). `toBoundaryBeats`: 그 박의 길이로 나눈 소수 박 수.
  - `beatInBar` / `beatsInBar`: 지금 몇 번째 박인지(1부터) / 그 마디의 박 수.
- 박자 그리드가 없으면(시각 그대로 찍은 마커, 강박 없음) `quantized = false`이고 경계 계산은 모두 null.

### 예약 점프 (다음 마디 경계 · 1박)
- `armJump(i)`: [i]번째 마커 타일을 누르면 **그 자리에서 튀지 않고** 예약만 한다. 예약 시점의 위치에서
  다음 마디 경계(`nextBarBoundary`, 엄격히 현재 위치 뒤의 마디 첫 박)의 마디 번호를 `pendingBar`에 기억한다.
  - 같은 타일을 다시 누르거나 `cancelJump()` → 예약 취소.
  - 다른 타일을 누르면 대상이 바뀐다.
- `tick(pos, playing, duration)`이 매 33 ms 불린다:
  - 위치가 `예약 마디 첫 박 − 15 ms`(`boundaryEpsilonSec`, 44.1 kHz·512프레임 블록 ≈ 11.6 ms) 이상이 되면
    `SectionAction(jump, seekToSec: 대상 섹션 시작 시각)`을 돌려주고 예약을 푼다.
  - 박자 그리드가 없거나 마지막 마디를 지났으면 기다릴 경계가 없으므로 다음 틱에 바로 이동한다(폴백, `atBoundarySec = null`).
  - **자동 해제**: 일시정지(`playing == false`로 읽힘)·곡 끝(`pos >= duration − 50 ms`)·대상 마커가 사라짐·`reset()`(트랙 변경/화면 닫기).
    일시정지 뒤 다시 재생해 경계를 지나도 실행되지 않는다.
- 화면은 `_update()`에서 돌려준 동작을 실행한다: `jump` → `StemPlayer.seek`, `setLoop` → `setLoop`(+필요 시 `seek`), `clearLoop` → `clearLoop`.
  또 예약이 있으면 남은 시간만큼의 한 번짜리 타이머(`_scheduleBoundary`)를 걸어 33 ms 틱보다 경계에 가깝게 실행한다
  (틱마다 남은 시간이 바뀌면 다시 잡고, 예약이 풀리면 취소).

### 현재 섹션 반복 (루프)
- `toggleLoop()`은 마지막 `tick` 위치의 NOW 섹션을 반복 대상으로 잡는다(첫 마커 전이면 켤 수 없다).
- 구간 `rangeForIndex`: 시작 = 섹션의 마디 첫 박(또는 `startSec`), 끝 = `endBar` 다음 마디 첫 박(마지막 마디까지면 곡 길이/마지막 마디 끝).
  - **1마디 섹션**: `[그 마디 첫 박, 다음 마디 첫 박)` 그대로 한 마디를 돈다. 마지막 마디 하나면 `[마지막 마디 첫 박, 곡 길이)`.
  - 마디가 없는 마커: 다음 마커 시작(또는 곡 끝)까지.
- 구간이 바뀌었을 때만 `setLoop`를 내보낸다(같은 범위면 중복 없음). 위치가 이미 구간 끝 이상이면 `seekToSec: 시작`이 함께 온다.
- 루프는 엔진 `Mixer::set_loop`이 처리한다: B − 10 ms부터 10 ms 램프 다운 → A로 되돌려 10 ms 램프 업(무클릭).
  되돌아온 뒤 위치는 A 이상이라 큐가 같은 루프를 다시 걸지 않는다(1마디 섹션 경계 재진입 정상).
- 루프를 켜면 대기 중인 점프 예약이 풀리고, 점프를 예약하면 루프가 풀린다(`clearLoop` 동작).
- 일시정지 중에는 루프를 유지하고(재개하면 그대로), 곡 끝에서만 루프를 푼다. 반복 대상 마커가 지워지면 `clearLoop`.
- A-B 반복(`_loopA`/`_loopB`)과는 같은 엔진 루프를 쓰므로 서로 대신한다: 섹션 루프를 켜면 A-B 표시를 내리고,
  점프를 예약하거나 A-B를 잡으면(`_setA`/`_setB`) 상대를 먼저 끈다(A-B 끝에서 되돌아가면 마디 경계에 닿지 못하므로).

### Stage Mode (`stage_mode_screen.dart`)
- 진입: 믹서 라이브 탭의 `무대 모드` 버튼(`stage-mode-enter`). 나가기: 좌상단 `stage-exit`(또는 시스템 뒤로가기, 락 중에는 막힘).
  무대 모드에 있는 동안 화면을 켜 두고(`keepScreenOn`), 나오면 원래 설정(`_split`)으로 되돌린다.
- 상태 흐름: `_MixerScreenState`가 `ValueNotifier<StageModeState>`(제목, 스냅샷, 패드 상태, 락, 속도 %)를 33 ms 틱마다 갱신하고
  `StageModeScreen`이 `ValueListenableBuilder`로 그린다. 화면은 콜백(`onJump`, `onToggleLoop`, `onPlayPause`, `onPadEnabled`,
  `onPadKey`, `onPadKeep`, `onLock`, `onUnlock`)으로만 알린다 — 테스트는 상태를 직접 넣어 돌린다.
- 색은 앱 테마와 무관하게 검은 바탕(#000)·흰 글씨·금색/하늘색/초록 강조로 고정(대비 10:1 안팎).
- 타일 표시: 지금 섹션 `지금`, 예약 대상 `예약`(하늘색 채움), 반복 중 `반복`, 메타에 `마디 N`(마디가 없으면 시각).
- 패드 상태 문구: 꺼짐 · `C 키 재생 중` · `G 키 유지 중` · `D 키로 전환 중…` · `4초 페이드아웃 중`.

### 서비스 락 (`ServiceLock`)
- 켜기: 무대 모드 또는 믹서 라이브 탭의 자물쇠를 한 번 탭. 켜지면 무대 모드에는 안내 배너가 보인다.
- 해제: 자물쇠를 **2초 길게 누르기**(누르는 동안 진행 고리) → 확인 대화상자에서 `해제`. 짧은 탭으로는 풀리지 않는다.
- 락 중 **허용**(안전한 제어): 섹션 점프(예약·취소), 현재 섹션 반복, 패드(켜기·키·Keep), 재생/일시정지.
- 락 중 **차단**: 곡 나가기(믹서 뒤로가기 버튼·무대 모드 나가기·시스템 뒤로가기 `PopScope`), 마커 추가·삭제·이름 바꾸기·되돌리기,
  마커 목록 탭으로 바로 시크, A-B 반복 설정(수동 탐색). 막히면 스낵바로 해제 방법을 안내한다.

## Dart / 엔진 경계 (지금 소리와 남은 일)

- **이번 PR은 C++의 seek/loop API를 바꾸지 않았다.** Dart가 `os_player_seek`·`os_player_set_loop`만으로 예약 점프·루프를 돌린다.
- `SectionQueue.crossfadeMs`(기본 50, 30~80으로 제한)는 블루프린트 6.3의 **30~80 ms 등전력 크로스페이드 의도**를 담은 설정값이고
  `SectionSnapshot.crossfadeMs`로 화면·테스트에 노출된다. **지금은 소리에 반영되지 않는다** — 엔진 `Mixer::seek`는 요청 시
  약 10 ms 램프 다운 → 대상으로 재동기 → 10 ms 램프 업(무클릭이지만 등전력 겹침은 아니다), `Mixer::set_loop`도 B 끝 10 ms 램프 다운/업이다.
- 네이티브가 나중에 맡을 일(설계만, 미구현·미컴파일):
  `os_player_request_section(markerStartFrame, quantize = NextBar, crossfadeMs)` — 요청을 큐에 넣어 **오디오 스레드에서 다음 마디 첫 박 프레임**에
  옛/새 소스를 `cos/sin` 등전력으로 `crossfadeMs` 동안 겹쳐 고르고, `os_player_set_loop_section`은 루프 이음새를 같은 등전력으로 올린다.
  그때까지의 타이밍 오차: 예약 점프는 화면 타이머 + 15 ms 허용 오차 + 엔진 seek 램프로 대략 ±20 ms(120 BPM 8분음표 ≈ 250 ms의 1/10 안쪽).
- **미검증**: 실기기에서 녹음 파형으로 마디 첫 박 정확도·루프 이음새 무클릭·Stage Mode 30분 유지·서비스 락 오조작 무시는 아직 재지 않았다.

## 함께 고친 엔진 패드 버그 2건 (`engine/src/player_api.cpp`, 미컴파일)

1. **패드 OFF 빌드의 무음 AAudio 스트림**: `os_player_set_pad_enabled`에서 `Mixer::padSupported()`가 거짓이면
   (기본 `OPENSTEMS_ENABLE_WORSHIP_PAD=OFF`) 곧바로 돌아간다 — `open_stream`/`AAudioStream_requestStart`를 부르지 않는다.
   ON 빌드에서만 예전처럼 정지 중 패드를 켜면 출력을 깨운다.
2. **페이드아웃 끝 무렵 재활성화 경합**: `os_player`에 `pad_gen`(캔드 패드를 켤 때마다 +1)·`pad_watch_gen`(지금 watcher의 세대)을 추가했다.
   `watch_pad_tail`은 자기 세대를 들고 루프(조건에 `pad_gen == gen` 추가)와 `mu` 안의 최종 검사(`pad_gen == gen && !playing && !padActive()` 재확인)를 거쳐야
   `requestPause`한다. 이전 세대 watcher는 ≤ 20 ms 안에 빠져나오고, 그 사이 새 `watch_pad_tail`이 불리면
   `pad_idling`이 풀릴 때까지 잠깐 기다렸다가 새 세대로 건다. `padActive()`는 오디오 스레드가 `render()`에서만 갱신하므로
   (출력이 멈춘 동안 켠 패드는 아직 false) 세대 번호가 그 창을 막는다.
- 컴파일러가 없는 환경이라 **컴파일·실행하지 못했다**(정적 검토·괄호 균형 확인만). CI도 C++ 엔진을 빌드하지 않는다.
  ON/OFF 두 빌드에서 `-DOPENSTEMS_ENABLE_WORSHIP_PAD=ON|OFF`로 컴파일하고, 실기기에서 곡 정지 → 패드 켜기 → 페이드아웃 중 다시 켜기 →
  4초 뒤 출력이 유지되는지 / 최종 정지 뒤 출력이 일시정지되는지 확인해야 한다.

## 검증

`app/`에서
```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub   # 이 환경에서는 --concurrency=1로 실행(병렬 실행 시 테스트 컴파일러 파일 예외가 있었다)
```
- 기존 178개 + 신규 53개(section_queue 30 · service_lock 5 · stage_mode_screen 9 · mixer_screen_stage 9) = 231개 모두 통과.
- C++ 변경은 미컴파일, 실기기 미검증.
