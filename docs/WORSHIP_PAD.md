# 12키 워십 패드 (2단계 나머지)

> 2027-01-02 · 원작: [`marcuspee/string-pads`](https://github.com/marcuspee/string-pads) (GPL-3.0, 커밋 `437e37af…`)

곡 사이 정지·멘트 구간을 부드럽게 채우는 **샘플 없는 12키(C~B) 스트링 패드**다. 원작
`index.html`(Web Audio)의 합성 설계를 그대로 옮겼다. 같은 GPL-3.0이라 이식이 허용되며 원저작권
고지는 `app/lib/licenses.dart`에 넣었다.

## 들어온 것

| 위치 | 내용 | 상태 |
| :--- | :--- | :--- |
| `app/lib/engine/worship_pad.dart` | 순수 상태·합성 모델: 12키, 등전력(equal-power) 크로스페이드, 4초 릴리즈 페이드아웃, Keep Pad 상태 기계, Tone/Motion/Volume → `PadSynthParams`, 현 파트 4개(오실레이터 13개)·따뜻한 배음 법칙 | **구현·테스트 완료** |
| `app/lib/ui/worship_pad_bar.dart` | 컨트롤 위젯: 켜기 스위치, 12키 칩, Tone/Motion/Volume 슬라이더, Keep Pad 토글, 상태 문구. 모든 문구 `tr(es, en, ko)` | **구현·위젯 테스트 완료** |
| `app/lib/mixer_screen.dart` | 라이브 탭(`_liveTab`)에 패드 바 연결. `_update()`가 재생 시작/정지를 `onPlay()`/`onStop()`으로 옮기고 33 ms마다 `advance(0.033)`. 상태 변경은 `pushPadChanges()`로, 재생/정지는 `transportPlay/Stop()`으로 브리지에 넘긴다 | **구현·위젯 테스트 통과** |
| `engine/src/pad_engine.hpp` · `.cpp` | 원작 합성의 C++ 이식: 13 디튠 오실레이터(웜 파형 표 + 1.5/2배 현 파트), 비브라토·드리프트, 보잉 노이즈, Tone biquad 체인, 필터 LFO·트레몰로, 3탭 코러스, 4콤+2올패스 리버브, 컴프레서, 등전력/릴리즈 곡선, 원자 파라미터 + 무할당 `render()`. `active()`(소리 남/페이드 중) 추가 | **미컴파일**(아래) |
| `engine/include/openstems/mixer.h` · `engine/src/mixer.cpp` | `Mixer` 안의 **독립 패드 버스**: `render()`가 클릭 뒤에 `render_pad()`로 합산(트랙 수·게인/뮤트/솔로·스트레처와 무관, 항상 같은 음정). `play()/pause()/곡 끝`에서 `padTransportPlay/Stop` 자동 발생. 분할 출력에서는 왼쪽(헤드폰)에만 합산. OFF 빌드는 전부 no-op 스텁 | **미컴파일**(아래) |
| `engine/include/openstems/openstems_c.h` · `engine/src/player_api.cpp` | C API `os_player_pad_available`, `os_player_set_pad_enabled/key/tone/motion/volume/keep_on_stop/fade_sec/crossfade_sec`, `os_player_pad_transport_play/stop`. OFF 빌드에서도 같은 심볼이 있고 no-op(`available`은 0). Android: 패드가 남아 있으면(Keep Pad·페이드아웃) 일시정지 뒤에도 출력을 잠시 유지하고, 조용해지면(또는 패드를 끄면) 감시 스레드가 출력을 일시정지. 정지 중 패드를 켜면 출력을 깨운다 | **미컴파일**(아래) |
| `engine/tests/test_pad_engine.cpp` · `test_mixer.cpp` | 패드 엔진 스모크 테스트(+`active()`, `reset()`), 믹서 패드 버스 테스트(ON: 정지 중에도 소리·트랙 게인 무관·Keep Pad·4초 페이드아웃, OFF: no-op과 기존 믹스 그대로) | **미컴파일**(아래) |
| `engine/CMakeLists.txt` | `option(OPENSTEMS_ENABLE_WORSHIP_PAD … OFF)` — ON일 때만 `pad_engine.cpp`를 `openstems_pad`로 빌드하고 `OPENSTEMS_ENABLE_WORSHIP_PAD=1`을 전파(`mixer.h`의 `pad_` 멤버 유무가 모든 번역 단위에서 같도록 PUBLIC) | 기본 OFF |
| `app/lib/engine/worship_pad_bridge.dart` *(신설)* | Dart FFI 브리지. `PadSymbols.lookup(lib)`이 패드 심볼을 **하나씩 조용히** 찾아 없으면 null, `WorshipPadBridge`는 심볼이 없거나(OFF 빌드·이전 .so) 엔진이 없으면 no-op. `pushPadChanges(prev, next)`는 바뀐 설정만 보낸다 | **구현·테스트 통과** |
| `app/lib/engine/stem_player.dart` · `openstems_ffi.dart` | `StemPlayer.pad`가 브리지를 열고, `OpenStemsLib.library`로 열린 핸들을 노출 | **구현·테스트 통과** |
| `app/test/worship_pad_test.dart`, `worship_pad_bar_test.dart`, `worship_pad_bridge_test.dart`, `mixer_screen_pad_test.dart` | 12키 이조·크로스페이드 곡선·4초 페이드아웃·Keep Pad 상태·합성 커브·한국어 위젯/콜백 테스트 + 브리지(인자·클램프·변경분·심볼 없음/일부만/실제 라이브러리 no-op·패드 바→브리지) + 믹서 화면 연동(가짜 재생자로 열기·설정 변경·재생/정지) | **통과** |

## 동작 규칙 (Dart 모델 = C++ 엔진 설계)

- **12키** — `PadKey` C=0 … B=11. 기본음 C3 = 130.81 Hz. `transposed(n)`은 12키 안을 돈다
  (B+1=C). `padKeyFromName('F♯m')`로 곡의 조에서 으뜸음을 읽는다.
- **등전력 크로스페이드** — 키를 바꾸면 3.5초(원작 `XF`): 옛 키 `cos(t·π/2)`, 새 키 `sin(t·π/2)`.
  두 키의 제곱 합이 1이라 겹치는 동안 소리 크기가 유지된다.
- **4초 페이드아웃** — 기본 `fadeOutSec = 4.0`. 곡선은 원작 `relCurve`:
  `exp(-4.5x) − exp(-4.5)·x`, 시작 1·끝 정확히 0.
- **Keep Pad** — 기본 꺼짐(정지하면 4초 페이드아웃). 켜면 곡이 멈춰도(일시정지·곡 끝·멘트)
  패드가 이어지고, 다음 곡이 시작되면 유지 표시만 풀린다. 유지 중 키를 바꾸면 크로스페이드
  뒤에도 유지가 남는다. **패드 스위치를 직접 끄면** Keep Pad와 상관없이 페이드아웃한다.
- **Tone** — 0 = 300 Hz 따뜻함 … 1 ≈ 12.48 kHz 밝음. 60 %까지는 지수 커브, 그 위는 smoothstep으로
  커트를 한 옥타브 더 열고 4.3 kHz 하이셸프(air)와 2.7 kHz 피킹(rasp)을 푼다.
- **Motion** — 0 = 정지 … 1 = 필터 LFO 0.41 Hz·깊이 커트의 35 %·트레몰로 ±18 %.
- **Volume** — `volume^1.6 × 0.9` (원작 master.gain).

## 지금 들리지 않는 이유 (정직한 범위)

- 연결은 끝났다: `mixer_screen.dart`의 패드 상태 변경이 `WorshipPadBridge` → `os_player_set_pad_*` →
  `Mixer`의 패드 버스 → `WorshipPadEngine::render()`까지 이어진다.
- 그러나 `pad_engine.cpp`·`mixer.cpp` 패드 분기·`player_api.cpp`는 **컴파일·실행해 보지 않았다** —
  이 환경에 C++ 컴파일러/NDK가 없었다(정적 검토만).
- 기본 CMake(`OPENSTEMS_ENABLE_WORSHIP_PAD=OFF`)는 지금 빌드와 같다: 패드 심볼은 no-op 스텁이라
  컨트롤은 상태만 바꾸고 **소리는 나지 않는다**. 소리를 들으려면 `-DOPENSTEMS_ENABLE_WORSHIP_PAD=ON`
  빌드가 필요하다(아직 미컴파일).

## 다음 단계

1. CI/로컬에서 `-DOPENSTEMS_ENABLE_WORSHIP_PAD=ON` 빌드(호스트: `test_pad_engine`·`test_mixer`,
   Android: `build_android.sh`) → 문법·수치·링크 확인. OFF 빌드도 함께 확인(스텁 링크).
2. 실기기에서 CPU·발열 측정(13 오실레이터 × 2레이어 + 코러스/리버브). 필요 시 웨이브 테이블
   크기·보이스 수 조정.
3. 실기기에서 30분 재생, 곡 사이 전환, Keep Pad 멘트(일시정지 중 패드 유지·재생 시 복귀),
   4초 페이드아웃 뒤 출력 일시정지(감시 스레드), 정지 중 패드 켜기(출력 깨우기) 확인.
4. 곡 키를 따라가게 할 때는 `_chords?.key.label` → `padKeyFromName` → `transposed(_pitch)`.

## 라이선스 고지

- `marcuspee/string-pads` — GNU General Public License v3.0, Copyright (c) marcuspee
  (`https://github.com/marcuspee/string-pads`). 합성 설계를 이식했고 원작 `LICENSE`는 GPL-3.0이다.
  고지는 `app/lib/licenses.dart`에 추가했다. 같은 GPL-3.0이라 LogosWorship 전체 라이선스와 호환된다.
