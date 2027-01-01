import 'i18n.dart';

import 'package:flutter/foundation.dart';

const _mit =
    'Permission is hereby granted, free of charge, to any person obtaining a copy of this software and '
    'associated files (the "Software"), to deal in the Software without restriction, including without '
    'limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies '
    'of the Software, subject to the following conditions: the copyright notice and this permission notice '
    'shall be included in all copies or substantial portions of the Software.\n\n'
    'THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT '
    'LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. '
    'IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY.';

String _src(String url) => tr(
  'Código fuente y texto completo de la licencia: $url',
  'Source code and full license text: $url',
  '소스 코드와 라이선스 전문: $url',
);

/// Avisos de los componentes nativos y de los modelos, que Flutter no ve por sí solo.
void registerNativeLicenses() {
  LicenseRegistry.addLicense(() async* {
    // Se crean al abrir la página, con el idioma elegido en ese momento.
    final items = <(String, String)>[
      (
        tr(
          'HTDemucs / Demucs (Meta) · modelo de separación',
          'HTDemucs / Demucs (Meta) · separation model',
          'HTDemucs / Demucs (Meta) · 트랙 분리 모델',
        ),
        'MIT License.\n\n$_mit\n\n'
            'https://github.com/facebookresearch/demucs',
      ),
      (
        tr(
          'Beat This! (CPJKU, JKU Linz) · pulsos y compases',
          'Beat This! (CPJKU, JKU Linz) · beats and bars',
          'Beat This! (CPJKU, JKU Linz) · 박자와 마디',
        ),
        'MIT License.\n\n$_mit\n\nhttps://github.com/CPJKU/beat_this',
      ),
      (
        'ONNX Runtime (Microsoft)',
        'MIT License.\n\n$_mit\n\nhttps://github.com/microsoft/onnxruntime',
      ),
      (
        tr(
          'whisper.cpp / ggml y modelo Whisper (OpenAI) · letra',
          'whisper.cpp / ggml and Whisper model (OpenAI) · lyrics',
          'whisper.cpp / ggml 및 Whisper 모델 (OpenAI) · 가사',
        ),
        'MIT License.\n\n$_mit\n\n'
            'https://github.com/ggml-org/whisper.cpp\nhttps://github.com/openai/whisper',
      ),
      (
        tr(
          'SoundTouch · tempo y tono',
          'SoundTouch · tempo and pitch',
          'SoundTouch · 속도와 키',
        ),
        tr(
          'GNU Lesser General Public License v2.1. Enlazado de forma estática; '
              'LogosWorship es GPL-3.0 y publica todo su código, de modo que puede recompilarse con otra '
              'versión de SoundTouch.\n\n${_src('https://codeberg.org/soundtouch/soundtouch')}',
          'GNU Lesser General Public License v2.1. Statically linked; LogosWorship is GPL-3.0 and publishes all its code, so it can be rebuilt with another version of SoundTouch.\n\n${_src('https://codeberg.org/soundtouch/soundtouch')}',
          'GNU Lesser General Public License v2.1. 정적 링크됨. LogosWorship은 GPL-3.0이며 모든 소스를 공개하므로 다른 버전의 SoundTouch로 다시 빌드할 수 있어요.\n\n${_src('https://codeberg.org/soundtouch/soundtouch')}',
        ),
      ),
      (
        tr(
          'Chordino / NNLS-Chroma (Matthias Mauch, QMUL) · acordes',
          'Chordino / NNLS-Chroma (Matthias Mauch, QMUL) · chords',
          'Chordino / NNLS-Chroma (Matthias Mauch, QMUL) · 코드',
        ),
        tr(
          'GNU General Public License v2 o posterior.\n\n'
              '${_src('https://github.com/c4dm/nnls-chroma')}\n'
              'Parche aplicado: engine/tools/patches/nnls-chroma-sin-boost.patch en el repositorio de LogosWorship.',
          'GNU General Public License v2 or later.\n\n${_src('https://github.com/c4dm/nnls-chroma')}\nPatch applied: engine/tools/patches/nnls-chroma-sin-boost.patch in the LogosWorship repository.',
          'GNU General Public License v2 또는 그 이후.\n\n'
              '${_src('https://github.com/c4dm/nnls-chroma')}\n'
              '적용한 패치: LogosWorship 저장소의 engine/tools/patches/nnls-chroma-sin-boost.patch',
        ),
      ),
      (
        'Vamp Plugin SDK (Chris Cannam, QMUL)',
        tr(
          'Licencia tipo MIT con aviso propio de QMUL; no se usan los nombres de QMUL ni de '
              'Chris Cannam para promocionar esta aplicación.\n\n'
              'https://github.com/vamp-plugins/vamp-plugin-sdk',
          'MIT-style license with QMUL\'s own notice; the names of QMUL and Chris Cannam are not used to promote this app.\n\nhttps://github.com/vamp-plugins/vamp-plugin-sdk',
          'QMUL 자체 고지가 붙은 MIT 형식 라이선스. QMUL과 Chris Cannam의 이름은 이 앱을 홍보하는 데 쓰지 않습니다.\n\nhttps://github.com/vamp-plugins/vamp-plugin-sdk',
        ),
      ),
      (
        tr(
          'signalsmith-stretch · estirador de tempo y tono (opcional)',
          'signalsmith-stretch · tempo and pitch stretcher (optional)',
          'signalsmith-stretch · 속도·키 스트레처(선택)',
        ),
        'MIT License.\n\n$_mit\n\n'
            'https://github.com/Signalsmith-Audio/signalsmith-stretch\n'
            'https://github.com/Signalsmith-Audio/linear\n'
            'engine/third_party/signalsmith-stretch/ (USE_SIGNALSMITH_STRETCH=ON)',
      ),
      (
        tr(
          'marcuspee/string-pads (GPL-3.0) · diseño del pad de adoración',
          'marcuspee/string-pads (GPL-3.0) · worship pad design',
          'marcuspee/string-pads (GPL-3.0) · 워십 패드 설계',
        ),
        tr(
          'GNU General Public License v3.0. La síntesis del pad de adoración (12 teclas, sin muestras) está portada de este proyecto; LogosWorship es GPL-3.0.\n\n${_src('https://github.com/marcuspee/string-pads')}',
          'GNU General Public License v3.0. The worship pad synthesis (12 keys, no samples) is ported from this project; LogosWorship is GPL-3.0.\n\n${_src('https://github.com/marcuspee/string-pads')}',
          'GNU General Public License v3.0. 워십 패드 합성(12키, 샘플 없음)을 이 프로젝트에서 이식했어요. LogosWorship은 GPL-3.0입니다.\n\n${_src('https://github.com/marcuspee/string-pads')}',
        ),
      ),
    ];
    for (final (title, text) in items) {
      yield LicenseEntryWithLineBreaks([title], text);
    }
  });
}
