# signalsmith-stretch (MIT) — vendored headers

LogosWorship 2단계 나머지 작업에서 **MIT 라이선스** 키·템포 스트레처
[`Signalsmith-Audio/signalsmith-stretch`](https://github.com/Signalsmith-Audio/signalsmith-stretch)를
저장소에 고정해 넣었다. `USE_SIGNALSMITH_STRETCH=ON`일 때만 빌드에 쓰이고, 기본값(OFF)에서는
SoundTouch 2.4.1 경로가 그대로다. 전환·검증 절차는 `docs/SIGNALSMITH_STRETCH.md` 참고.

## 고정한 출처

| 파일 | 원본 | 커밋 / 버전 | 받은 날 | SHA-256 |
| :--- | :--- | :--- | :--- | :--- |
| `signalsmith-stretch.h` | [Signalsmith-Audio/signalsmith-stretch](https://github.com/Signalsmith-Audio/signalsmith-stretch) `signalsmith-stretch.h` | `88061fd4eda56a2353c5d65c74aa3f4ccf76f9da` (헤더 `version = 1.3.2`) | 2027-01-02 | `1188667959ac19dd40c0a6abbce694e44705615ec4f0e8db8af0f1cfb4c5dea7` |
| `LICENSE.txt` | 같은 저장소 `LICENSE.txt` | 같은 커밋 | 2027-01-02 | `ee2ef82481ffb445ecdd4b3a4c1f82c0cddb2da8fe39d8e8dc384fffb3e7f06f` |
| `signalsmith-linear/linear.h` | [Signalsmith-Audio/linear](https://github.com/Signalsmith-Audio/linear) `linear.h` | 태그 `0.6.6` | 2027-01-02 | `bf0d23a37efd4d89e5baf2b2969374748f23690697a5158774feb0d00cf9502b` |
| `signalsmith-linear/fft.h` | 같은 저장소 `fft.h` | 태그 `0.6.6` | 2027-01-02 | `fb55f69ac14cdbac66b9c76053069ff63bc36d18af20d8c028b9acc0aad6516a` |
| `signalsmith-linear/stft.h` | 같은 저장소 `stft.h` | 태그 `0.6.6` | 2027-01-02 | `20f3695bb8d162cf4b3f1aacdca477f0c8a301ffebd6fec53b437e9ce623462b` |
| `signalsmith-linear/approx.h` | 같은 저장소 `approx.h` | 태그 `0.6.6` | 2027-01-02 | `bf6f703193253a241e7a80d44547bb73c383a9a1f1ebe1f7fefdcf3d234515bd` |
| `signalsmith-linear/LICENSE.txt` | 같은 저장소 `LICENSE.txt` | 태그 `0.6.6` | 2027-01-02 | `072b5e9eb5b22880bdf6256324654cf3ce53dba828edb911921121e1be09d9c3` |

- `signalsmith-stretch.h`는 `#include "signalsmith-linear/stft.h"`를 포함한다(같은 폴더 기준 상대 경로).
- `signalsmith-linear`의 가속 플랫폼 헤더(`platform/fft-*.h` — XSIMD·Accelerate·IPP·PFFFT)는 넣지 않았다.
  기본 이식 FFT로 충분하고, 쓰려면 해당 매크로와 파일을 따로 추가해야 한다.
- 원본 파일은 수정하지 않았다.

## 라이선스 고지

- **signalsmith-stretch** — MIT License, Copyright (c) 2022 Geraint Luff / Signalsmith Audio Ltd.
  전문은 `LICENSE.txt`.
- **signalsmith-linear** — MIT License, Copyright (c) 2025 Signalsmith Audio.
  전문은 `signalsmith-linear/LICENSE.txt`.
- MIT는 이 저장소의 GPL-3.0과 호환된다(저작권 고지 유지). 앱 안 라이선스 화면
  (`app/lib/licenses.dart`)에도 고지를 올렸다.
