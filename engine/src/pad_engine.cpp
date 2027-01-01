// Implementación del pad de adoración de 12 teclas. Ver pad_engine.hpp.
// Porte de marcuspee/string-pads (GPL-3.0). SIN COMPILAR en este entorno todavía.
#include "pad_engine.hpp"

#include <algorithm>
#include <cmath>

namespace openstems {

namespace {

constexpr double kPi = 3.14159265358979323846;

// Secciones del original: {múltiplo del root, cuántas voces, desafinados en cents, amplitud, pan}
// (cello 30 %, viola 35 %, violín 2.º 20 %, violín 1.º 15 %). En total 13 osciladores.
struct Section {
  double multiple;
  int count;
  double cents[4];
  double amp;
  double pan;
};
constexpr Section kSections[4] = {
    {0.5, 3, {-7, 0, 6, 0}, 0.0674, -0.15},
    {1.0, 4, {-11, -4, 4, 12}, 0.059, -0.35},
    {1.5, 3, {-6, 2, 8, 0}, 0.0449, 0.35},
    {2.0, 3, {-9, -1, 7, 0}, 0.0337, 0.5},
};
constexpr int kHarmonics = 39;
constexpr double kDriftHz[3] = {0.07, 0.11, 0.17};
constexpr double kReverbRt60 = 4.8;

double clamp01(double v) {
  if (std::isnan(v)) return 0.0;
  return v < 0.0 ? 0.0 : v > 1.0 ? 1.0 : v;
}

// Curvas iguales a PadCurves de app/lib/engine/worship_pad.dart.
double fade_in(double t) {
  t = clamp01(t);
  if (t <= 0.0) return 0.0;
  if (t >= 1.0) return 1.0;
  return std::sin(t * kPi * 0.5);
}
double fade_out(double t) {
  t = clamp01(t);
  if (t <= 0.0) return 1.0;
  if (t >= 1.0) return 0.0;
  return std::cos(t * kPi * 0.5);
}
double release_curve(double t) {
  t = clamp01(t);
  if (t <= 0.0) return 1.0;
  if (t >= 1.0) return 0.0;
  const double e = std::exp(-WorshipPadEngine::kReleaseK);
  return std::exp(-WorshipPadEngine::kReleaseK * t) - e * t;
}

}  // namespace

WorshipPadEngine::WorshipPadEngine() { prepare_impl(kRate); }
WorshipPadEngine::~WorshipPadEngine() = default;

// ---------------------------------------------------------------------------
// Control (cualquier hilo)
// ---------------------------------------------------------------------------
void WorshipPadEngine::setEnabled(bool on) {
  enabled_val_.store(on ? 1 : 0, std::memory_order_relaxed);
  enabled_seq_.fetch_add(1, std::memory_order_release);
}
void WorshipPadEngine::setKey(int key) {
  if (key < 0 || key >= kKeys) return;
  key_req_.store(key, std::memory_order_release);
}
void WorshipPadEngine::setParams(float tone01, float motion01, float volume01) {
  tone_req_.store(float(clamp01(double(tone01))), std::memory_order_relaxed);
  motion_req_.store(float(clamp01(double(motion01))), std::memory_order_relaxed);
  volume_req_.store(float(clamp01(double(volume01))), std::memory_order_relaxed);
}
void WorshipPadEngine::setKeepOnStop(bool keep) {
  keep_req_.store(keep ? 1 : 0, std::memory_order_relaxed);
}
void WorshipPadEngine::setFadeOutSec(float sec) {
  if (std::isnan(sec)) return;
  fade_out_req_.store(std::clamp(sec, 0.0f, 30.0f), std::memory_order_relaxed);
}
void WorshipPadEngine::setCrossfadeSec(float sec) {
  if (std::isnan(sec)) return;
  crossfade_req_.store(std::clamp(sec, 0.0f, 15.0f), std::memory_order_relaxed);
}
void WorshipPadEngine::onTransportPlay() {
  transport_val_.store(1, std::memory_order_relaxed);
  transport_seq_.fetch_add(1, std::memory_order_release);
}
void WorshipPadEngine::onTransportStop() {
  transport_val_.store(0, std::memory_order_relaxed);
  transport_seq_.fetch_add(1, std::memory_order_release);
}

// ---------------------------------------------------------------------------
// Preparación
// ---------------------------------------------------------------------------
void WorshipPadEngine::prepare(int sampleRate) { prepare_impl(sampleRate); }

void WorshipPadEngine::prepare_impl(int rate) {
  rate_ = std::clamp(rate, 8000, 192000);
  const double fs = double(rate_);

  // Onda cálida: suma de armónicos n^-1.55 (corte extra sobre el 12), normalizada a pico 1.
  wave_.assign(kWaveSize, 0.0f);
  std::vector<double> raw(std::size_t(kWaveSize), 0.0);
  double peak = 0.0;
  for (int i = 0; i < kWaveSize; ++i) {
    const double x = double(i) / double(kWaveSize);
    double sum = 0.0;
    for (int n = 1; n <= kHarmonics; ++n) {
      double a = std::pow(double(n), -1.55);
      if (n > 12) a *= std::exp(-double(n - 12) / 8.0);
      sum += a * std::sin(2.0 * kPi * double(n) * x);
    }
    raw[std::size_t(i)] = sum;
    peak = std::max(peak, std::fabs(sum));
  }
  if (peak > 0.0) {
    for (int i = 0; i < kWaveSize; ++i) wave_[std::size_t(i)] = float(raw[std::size_t(i)] / peak);
  }

  // Coro: 3 delays de hasta 50 ms (12/19/26 ms + 2.2 ms de LFO).
  chorus_stride_ = std::size_t(fs * 0.05) + 2;
  chorus_l_.assign(chorus_stride_ * 3, 0.0f);
  chorus_r_.assign(chorus_stride_ * 3, 0.0f);
  chorus_pos_ = 0;
  for (double& p : chorus_phase_) p = 0.0;

  // Predelay 35 ms de la reverberación.
  pre_len_ = std::size_t(fs * 0.1) + 1;
  pre_l_.assign(pre_len_, 0.0f);
  pre_r_.assign(pre_len_, 0.0f);
  pre_pos_ = 0;

  // Peines y pasa-todo: ganancia de realimentación para RT60 ≈ 4.8 s.
  for (int c = 0; c < 4; ++c) {
    const std::size_t n = std::size_t(fs * comb_ms_[c] * 0.001) + 1;
    comb_l_[c].assign(n, 0.0f);
    comb_r_[c].assign(n, 0.0f);
    comb_gain_[c] = std::exp(-6.907755 * comb_ms_[c] * 0.001 / kReverbRt60);
    comb_pos_l_[c] = 0;
    comb_pos_r_[c] = 0;
  }
  for (int a = 0; a < 2; ++a) {
    const std::size_t n = std::size_t(fs * allpass_ms_[a] * 0.001) + 1;
    ap_l_[a].assign(n, 0.0f);
    ap_r_[a].assign(n, 0.0f);
    ap_pos_l_[a] = 0;
    ap_pos_r_[a] = 0;
  }

  // Estado limpio.
  hp_.clear();
  lp1_.clear();
  lp2_.clear();
  body_.clear();
  rasp_.clear();
  air_.clear();
  wet_tone_l_.clear();
  wet_tone_r_.clear();
  cur_ = Layer();
  old_ = Layer();
  phase_ = Phase::kOff;
  progress_ = 0.0;
  held_ = false;
  comp_env_ = 0.0;
  lfo_phase_ = 0.0;
  am_phase_ = 0.0;
  tone_ = 0.55;
  motion_ = 0.35;
  volume_ = 0.8;
  update_coefficients(tone_, motion_);
  prepared_ = true;
}

void WorshipPadEngine::reset() {
  cur_ = Layer();
  old_ = Layer();
  phase_ = Phase::kOff;
  progress_ = 0.0;
  held_ = false;
  active_.store(0, std::memory_order_relaxed);
  comp_env_ = 0.0;
  std::fill(chorus_l_.begin(), chorus_l_.end(), 0.0f);
  std::fill(chorus_r_.begin(), chorus_r_.end(), 0.0f);
  std::fill(pre_l_.begin(), pre_l_.end(), 0.0f);
  std::fill(pre_r_.begin(), pre_r_.end(), 0.0f);
  for (int c = 0; c < 4; ++c) {
    std::fill(comb_l_[c].begin(), comb_l_[c].end(), 0.0f);
    std::fill(comb_r_[c].begin(), comb_r_[c].end(), 0.0f);
    comb_pos_l_[c] = 0;
    comb_pos_r_[c] = 0;
  }
  for (int a = 0; a < 2; ++a) {
    std::fill(ap_l_[a].begin(), ap_l_[a].end(), 0.0f);
    std::fill(ap_r_[a].begin(), ap_r_[a].end(), 0.0f);
    ap_pos_l_[a] = 0;
    ap_pos_r_[a] = 0;
  }
  hp_.clear();
  lp1_.clear();
  lp2_.clear();
  body_.clear();
  rasp_.clear();
  air_.clear();
  wet_tone_l_.clear();
  wet_tone_r_.clear();
}

// ---------------------------------------------------------------------------
// Peticiones de control (hilo de audio)
// ---------------------------------------------------------------------------
void WorshipPadEngine::apply_requests() {
  // Primero los ajustes que usan los eventos: si setKeepOnStop(true) y onTransportStop()
  // llegan entre dos bloques, el stop ya tiene que ver el keep nuevo (y no empezar a
  // desvanecerse). Igual con los tiempos de fade/crossfade de enable y key.
  keep_ = keep_req_.load(std::memory_order_relaxed) != 0;
  fade_sec_ = std::clamp(double(fade_out_req_.load(std::memory_order_relaxed)), 0.0, 30.0);
  xf_sec_ = std::clamp(double(crossfade_req_.load(std::memory_order_relaxed)), 0.0, 15.0);
  const unsigned es = enabled_seq_.load(std::memory_order_acquire);
  if (es != enabled_seen_) {
    enabled_seen_ = es;
    apply_enabled(enabled_val_.load(std::memory_order_relaxed) != 0);
  }
  const unsigned ts = transport_seq_.load(std::memory_order_acquire);
  if (ts != transport_seen_) {
    transport_seen_ = ts;
    apply_transport(transport_val_.load(std::memory_order_relaxed) != 0);
  }
  // La tecla: se guarda la última pedida (o -1). Como máximo una por bloque.
  const int k = key_req_.exchange(-1, std::memory_order_acq_rel);
  if (k >= 0 && k < kKeys && k != key_) apply_key(k);
}

void WorshipPadEngine::apply_enabled(bool on) {
  if (on) {
    if (enabled_ && (phase_ == Phase::kSounding || phase_ == Phase::kCrossfading)) return;
    enabled_ = true;
    phase_ = Phase::kSounding;
    held_ = false;
    progress_ = 0.0;
    old_.alive = false;
    start_layer(cur_, key_, true);
    return;
  }
  // Apagar: siempre hace fade-out (aunque Keep Pad esté puesto).
  if (!enabled_ && phase_ == Phase::kOff) return;
  enabled_ = false;
  held_ = false;
  if (phase_ == Phase::kOff) return;
  if (fade_sec_ <= 0.0) {
    phase_ = Phase::kOff;
    progress_ = 0.0;
    cur_.alive = false;
    old_.alive = false;
    return;
  }
  phase_ = Phase::kFadingOut;
  progress_ = 0.0;
  old_.alive = false;
}

void WorshipPadEngine::apply_key(int next) {
  if (next == key_) return;
  if (enabled_ && (phase_ == Phase::kSounding || phase_ == Phase::kCrossfading)) {
    key_ = next;
    if (xf_sec_ <= 0.0) {
      phase_ = Phase::kSounding;
      progress_ = 0.0;
      old_.alive = false;
      start_layer(cur_, next, true);
    } else {
      old_ = cur_;  // la tecla vieja sigue sonando (con sus fases) mientras se va
      old_.soft_attack = false;
      start_layer(cur_, next, false);  // la nueva entra con sin() del crossfade
      phase_ = Phase::kCrossfading;
      progress_ = 0.0;
    }
  } else {
    key_ = next;  // apagado o en fade-out: solo cambia la próxima tecla
  }
}

void WorshipPadEngine::apply_transport(bool playing) {
  if (playing) {
    if (!enabled_) return;
    if (phase_ == Phase::kSounding && !held_) return;
    if (phase_ == Phase::kCrossfading) {
      held_ = false;
      return;
    }
    // off o fadingOut: vuelve a arrancar con ataque suave.
    phase_ = Phase::kSounding;
    held_ = false;
    progress_ = 0.0;
    old_.alive = false;
    start_layer(cur_, key_, true);
    return;
  }
  // La canción se detiene (pausa, fin de canción, aviso, oración).
  if (!enabled_ || phase_ == Phase::kOff || phase_ == Phase::kFadingOut) return;
  if (keep_) {
    held_ = true;
    return;
  }
  if (fade_sec_ <= 0.0) {
    phase_ = Phase::kOff;
    held_ = false;
    progress_ = 0.0;
    cur_.alive = false;
    old_.alive = false;
    return;
  }
  phase_ = Phase::kFadingOut;
  held_ = false;
  progress_ = 0.0;
  old_.alive = false;
}

void WorshipPadEngine::start_layer(Layer& l, int key, bool soft) {
  const double root = kBaseHz * std::pow(2.0, double(key) / 12.0);
  const std::uint32_t seed = (std::uint32_t(key) * 2654435761u + 0x9E3779B9u) | 1u;
  l = Layer();
  l.alive = true;
  l.soft_attack = soft;
  l.key = key;
  l.root = root;
  l.rng = seed;
  l.vib_rate = 5.1 + 0.5 * double(seed % 1000u) / 1000.0;
  int v = 0;
  for (int s = 0; s < 4; ++s) {
    const Section& sec = kSections[s];
    for (int k = 0; k < sec.count; ++k, ++v) {
      l.base_freq[v] = root * sec.multiple * std::pow(2.0, sec.cents[k] / 1200.0);
      // Fases repartidas: no todas las voces empiezan en el mismo punto.
      l.phase[v] = double((v * 37) % 101) / 101.0;
    }
  }
  for (int j = 0; j < 3; ++j) l.drift_phase[j] = 0.37 * double(j + 1);
  l.noise_hz = std::min(root * 4.0, 1600.0);
  l.noise_band = 0.0;
  l.noise_low = 0.0;
  l.age = 0.0;
  l.vib_phase = 0.0;
}

// Coeficientes de los biquads del bus. Mismas fórmulas que PadSynthParams.fromState.
void WorshipPadEngine::update_coefficients(double tone, double motion) {
  const double fs = double(rate_);
  tone = clamp01(tone);
  motion = clamp01(motion);
  const double u = std::max(0.0, (tone - 0.6) / 0.4);
  const double e = u * u * (3.0 - 2.0 * u);
  const double cut = 300.0 * std::pow(20.8, tone) * std::pow(2.0, e);
  const double air_db = -11.0 + 9.0 * e;
  const double rasp_db = -5.5 + 3.5 * e;
  const double lfo_cut = cut * 0.35 * motion;
  const double cut1 = std::clamp(cut + lfo_cut * std::sin(lfo_phase_), 60.0, fs * 0.45);
  const double cut2 = std::clamp(cut * 1.25 + lfo_cut * std::sin(lfo_phase_), 60.0, fs * 0.45);

  auto set = [](Biquad& b, double b0, double b1, double b2, double a0, double a1, double a2) {
    b.b0 = b0 / a0;
    b.b1 = b1 / a0;
    b.b2 = b2 / a0;
    b.a1 = a1 / a0;
    b.a2 = a2 / a0;
  };
  auto lowpass = [&](Biquad& b, double hz, double q) {
    const double w0 = 2.0 * kPi * hz / fs;
    const double cw = std::cos(w0), sw = std::sin(w0), alpha = sw / (2.0 * q);
    set(b, (1 - cw) * 0.5, 1 - cw, (1 - cw) * 0.5, 1 + alpha, -2 * cw, 1 - alpha);
  };
  auto highpass = [&](Biquad& b, double hz, double q) {
    const double w0 = 2.0 * kPi * hz / fs;
    const double cw = std::cos(w0), sw = std::sin(w0), alpha = sw / (2.0 * q);
    set(b, (1 + cw) * 0.5, -(1 + cw), (1 + cw) * 0.5, 1 + alpha, -2 * cw, 1 - alpha);
  };
  auto peaking = [&](Biquad& b, double hz, double q, double db) {
    const double w0 = 2.0 * kPi * hz / fs;
    const double cw = std::cos(w0), sw = std::sin(w0), alpha = sw / (2.0 * q);
    const double A = std::pow(10.0, db / 40.0);
    set(b, 1 + alpha * A, -2 * cw, 1 - alpha * A, 1 + alpha / A, -2 * cw, 1 - alpha / A);
  };
  auto highshelf = [&](Biquad& b, double hz, double db) {
    const double w0 = 2.0 * kPi * hz / fs;
    const double cw = std::cos(w0), sw = std::sin(w0);
    const double alpha = sw * 0.5 * std::sqrt(2.0);  // pendiente S = 1
    const double A = std::pow(10.0, db / 40.0);
    const double sa = 2.0 * std::sqrt(A) * alpha;
    set(b, A * ((A + 1) + (A - 1) * cw + sa), -2 * A * ((A - 1) + (A + 1) * cw),
        A * ((A + 1) + (A - 1) * cw - sa), (A + 1) - (A - 1) * cw + sa,
        2 * ((A - 1) - (A + 1) * cw), (A + 1) - (A - 1) * cw - sa);
  };

  highpass(hp_.coeffs, 65.0, 0.6);
  lowpass(lp1_.coeffs, cut1, 0.5);
  lowpass(lp2_.coeffs, cut2, 0.5);
  peaking(body_.coeffs, 220.0, 0.8, 3.5);
  peaking(rasp_.coeffs, 2700.0, 1.1, rasp_db);
  highshelf(air_.coeffs, 4300.0, air_db);
  // Filtro de la reverberación (Biquad de 2.º orden, 3800 Hz Q 0.5).
  lowpass(wet_tone_l_.coeffs, 3800.0, 0.5);
  lowpass(wet_tone_r_.coeffs, 3800.0, 0.5);
}

// ---------------------------------------------------------------------------
// Síntesis (hilo de audio)
// ---------------------------------------------------------------------------
void WorshipPadEngine::render_layer(Layer& l, double gain, double& l_out, double& r_out) {
  if (!l.alive || gain <= 1e-9) return;
  const double dt = 1.0 / double(rate_);
  l.age += dt;

  // Vibrato ~5.3 Hz que entra tras hablar la nota (0.5 s → 2.2 s sube a 7 cents).
  l.vib_phase += 2.0 * kPi * l.vib_rate * dt;
  if (l.vib_phase > 2.0 * kPi) l.vib_phase -= 2.0 * kPi;
  const double ramp = l.age < 0.5 ? 0.0 : l.age < 2.2 ? (l.age - 0.5) / 1.7 : 1.0;
  const double vib_cents = 7.0 * ramp * std::sin(l.vib_phase);

  // Deriva lenta compartida (3 LFO de 0.07/0.11/0.17 Hz, ±3.5 cents).
  double mod[3];
  for (int j = 0; j < 3; ++j) {
    l.drift_phase[j] += 2.0 * kPi * kDriftHz[j] * dt;
    if (l.drift_phase[j] > 2.0 * kPi) l.drift_phase[j] -= 2.0 * kPi;
    mod[j] = std::pow(2.0, (vib_cents + 3.5 * std::sin(l.drift_phase[j])) / 1200.0);
  }

  // Ataque suave (0.25 en 0.35 s y luego se acerca a 1 con constante 0.55 s).
  const double attack =
      l.soft_attack
          ? (l.age < 0.35 ? 0.25 * l.age / 0.35
                          : 0.25 + 0.75 * (1.0 - std::exp(-(l.age - 0.35) / 0.55)))
          : 1.0;
  const double g = gain * attack;

  double sl = 0.0, sr = 0.0;
  int v = 0;
  for (int s = 0; s < 4; ++s) {
    const Section& sec = kSections[s];
    const double pan_l = std::cos((sec.pan + 1.0) * kPi * 0.25);
    const double pan_r = std::sin((sec.pan + 1.0) * kPi * 0.25);
    for (int k = 0; k < sec.count; ++k, ++v) {
      const double f = l.base_freq[v] * mod[(s + k) % 3];
      l.phase[v] += f * dt;
      if (l.phase[v] >= 1.0) l.phase[v] -= std::floor(l.phase[v]);
      const double idx = l.phase[v] * double(kWaveSize);
      const int i0 = int(idx) & (kWaveSize - 1);
      const double frac = idx - std::floor(idx);
      const int i1 = (i0 + 1) & (kWaveSize - 1);
      const double w = double(wave_[std::size_t(i0)]) +
                       frac * (double(wave_[std::size_t(i1)]) - double(wave_[std::size_t(i0)]));
      const double sig = sec.amp * w;
      sl += sig * pan_l;
      sr += sig * pan_r;
    }
  }

  // Arco: soplo de ruido filtrado (pasabanda de 2 polos, Q 1.2, 0.006).
  l.rng = l.rng * 1664525u + 1013904223u;
  const double n = double(l.rng) / 2147483648.0 - 1.0;
  const double fsvf = 2.0 * std::sin(kPi * l.noise_hz / double(rate_));
  const double damp = 1.0 / 1.2;
  l.noise_low += fsvf * l.noise_band;
  const double high = n - l.noise_low - damp * l.noise_band;
  l.noise_band += fsvf * high;
  sl += 0.006 * l.noise_band;
  sr += 0.006 * l.noise_band;
  l_out += g * sl;
  r_out += g * sr;
}

void WorshipPadEngine::render(float* out, int frames) {
  if (!prepared_ || !out || frames <= 0) return;
  apply_requests();
  // Estado visible para el hilo de control (Mixer::padActive): ¿queda algo por sonar?
  active_.store(phase_ != Phase::kOff || cur_.alive || old_.alive ? 1 : 0,
                std::memory_order_relaxed);

  // Suavizado de Tone/Motion/Volume (constante 80 ms, como setTargetAtTime(0.08)).
  // k es el coeficiente de UNA muestra: se aplica en cada cuadro del bucle. Aplicarlo una
  // sola vez por bloque (con k de muestra) alargaba los 80 ms a ~20 s con bloques de 256.
  const double k = 1.0 - std::exp(-1.0 / (0.08 * double(rate_)));
  const double tone_t = clamp01(tone_req_.load(std::memory_order_relaxed));
  const double motion_t = clamp01(motion_req_.load(std::memory_order_relaxed));
  const double vol_t = clamp01(volume_req_.load(std::memory_order_relaxed));

  if (phase_ == Phase::kOff && !cur_.alive && !old_.alive) {
    // Apagado: los parámetros siguen acercándose al objetivo para que al encender no
    // arranquen con valores viejos. Un solo paso por bloque, con el coeficiente equivalente
    // a [frames] muestras.
    const double kb = 1.0 - std::pow(1.0 - k, double(frames));
    tone_ += (tone_t - tone_) * kb;
    motion_ += (motion_t - motion_) * kb;
    volume_ += (vol_t - volume_) * kb;
    return;
  }

  const double dt = 1.0 / double(rate_);
  double master = std::pow(clamp01(volume_), 1.6) * 0.9;
  double trem_depth = 0.18 * motion_;
  double lfo_rate = 0.06 + 0.35 * motion_;
  const double ca = 1.0 - std::exp(-1.0 / (0.03 * double(rate_)));
  const double cr = 1.0 - std::exp(-1.0 / (0.4 * double(rate_)));
  constexpr double kThresh = 0.1995;  // -14 dB

  for (int i = 0; i < frames; ++i) {
    tone_ += (tone_t - tone_) * k;
    motion_ += (motion_t - motion_) * k;
    volume_ += (vol_t - volume_) * k;
    if ((i & 63) == 0) {
      // Coeficientes y ganancias cada 64 cuadros (~1,5 ms): basta para 80 ms de suavizado.
      update_coefficients(tone_, motion_);
      master = std::pow(clamp01(volume_), 1.6) * 0.9;
      trem_depth = 0.18 * motion_;
      lfo_rate = 0.06 + 0.35 * motion_;
    }
    lfo_phase_ += 2.0 * kPi * lfo_rate * dt;
    if (lfo_phase_ > 2.0 * kPi) lfo_phase_ -= 2.0 * kPi;
    am_phase_ += 2.0 * kPi * am_rate_ * dt;
    if (am_phase_ > 2.0 * kPi) am_phase_ -= 2.0 * kPi;

    // Avance del crossfade / fade-out.
    if (phase_ == Phase::kCrossfading) {
      progress_ += xf_sec_ <= 0.0 ? 1.0 : dt / xf_sec_;
      if (progress_ >= 1.0) {
        phase_ = Phase::kSounding;
        progress_ = 0.0;
        old_.alive = false;
      }
    } else if (phase_ == Phase::kFadingOut) {
      progress_ += fade_sec_ <= 0.0 ? 1.0 : dt / fade_sec_;
      if (progress_ >= 1.0) {
        phase_ = Phase::kOff;
        progress_ = 0.0;
        cur_.alive = false;
      }
    }

    double env = 1.0;
    if (phase_ == Phase::kFadingOut) {
      env = release_curve(progress_);
    } else if (phase_ == Phase::kOff) {
      env = 0.0;
    }

    double l = 0.0, r = 0.0;
    if (phase_ == Phase::kCrossfading) {
      if (cur_.alive) render_layer(cur_, fade_in(progress_), l, r);
      if (old_.alive) render_layer(old_, fade_out(progress_), l, r);
    } else if ((phase_ == Phase::kSounding || phase_ == Phase::kFadingOut) && cur_.alive) {
      render_layer(cur_, 1.0, l, r);
    }

    // Bus: pasa-altos 65 Hz → dos pasa-bajos (Tone) → cuerpo → rasp → air.
    // Cada canal con su propio estado (L y R no comparten z1/z2).
    l = hp_.process_l(l);
    r = hp_.process_r(r);
    l = lp1_.process_l(l);
    r = lp1_.process_r(r);
    l = lp2_.process_l(l);
    r = lp2_.process_r(r);
    l = body_.process_l(l);
    r = body_.process_r(r);
    l = rasp_.process_l(l);
    r = rasp_.process_r(r);
    l = air_.process_l(l);
    r = air_.process_r(r);

    // Trémolo lento (AM 0.09 Hz, profundidad 0.18·motion).
    const double trem = 1.0 + trem_depth * std::sin(am_phase_);
    l *= trem;
    r *= trem;

    // Coro: 3 delays modulados (12/19/26 ms ± 2.2 ms) con panorama -0.7/0/0.7.
    if (chorus_stride_ > 1 && !chorus_l_.empty()) {
      const std::size_t stride = chorus_stride_;
      const std::size_t wpos = chorus_pos_;
      for (int tap = 0; tap < 3; ++tap) {
        const std::size_t base = std::size_t(tap) * stride;
        chorus_l_[base + wpos] = float(l);
        chorus_r_[base + wpos] = float(r);
      }
      double wl = 0.0, wr = 0.0;
      for (int tap = 0; tap < 3; ++tap) {
        chorus_phase_[tap] += 2.0 * kPi * chorus_rate_[tap] * dt;
        if (chorus_phase_[tap] > 2.0 * kPi) chorus_phase_[tap] -= 2.0 * kPi;
        const double dms = chorus_ms_[tap] + 2.2 * std::sin(chorus_phase_[tap]);
        const double dsamp = dms * 0.001 * double(rate_);
        const std::size_t base = std::size_t(tap) * stride;
        const double rd = std::fmod(double(wpos) - dsamp + double(stride), double(stride));
        const std::size_t r0 = std::size_t(rd) % stride;
        const std::size_t r1 = (r0 + 1) % stride;
        const double fr = rd - std::floor(rd);
        const double tl = double(chorus_l_[base + r0]) +
                          fr * (double(chorus_l_[base + r1]) - double(chorus_l_[base + r0]));
        const double tr = double(chorus_r_[base + r0]) +
                          fr * (double(chorus_r_[base + r1]) - double(chorus_r_[base + r0]));
        const double pl = std::cos((chorus_pan_[tap] + 1.0) * kPi * 0.25);
        const double pr = std::sin((chorus_pan_[tap] + 1.0) * kPi * 0.25);
        wl += tl * pl;
        wr += tr * pr;
      }
      chorus_pos_ = (wpos + 1) % stride;
      l = 0.7 * l + 0.55 * wl;
      r = 0.7 * r + 0.55 * wr;
    }

    // Reverberación: predelay 35 ms → 4 peines → 2 pasa-todo → pasa-bajos 3.8 kHz.
    double rv_l = l, rv_r = r;
    if (pre_len_ > 0) {
      pre_l_[pre_pos_] = float(l);
      pre_r_[pre_pos_] = float(r);
      const std::size_t pd =
          std::min<std::size_t>(std::size_t(pre_ms_ * 0.001 * double(rate_)), pre_len_ - 1);
      const std::size_t rp = (pre_pos_ + pre_len_ - pd) % pre_len_;
      rv_l = double(pre_l_[rp]);
      rv_r = double(pre_r_[rp]);
      pre_pos_ = (pre_pos_ + 1) % pre_len_;
    }
    double wet_l = 0.0, wet_r = 0.0;
    for (int c = 0; c < 4; ++c) {
      if (comb_l_[c].empty() || comb_r_[c].empty()) continue;
      const std::size_t nl = comb_l_[c].size();
      const std::size_t nr = comb_r_[c].size();
      const double ol = double(comb_l_[c][comb_pos_l_[c]]);
      comb_l_[c][comb_pos_l_[c]] = float(rv_l + ol * comb_gain_[c]);
      comb_pos_l_[c] = (comb_pos_l_[c] + 1) % nl;
      wet_l += ol;
      const double orr = double(comb_r_[c][comb_pos_r_[c]]);
      comb_r_[c][comb_pos_r_[c]] = float(rv_r + orr * comb_gain_[c]);
      comb_pos_r_[c] = (comb_pos_r_[c] + 1) % nr;
      wet_r += orr;
    }
    wet_l *= 0.25;
    wet_r *= 0.25;
    for (int a = 0; a < 2; ++a) {
      if (ap_l_[a].empty() || ap_r_[a].empty()) continue;
      constexpr double g = 0.5;
      const std::size_t nl = ap_l_[a].size();
      const std::size_t nr = ap_r_[a].size();
      const double bol = double(ap_l_[a][ap_pos_l_[a]]);
      const double yl = -g * wet_l + bol;
      ap_l_[a][ap_pos_l_[a]] = float(wet_l + g * yl);
      ap_pos_l_[a] = (ap_pos_l_[a] + 1) % nl;
      wet_l = yl;
      const double bor = double(ap_r_[a][ap_pos_r_[a]]);
      const double yr = -g * wet_r + bor;
      ap_r_[a][ap_pos_r_[a]] = float(wet_r + g * yr);
      ap_pos_r_[a] = (ap_pos_r_[a] + 1) % nr;
      wet_r = yr;
    }
    wet_l = wet_tone_l_.process_l(wet_l);
    wet_r = wet_tone_r_.process_r(wet_r);

    // Mezcla seca/mojada (0.78 / 0.62) × volumen × envolvente.
    double out_l = (l * 0.78 + wet_l * 0.62) * master * env;
    double out_r = (r * 0.78 + wet_r * 0.62) * master * env;

    // Compresor: umbral -14 dB, razón 3, ataque 30 ms, liberación 400 ms.
    const double peak = std::max(std::fabs(out_l), std::fabs(out_r));
    comp_env_ += (peak - comp_env_) * (peak > comp_env_ ? ca : cr);
    if (comp_env_ > kThresh) {
      const double cg = std::pow(comp_env_ / kThresh, 1.0 / 3.0 - 1.0);
      out_l *= cg;
      out_r *= cg;
    }

    out[2 * i] += float(out_l);
    out[2 * i + 1] += float(out_r);
  }
  // Si el fade-out terminó dentro de este bloque, active() ya lo refleja.
  active_.store(phase_ != Phase::kOff || cur_.alive || old_.alive ? 1 : 0,
                std::memory_order_relaxed);
}

}  // namespace openstems
