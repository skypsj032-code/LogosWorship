# LogosWorship (로고스 워십)

**예배 반주(MR) · 멀티트랙 라이브 플레이어** — 예배팀을 위한 안드로이드 앱

> **이 저장소는 [arielwanted/stemo](https://github.com/arielwanted/stemo)의 GPL-3.0 포크입니다.**
> 원작의 코드·네이티브 엔진·라이선스 고지는 그대로 보존합니다
> ([LICENSE](LICENSE), [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md), [MODEL_CARDS.md](MODEL_CARDS.md)).
> 원작자는 이름 “Stemo”와 원작 아이콘에 대한 권리를 보유합니다. 이 포크는 다른 이름
> **LogosWorship(로고스 워십)** 을 사용하며, 새 아이콘은 추후 단계(1-2)에서 제작할 예정입니다
> (지금은 원작 아이콘 리소스가 그대로 남아 있습니다).

## 이 앱은

예배 반주(MR)를 연습실과 무대에서 다루기 위한 **멀티트랙 · 반주 라이브 플레이어**입니다.
“보컬을 없애는 앱”이라기보다, **반주를 고르고 · 한 손으로 구성을 바꾸고 · 이어폰과 회중에 따로 내보내는 것**에 초점을 둡니다.

### 1단계로 더한 것

- **한국어 지원** — 기기 언어가 한국어면 자동으로 한국어를 쓰고, 설정 → 언어에서 `자동 / 한국어 / Español / English` 를 고를 수 있습니다.
  기존 스페인어·영어 문구도 그대로 동작합니다.
- **LogosWorship(로고스 워십) 브랜딩** — 앱 이름, 라이선스 화면, 안드로이드 런처 라벨, 소개 문구.
  패키지 ID(`applicationId`)와 코드상 패키지 이름(`open_stems`)은 기존 빌드·네이티브(JNI) 연동을 깨지 않도록 그대로 두었습니다.
- **원터치 예배 프리셋 4종** (믹스 화면 위 칩):
  - **풀밴드** — 모든 반주 트랙을 기본 볼륨(100 %)으로 켜고 보컬은 끕니다.
  - **미디엄** — 드럼을 70 %, 기타를 65 %, 그 외(4트랙 곡의 기타·패드 등)를 85 %로 낮춘 중간 세기의 반주.
  - **건반+기타** — 드럼·베이스는 끄고 건반·기타·그 외 반주만 켭니다.
  - **건반만** — 피아노·건반만 잔잔하게. 건반 트랙이 있는 곡(6트랙 또는 건반 트랙이 있는 멀티트랙)에서만 켜집니다.
  - 4트랙/6트랙으로 나눈 곡은 물론, 이름이 자유로운 **멀티트랙 시퀀스**도 트랙 이름(`보컬/vocal/vox`, `드럼/drum/kick`, `베이스/bass`, `기타/guitar`, `건반/piano/keys`, `그 외`)으로 자동 인식합니다.
  - **클릭·가이드 보호**: 클릭·메트로놈·가이드·카운트 트랙은 어떤 프리셋도 켜거나 끄지 않으며, 회중 출력(오른쪽)에는 절대 나가지 않습니다.

### 원작의 기능 (그대로 유지)

- 곡을 **4트랙**(보컬·드럼·베이스·그 외) 또는 **전체 모드에서 6트랙**(기타·피아노 추가)으로 **휴대폰 안에서** 분리합니다(HTDemucs).
- 트랙별 음소거 / 솔로 / 볼륨, **속도**와 **키**를 따로 조절, 구간 반복, 실제 박자를 따라가는 메트로놈.
- **분할 출력**: 왼쪽(이어폰)에 클릭, 오른쪽(회중)은 모노이고 클릭 없음. 트랙마다 좌우 레벨을 따로 조절.
- **멀티트랙 시퀀스**(2~32트랙): 한 곡의 트랙 폴더를 열어 이름과 믹스를 그대로 재생. 클릭·가이드 트랙은 회중 쪽이 0에서 시작합니다.
- 곡마다 **믹스 저장**, 코드·코드 다이어그램·가사, **WAV 내보내기**(믹스 또는 트랙별).
- 나눈 곡을 폴더에서 바로 열기, 분리 전 메모리·공간 경고. 모든 처리는 기기 안에서, 서버·계정·광고 없음.

### 분리 품질 모드 (한국어 UI 표기)

| 모드 | 하는 일 |
|---|---|
| 빠름 (Rápida) | 작은 int8 모델: 약 13 % 빠르고 차이는 거의 없음 |
| 보통 (Normal, 기본) | HTDemucs, 4트랙 |
| 전체 (Completo) | HTDemucs 후 HTDemucs 6s를 “그 외”에 적용: 6트랙 |

## English summary

LogosWorship is a GPL-3.0 fork of [arielwanted/stemo](https://github.com/arielwanted/stemo), repositioned as a **worship backing-track (MR) and live multitrack player**. Phase 1 adds full Korean localisation (auto-detected from the device language, switchable in Settings), LogosWorship branding, and four one-tap worship presets on the mixer — **Full band**, **Medium** (drums and guitar turned down), **Keys + guitar** (drums and bass off) and **Keys only** (available when the song has a keys track). Presets never turn click or guide tracks on, and those tracks never reach the audience output. The original stem-separation engine and all original features remain, and the original attribution and licence notices are kept intact. The original author reserves the name “Stemo” and its icon; this fork uses the name LogosWorship, and a new icon is planned for a later phase.

## 요구 사항과 모델

- 대상: **중상급 안드로이드 휴대폰**(Android 8.0 이상, arm64). 권장 RAM 8 GB, 최소 6 GB.
- **저장 공간**: APK 약 120 MB. AI 모델은 APK에 넣지 않고 앱 안에서 내려받습니다(설정 → 모델). 모델마다 43~190 MB, 전부 약 470 MB이며, 내려받기 재개와 SHA-256 지문 확인을 지원합니다. 자세한 내용은 [MODEL_CARDS.md](MODEL_CARDS.md)(스페인어).
- 나눈 곡은 추가 공간을 씁니다. 성능이 낮은 휴대폰에서는 분리가 매우 오래 걸리거나 되지 않을 수 있습니다.

## 빌드하기

Linux, Flutter 3.47.7, Android SDK와 NDK `28.2.13676358`, CMake `3.22.1` 이 필요합니다.

```bash
for dep in ort soundtouch chordino whisper; do bash engine/tools/fetch_$dep.sh; done
bash engine/tools/build_android.sh arm64-v8a x86_64
bash engine/tools/copy_jnilibs.sh
cd app && flutter build apk --release
```

릴리스 서명은 `app/android/key.properties`(git 밖)를 만듭니다.

검사:

```bash
cd app
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

### 모델 내보내기

```bash
cd models/export
uv venv && uv pip install -r requirements.lock.txt
.venv/bin/python export_htdemucs.py                 # creates and verifies ../weights/htdemucs.onnx
.venv/bin/python quantize_htdemucs.py SONG.mp3      # fp16w / int8_matmul variants
```

가중치는 커밋하지 않는 `models/weights/`에 만들어집니다.

## 저장소 구조

```
app/             Flutter 앱
engine/          네이티브 C++ 엔진 (audio, STFT, inference)
models/export/   모델을 내보내고 양자화하는 Python 스크립트
docs/            문서와 원작 스크린샷
```

## 라이선스와 원작 출처

- 원작: **[arielwanted/stemo](https://github.com/arielwanted/stemo)** — GPL-3.0. 이 저장소는 그 포크입니다.
- 라이선스 전문: [LICENSE](LICENSE) (GPL-3.0). 제3자 라이브러리와 모델 고지: [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
- 원작의 기여·보안·개인정보 문서: [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · [원작 개인정보 처리방침](https://doc-hosting.flycricket.io/stemo/fbfd67a0-71f8-47da-ae33-7407fced4ac3/privacy)

**Name and icon.** The GPL-3.0 covers the code. It does not grant rights to the name “Stemo” or its icon, which are reserved. If you distribute a modified version or your own build of this app, use a different name and icon, and do not suggest that it is the official app or that its author endorses it.
