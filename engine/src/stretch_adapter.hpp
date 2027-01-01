// Adaptador del estirador (tempo y tono) que usa Mixer.
//
//   - Por defecto: SoundTouch 2.4.1 (LGPL-2.1, enlace estático) — el camino de siempre, idéntico.
//   - Con OPENSTEMS_USE_SIGNALSMITH_STRETCH=1 (CMake: USE_SIGNALSMITH_STRETCH=ON):
//     signalsmith-stretch (MIT, encabezado de third_party/signalsmith-stretch/).
//     Ojo: esa rama está preparada pero NO compilada ni medida todavía (en este entorno no hay
//     compilador C++/NDK). Antes de activarla: docs/SIGNALSMITH_STRETCH.md.
#pragma once

namespace openstems {

class Stretcher {
 public:
  Stretcher();
  ~Stretcher();
  Stretcher(const Stretcher&) = delete;
  Stretcher& operator=(const Stretcher&) = delete;

  void setSampleRate(int rate);
  void setChannels(int channels);
  void setTempo(float tempo);              // 1 = original (kMinTempo..kMaxTempo de Mixer)
  void setPitchSemiTones(float semitones); // ±kMaxPitch
  // Muestras intercaladas estéreo (float), como las usa Mixer.
  void putSamples(const float* interleaved, int frames);
  void flush();
  // Devuelve los frames que de verdad puso en [interleaved] (menos que [frames] al acabarse).
  int receiveSamples(float* interleaved, int frames);
  int numSamples() const;             // frames listos para sacar
  int numUnprocessedSamples() const;  // frames dentro, aún sin procesar
  void clear();

 private:
  struct Impl;
  Impl* impl_;
};

}  // namespace openstems
