// Implementación del adaptador del estirador. Ver stretch_adapter.hpp.
#include "stretch_adapter.hpp"

#ifndef OPENSTEMS_USE_SIGNALSMITH_STRETCH

// ---------------------------------------------------------------------------
// Por defecto: SoundTouch 2.4.1 (LGPL-2.1). Envoltorio fino sobre la API de
// siempre: mismas llamadas y mismos tipos que hacía Mixer antes del adaptador.
// ---------------------------------------------------------------------------
#include "SoundTouch.h"

namespace openstems {

struct Stretcher::Impl {
  soundtouch::SoundTouch st;
};

Stretcher::Stretcher() : impl_(new Impl()) {}
Stretcher::~Stretcher() { delete impl_; }

void Stretcher::setSampleRate(int rate) {
  impl_->st.setSampleRate(static_cast<uint32_t>(rate));
}
void Stretcher::setChannels(int channels) {
  impl_->st.setChannels(static_cast<uint32_t>(channels));
}
void Stretcher::setTempo(float tempo) { impl_->st.setTempo(static_cast<double>(tempo)); }
void Stretcher::setPitchSemiTones(float semitones) {
  impl_->st.setPitchSemiTones(static_cast<double>(semitones));
}
void Stretcher::putSamples(const float* interleaved, int frames) {
  impl_->st.putSamples(interleaved, static_cast<uint32_t>(frames));
}
void Stretcher::flush() { impl_->st.flush(); }
int Stretcher::receiveSamples(float* interleaved, int frames) {
  return static_cast<int>(impl_->st.receiveSamples(interleaved, static_cast<uint32_t>(frames)));
}
int Stretcher::numSamples() const { return static_cast<int>(impl_->st.numSamples()); }
int Stretcher::numUnprocessedSamples() const {
  return static_cast<int>(impl_->st.numUnprocessedSamples());
}
void Stretcher::clear() { impl_->st.clear(); }

}  // namespace openstems

#else

// ---------------------------------------------------------------------------
// USE_SIGNALSMITH_STRETCH=ON: signalsmith-stretch (MIT).
//
// PREPARADO, NO COMPILADO NI VERIFICADO. La cola de entrada/salida y el reparto
// entrada→salida (out = in / tempo) siguen la API del README (process, flush,
// reset, setTransposeSemitones). Queda por medir en dispositivo:
//   - la latencia (inputLatency/outputLatency) y el pre-roll tras seek/arranque,
//   - el salto de posición (heard_position) con numUnprocessedSamples,
//   - que process() no reserve memoria en el hilo de audio tras el calentamiento.
// ---------------------------------------------------------------------------
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>

#include "signalsmith-stretch.h"

namespace openstems {

namespace {
// Frames de entrada por bloque de proceso (el estirador trabaja por intervalos internos).
constexpr int kStep = 512;
}  // namespace

struct Stretcher::Impl {
  signalsmith::stretch::SignalsmithStretch<float> stretch;
  int rate = 44100;
  int channels = 2;
  float tempo = 1.0f;
  float pitch = 0.0f;
  bool ready = false;
  bool drained = false;  // ya se vació lo que quedaba dentro del procesador al final de la canción
  // Colas desintercaladas por canal, con cabeza de lectura.
  std::vector<float> in_l, in_r, out_l, out_r;
  std::size_t in_head = 0, out_head = 0;
  // Búferes de un bloque (solo se redimensionan al preparar o si cambia el tempo).
  std::vector<float> blk_in_l, blk_in_r, blk_out_l, blk_out_r;
  // Búferes para flush() del procesador (outputLatency() muestras), reservados en prepare().
  std::vector<float> flush_l, flush_r;

  double ratio() const { return double(tempo) > 0.01 ? double(tempo) : 1.0; }
  int in_available() const { return int(in_l.size() - in_head); }
  int out_available() const { return int(out_l.size() - out_head); }

  void compact_in() {
    if (in_head >= in_l.size()) {
      in_l.clear();
      in_r.clear();
      in_head = 0;
      return;
    }
    if (in_head >= std::size_t(kStep) * 8) {
      in_l.erase(in_l.begin(), in_l.begin() + std::ptrdiff_t(in_head));
      in_r.erase(in_r.begin(), in_r.begin() + std::ptrdiff_t(in_head));
      in_head = 0;
    }
  }

  void compact_out() {
    if (out_head >= out_l.size()) {
      out_l.clear();
      out_r.clear();
      out_head = 0;
      return;
    }
    if (out_head >= std::size_t(kStep) * 8) {
      out_l.erase(out_l.begin(), out_l.begin() + std::ptrdiff_t(out_head));
      out_r.erase(out_r.begin(), out_r.begin() + std::ptrdiff_t(out_head));
      out_head = 0;
    }
  }

  void prepare() {
    if (ready) return;
    stretch.presetDefault(channels, static_cast<float>(rate));
    stretch.setTransposeSemitones(pitch);
    blk_in_l.assign(std::size_t(kStep), 0.0f);
    blk_in_r.assign(std::size_t(kStep), 0.0f);
    blk_out_l.assign(std::size_t(kStep) * 3, 0.0f);
    blk_out_r.assign(std::size_t(kStep) * 3, 0.0f);
    // Búferes del vaciado final: hasta outputLatency() muestras de salida.
    const std::size_t flush_len = std::size_t(std::max(1, stretch.outputLatency()));
    flush_l.assign(flush_len, 0.0f);
    flush_r.assign(flush_len, 0.0f);
    // Reserva para que las colas no crezcan en el hilo de audio (incluye la cola del vaciado).
    in_l.reserve(std::size_t(kStep) * 16);
    in_r.reserve(std::size_t(kStep) * 16);
    out_l.reserve(std::size_t(kStep) * 64);
    out_r.reserve(std::size_t(kStep) * 64);
    in_head = 0;
    out_head = 0;
    in_l.clear();
    in_r.clear();
    out_l.clear();
    out_r.clear();
    drained = false;
    // Calienta los búferes internos con silencio (que el hilo de audio no reserve memoria).
    float* ins[2] = {blk_in_l.data(), blk_in_r.data()};
    float* outs[2] = {blk_out_l.data(), blk_out_r.data()};
    for (int i = 0; i < 4; ++i) stretch.process(ins, kStep, outs, kStep);
    stretch.reset();
    ready = true;
  }

  // Procesa [frames] de la cola de entrada (hasta kStep) y encola la salida.
  void process_block(int frames) {
    if (frames <= 0) return;
    const int safe = std::min(frames, kStep);
    const int out_frames = std::clamp(int(std::lround(double(safe) / ratio())), 1, kStep * 3);
    while (int(blk_out_l.size()) < out_frames) {
      blk_out_l.resize(std::size_t(out_frames));
      blk_out_r.resize(std::size_t(out_frames));
    }
    for (int i = 0; i < safe; ++i) {
      blk_in_l[std::size_t(i)] = in_l[in_head + std::size_t(i)];
      blk_in_r[std::size_t(i)] = in_r[in_head + std::size_t(i)];
    }
    float* ins[2] = {blk_in_l.data(), blk_in_r.data()};
    float* outs[2] = {blk_out_l.data(), blk_out_r.data()};
    stretch.process(ins, safe, outs, out_frames);
    out_l.insert(out_l.end(), blk_out_l.begin(), blk_out_l.begin() + out_frames);
    out_r.insert(out_r.end(), blk_out_r.begin(), blk_out_r.begin() + out_frames);
    in_head += std::size_t(safe);
    compact_in();
  }

  // Saca lo que aún queda retenido dentro de SignalsmithStretch al final de la canción.
  // Según su README: primero se le dan inputLatency() muestras de silencio para que su
  // tiempo de proceso llegue al final de la entrada, y después se leen outputLatency()
  // muestras con flush() (la cola que todavía estaba en su ventana de síntesis).
  void drain_processor() {
    if (drained || !ready) return;
    drained = true;
    // 1) Silencio de cola, en bloques de kStep, hasta cubrir la latencia de entrada.
    int remaining = std::max(0, stretch.inputLatency());
    while (remaining > 0) {
      const int n = std::min(remaining, kStep);
      const int out_frames = std::clamp(int(std::lround(double(n) / ratio())), 1, kStep * 3);
      while (int(blk_out_l.size()) < out_frames) {
        blk_out_l.resize(std::size_t(out_frames));
        blk_out_r.resize(std::size_t(out_frames));
      }
      std::fill(blk_in_l.begin(), blk_in_l.end(), 0.0f);
      std::fill(blk_in_r.begin(), blk_in_r.end(), 0.0f);
      float* ins[2] = {blk_in_l.data(), blk_in_r.data()};
      float* outs[2] = {blk_out_l.data(), blk_out_r.data()};
      stretch.process(ins, n, outs, out_frames);
      out_l.insert(out_l.end(), blk_out_l.begin(), blk_out_l.begin() + out_frames);
      out_r.insert(out_r.end(), blk_out_r.begin(), blk_out_r.begin() + out_frames);
      remaining -= n;
    }
    // 2) flush(): la salida retenida en la síntesis. Los búferes ya están dimensionados en
    // prepare(); si acaso cambiaran, se redimensionan aquí.
    const int tail = std::max(1, stretch.outputLatency());
    if (int(flush_l.size()) < tail) {
      flush_l.resize(std::size_t(tail), 0.0f);
      flush_r.resize(std::size_t(tail), 0.0f);
    }
    float* outs[2] = {flush_l.data(), flush_r.data()};
    stretch.flush(outs, tail);
    out_l.insert(out_l.end(), flush_l.begin(), flush_l.begin() + tail);
    out_r.insert(out_r.end(), flush_r.begin(), flush_r.begin() + tail);
  }
};

Stretcher::Stretcher() : impl_(new Impl()) {}
Stretcher::~Stretcher() { delete impl_; }

void Stretcher::setSampleRate(int rate) {
  Impl& d = *impl_;
  d.rate = rate;
  d.ready = false;
  d.prepare();
}
void Stretcher::setChannels(int channels) {
  Impl& d = *impl_;
  d.channels = channels;
  d.ready = false;
  d.prepare();
}
void Stretcher::setTempo(float tempo) {
  Impl& d = *impl_;
  d.tempo = std::clamp(tempo, 0.5f, 1.5f);
}
void Stretcher::setPitchSemiTones(float semitones) {
  Impl& d = *impl_;
  d.pitch = semitones;
  if (d.ready) d.stretch.setTransposeSemitones(semitones);
}
void Stretcher::putSamples(const float* interleaved, int frames) {
  Impl& d = *impl_;
  if (!d.ready) d.prepare();
  for (int i = 0; i < frames; ++i) {
    d.in_l.push_back(interleaved[2 * i]);
    d.in_r.push_back(interleaved[2 * i + 1]);
  }
  while (d.in_available() >= kStep) d.process_block(kStep);
}
void Stretcher::flush() {
  Impl& d = *impl_;
  if (!d.ready) return;
  while (d.in_available() > 0) d.process_block(std::min(kStep, d.in_available()));
  // El procesador retiene todavía outputLatency() muestras dentro: se vacían a la cola.
  d.drain_processor();
}
int Stretcher::receiveSamples(float* interleaved, int frames) {
  Impl& d = *impl_;
  const int have = std::min(frames, d.out_available());
  for (int i = 0; i < have; ++i) {
    interleaved[2 * i] = d.out_l[d.out_head + std::size_t(i)];
    interleaved[2 * i + 1] = d.out_r[d.out_head + std::size_t(i)];
  }
  d.out_head += std::size_t(have);
  d.compact_out();
  return have;
}
int Stretcher::numSamples() const { return impl_->out_available(); }
int Stretcher::numUnprocessedSamples() const { return impl_->in_available(); }
void Stretcher::clear() {
  Impl& d = *impl_;
  if (d.ready) d.stretch.reset();
  d.in_l.clear();
  d.in_r.clear();
  d.out_l.clear();
  d.out_r.clear();
  d.in_head = 0;
  d.out_head = 0;
  d.drained = false;
}

}  // namespace openstems

#endif  // OPENSTEMS_USE_SIGNALSMITH_STRETCH
