// Pad de adoración de 12 teclas (C..B) — sintetizador de cuerdas sin muestras (GPL-3.0).
//
// Porte a C++ del diseño de marcuspee/string-pads (index.html, GPL-3.0):
//   https://github.com/marcuspee/string-pads — commit 437e37af3150ac228977aa5f2e2023d9b964e784
//   (2026-12-24). El original es Web Audio; aquí se reescribe para el motor de LogosWorship
//   con las MISMAS fórmulas que app/lib/engine/worship_pad.dart:
//     - 4 secciones de cuerdas × osciladores desafinados = 13 voces por tecla (C3 = 130.81 Hz),
//     - onda periódica cálida (armónicos n^-1.55, corte extra sobre el 12),
//     - Tone (corte 300 Hz..~12.5 kHz, air/rasp), Motion (LFO de filtro, trémolo, deriva),
//     - crossfade de potencia constante (equal-power) al cambiar de tecla (3.5 s),
//     - fade-out de 4 s con la curva de liberación del original (k = 4.5),
//     - coro de 3 delays, reverberación de sala oscura, compresor.
//
// ESTADO: conectado a Mixer (bus propio, ver mixer.cpp) y a la API C (os_player_*_pad_*),
// pero todavía SIN COMPILAR ni verificar: en el entorno de este cambio no había compilador C++
// ni NDK. Solo se compila con -DOPENSTEMS_ENABLE_WORSHIP_PAD=ON (ver engine/CMakeLists.txt y
// docs/WORSHIP_PAD.md); con OFF quedan estubs no-op en Mixer y en la API C.
//
// Reglas del hilo de audio: render() no reserva memoria ni toma candados. Los métodos de
// control solo escriben atómicos; prepare() reserva todo y se llama antes de abrir el audio.
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace openstems {

class WorshipPadEngine {
 public:
  static constexpr int kRate = 44100;
  static constexpr int kKeys = 12;           // C=0 .. B=11
  static constexpr double kBaseHz = 130.81;  // C3
  static constexpr float kCrossfadeSec = 3.5f;
  static constexpr float kFadeOutSec = 4.0f;
  static constexpr double kReleaseK = 4.5;

  WorshipPadEngine();
  ~WorshipPadEngine();
  WorshipPadEngine(const WorshipPadEngine&) = delete;
  WorshipPadEngine& operator=(const WorshipPadEngine&) = delete;

  // --- Control (cualquier hilo; solo atómicos) ---
  void setEnabled(bool on);
  void setKey(int key);  // 0..11
  void setParams(float tone01, float motion01, float volume01);
  // Últimos valores pedidos (para cambiar uno solo sin pisar los otros dos).
  float tone() const { return tone_req_.load(std::memory_order_relaxed); }
  float motion() const { return motion_req_.load(std::memory_order_relaxed); }
  float volume() const { return volume_req_.load(std::memory_order_relaxed); }
  void setKeepOnStop(bool keep);
  void setFadeOutSec(float sec);
  void setCrossfadeSec(float sec);
  void onTransportPlay();   // la canción arranca
  void onTransportStop();   // pausa/ment: mantiene (keep) o hace fade-out
  // ¿Está sonando o desvaneciéndose? Lo actualiza render() (hilo de audio). Sirve para saber
  // si la salida de audio debe seguir abierta tras pausar (Keep Pad / fade-out en curso).
  bool active() const { return active_.load(std::memory_order_relaxed) != 0; }

  // --- Audio ---
  // Fuera del hilo de audio: dimensiona búferes y calienta la tabla.
  void prepare(int sampleRate = kRate);
  // Silencio inmediato (corte de emergencia / cambio de pista). No reserva memoria.
  void reset();
  // Hilo de audio: SUMA el pad estéreo intercalado en out[2 * frames].
  void render(float* out, int frames);

 private:
  static constexpr int kVoices = 13;
  static constexpr int kWaveSize = 2048;

  // Coeficientes de un biquad.
  struct Biquad {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  };

  // Estado de un biquad en UN canal (forma directa II traspuesta).
  struct BiquadState {
    double z1 = 0, z2 = 0;
    double process(const Biquad& c, double x) {
      const double y = c.b0 * x + z1;
      z1 = c.b1 * x - c.a1 * y + z2;
      z2 = c.b2 * x - c.a2 * y;
      return y;
    }
    void clear() { z1 = z2 = 0; }
  };

  // Filtro estéreo: los dos canales comparten coeficientes pero cada uno lleva su propio
  // estado (z1/z2). Con un solo estado, la salida derecha consumiría el estado que dejó la
  // izquierda y los dos canales quedarían mezclados.
  struct StereoBiquad {
    Biquad coeffs;
    BiquadState l, r;
    double process_l(double x) { return l.process(coeffs, x); }
    double process_r(double x) { return r.process(coeffs, x); }
    void clear() {
      l.clear();
      r.clear();
    }
  };

  // Una tecla que suena: 13 fases, vibrato, deriva, ruido de arco y ataque suave.
  struct Layer {
    bool alive = false;
    bool soft_attack = true;  // true: sube con el ataque suave; false: entra por crossfade
    int key = 0;
    double root = kBaseHz;
    double base_freq[kVoices] = {};
    double phase[kVoices] = {};
    double vib_phase = 0;
    double vib_rate = 5.3;  // Hz (5.1..5.6 en el original)
    double drift_phase[3] = {};
    double age = 0;  // segundos desde que empezó a sonar
    // Ruido filtrado (pasabanda de paso variable) para el "bow" (arco).
    std::uint32_t rng = 1;
    double noise_band = 0;
    double noise_low = 0;
    double noise_hz = 0;
  };

  enum class Phase { kOff, kSounding, kCrossfading, kFadingOut };

  void prepare_impl(int rate);
  void apply_requests();
  void apply_enabled(bool on);
  void apply_key(int next);
  void apply_transport(bool playing);
  void start_layer(Layer& l, int key, bool soft);
  void update_coefficients(double tone, double motion);
  void render_layer(Layer& l, double gain, double& l_out, double& r_out);

  // --- Atómicos de control ---
  std::atomic<int> active_{0};
  std::atomic<unsigned> enabled_seq_{0};
  std::atomic<int> enabled_val_{0};
  std::atomic<unsigned> transport_seq_{0};
  std::atomic<int> transport_val_{0};
  std::atomic<int> key_req_{-1};
  std::atomic<float> tone_req_{0.55f};
  std::atomic<float> motion_req_{0.35f};
  std::atomic<float> volume_req_{0.8f};
  std::atomic<int> keep_req_{0};
  std::atomic<float> fade_out_req_{kFadeOutSec};
  std::atomic<float> crossfade_req_{kCrossfadeSec};

  // --- Solo hilo de audio ---
  int rate_ = kRate;
  bool prepared_ = false;
  Phase phase_ = Phase::kOff;
  bool enabled_ = false;
  bool held_ = false;
  int key_ = 0;
  double progress_ = 0;  // 0..1 crossfade o fade-out
  double fade_sec_ = kFadeOutSec;
  double xf_sec_ = kCrossfadeSec;
  bool keep_ = false;
  unsigned enabled_seen_ = 0;
  unsigned transport_seen_ = 0;
  Layer cur_, old_;
  double tone_ = 0.55, motion_ = 0.35, volume_ = 0.8;
  double lfo_phase_ = 0, am_phase_ = 0;
  double am_rate_ = 0.09;
  // Filtros del bus (Tone) + cuerpo + aire + filtro de la reverberación. Cada uno con
  // estado independiente por canal.
  StereoBiquad hp_, lp1_, lp2_, body_, rasp_, air_, wet_tone_l_, wet_tone_r_;
  // Coro: 3 delays con LFO propio y panorama (3 regiones en un búfer circular).
  double chorus_ms_[3] = {12, 19, 26};
  double chorus_rate_[3] = {0.55, 0.81, 1.07};
  double chorus_pan_[3] = {-0.7, 0, 0.7};
  double chorus_phase_[3] = {};
  std::vector<float> chorus_l_, chorus_r_;
  std::size_t chorus_stride_ = 0;
  std::size_t chorus_pos_ = 0;
  // Reverberación: predelay 35 ms, 4 peines realimentados + 2 pasa-todo por canal.
  double pre_ms_ = 35.0;
  double comb_ms_[4] = {29.7, 37.1, 41.1, 43.7};
  double allpass_ms_[2] = {5.0, 1.7};
  double comb_gain_[4] = {};
  std::vector<float> pre_l_, pre_r_;
  std::vector<float> comb_l_[4], comb_r_[4], ap_l_[2], ap_r_[2];
  std::size_t pre_len_ = 0;
  std::size_t pre_pos_ = 0;
  std::size_t comb_pos_l_[4] = {}, comb_pos_r_[4] = {};
  std::size_t ap_pos_l_[2] = {}, ap_pos_r_[2] = {};
  // Compresor (umbral -14 dB, razón 3, ataque 30 ms, liberación 400 ms).
  double comp_env_ = 0;
  // Tabla de onda cálida (armónicos 1..39).
  std::vector<float> wave_;
};

}  // namespace openstems
