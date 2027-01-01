# signalsmith-stretch 교체 준비 (MIT)

> 2단계 나머지 작업 · 2027-01-02 · **기본 OFF, 미컴파일 상태(컴파일러/NDK 없음)**

Stemo(→ LogosWorship)의 키·템포 스트레처는 원래 SoundTouch 2.4.1(LGPL-2.1)이다. 2단계에서는
MIT 라이선스 [`Signalsmith-Audio/signalsmith-stretch`](https://github.com/Signalsmith-Audio/signalsmith-stretch)
(헤더 하나, C++11)로 바꿔 끼울 수 있게 **어댑터와 CMake 스위치만 준비**해 두었다. 기본 빌드는
예전과 똑같이 SoundTouch를 쓴다.

## 들어온 것

| 위치 | 내용 |
| :--- | :--- |
| `engine/third_party/signalsmith-stretch/signalsmith-stretch.h` | 원본 헤더 v1.3.2, 커밋 `88061fd4…` 그대로 |
| `engine/third_party/signalsmith-stretch/LICENSE.txt` | MIT (Geraint Luff / Signalsmith Audio Ltd) |
| `engine/third_party/signalsmith-stretch/signalsmith-linear/*.h` | 의존 헤더 4개(`linear.h`·`fft.h`·`stft.h`·`approx.h`), 태그 `0.6.6` |
| `engine/third_party/signalsmith-stretch/VENDOR.md` | 출처·커밋·받은 날·SHA-256 목록 |
| `engine/src/stretch_adapter.hpp` / `.cpp` | `Stretcher` 어댑터 — SoundTouch 경로(기본)와 signalsmith 경로(`OPENSTEMS_USE_SIGNALSMITH_STRETCH=1`) |
| `engine/CMakeLists.txt` | `option(USE_SIGNALSMITH_STRETCH … OFF)` — ON이면 SoundTouch를 요구·링크하지 않고 헤더 폴더만 include |
| `engine/include/openstems/mixer.h`, `engine/src/mixer.cpp` | `soundtouch::SoundTouch` 직접 호출을 `Stretcher` 어댑터로 정리 (기본 경로는 같은 호출을 그대로 감쌈) |
| `.gitignore` | `engine/third_party/` 예외로 `signalsmith-stretch/`만 버전관리 |
| `app/lib/licenses.dart` | MIT 고지(앱 라이선스 화면) 추가 |

`signalsmith-linear`의 가속 플랫폼 헤더(`platform/fft-*.h`)는 넣지 않았다. 기본 이식 FFT로
충분하고, 쓰려면 해당 매크로와 파일을 따로 넣는다.

## 켜는 법

```bash
# 데스크톱 (예: engine/ 안에서)
cmake -S engine -B build -DUSE_SIGNALSMITH_STRETCH=ON
cmake --build build

# Android (engine/tools/build_android.sh 안의 cmake 호출에 인자 추가)
-DUSE_SIGNALSMITH_STRETCH=ON
```

ON일 때 `openstems_audio`에 `OPENSTEMS_USE_SIGNALSMITH_STRETCH=1`이 붙고 `Stretcher`가
`SignalsmithStretch<float>`를 쓴다. `third_party/soundtouch/`와 `fetch_soundtouch.sh`는 필요 없다.

## **아직 컴파일·검증하지 않은 것**

이 작업 환경에는 C++ 컴파일러와 Android NDK가 없어서 **어느 쪽 경로도 컴파일해 보지 못했다**
(기본 OFF 빌드도 CI에서 확인 필요). 특히:

1. **기본(OFF) 경로** — `Stretcher`가 감싼 SoundTouch 호출이 예전과 같은지만 CI에서 확인하면 된다
   (`engine/tests/test_mixer.cpp`, `test_capi` 등 기존 테스트).
2. **signalsmith 경로** — `stretch_adapter.cpp`의 `#else` 가지. `SignalsmithStretch<float>`의
   `presetDefault`·`process`·`reset`·`setTransposeSemitones`를 README대로 썼으나 실제 컴파일로
   확인하지 않았다.
3. **의미 차이 — 실기기에서 확인할 것**
   - **지연 보정**: README상 `inputLatency()`/`outputLatency()`만큼 지연이 있다. 지금 어댑터는
     프리롤 없이 시작하므로 곡 시작 직후 몇십 ms가 비거나 어긋날 수 있다. 클릭·큐를 같은 지연만큼
     늦추는 보정(psalm-stage `ClickDelayBuffer` 개념)이 3단계 몫이다.
   - **`heard_position()`**: `numUnprocessedSamples()`를 입력 큐 길이로 근사했다. 위치 표시·마커
     스냅·루프 경계가 실제 소리와 맞는지 녹음 파형으로 확인해야 한다.
   - **`flush()`와 곡 끝**: 어댑터는 남은 입력을 모두 처리한 뒤 꺼내 준다. 곡 끝 무음 길이·마지막
     잔향이 SoundTouch와 같은지 비교.
   - **음질**: README는 타임 스트레치 최적 구간을 0.75x~1.5x로 말한다. Stemo의 `set_tempo`
     범위 0.5x~1.5x 중 0.5x 쪽 품질과 CPU 사용량을 실기기로 측정.
   - **오디오 스레드**: `process()` 내부 `tmpProcessBuffer.resize`가 있다. `prepare()`에서
     조용한 블록으로 한 번 돌려 두었지만, 실제 재생 중 할당이 없는지 프로파일러로 확인.

## 전환 순서 (검증 후)

1. CI(데스크톱)에서 `USE_SIGNALSMITH_STRETCH=ON` 빌드와 `test_mixer` 통과 확인.
2. Android arm64 APK 빌드 → 키 +6/±12반음·템포 75~125 %에서 보컬·반주 음질과 클릭 정렬 비교.
3. `heard_position`·`seek`·루프 경계·곡 끝 확인. 어긋나면 스트레처 지연(샘플)을 잰다.
4. 이상 없으면 `USE_SIGNALSMITH_STRETCH` 기본값을 ON으로 바꾸고, SoundTouch 링크·
   `fetch_soundtouch.sh`·`licenses.dart`의 LGPL 항목을 정리한다. (`THIRD_PARTY_LICENSES.md`는 이번
   작업 범위에서 손대지 않았다.)

## 라이선스

- signalsmith-stretch — MIT, Copyright (c) 2022 Geraint Luff / Signalsmith Audio Ltd (`LICENSE.txt`)
- signalsmith-linear — MIT, Copyright (c) 2025 Signalsmith Audio (`signalsmith-linear/LICENSE.txt`)

MIT는 LogosWorship의 GPL-3.0과 호환된다(저작권 고지 유지). 고지는 `VENDOR.md`와 앱 라이선스
화면(`app/lib/licenses.dart`)에 넣었다.
