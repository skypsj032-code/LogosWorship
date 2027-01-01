// Prueba simple del pad de adoración (pad_engine). Solo se compila con
// -DOPENSTEMS_ENABLE_WORSHIP_PAD=ON. SIN COMPILAR todavía en este entorno.
#include "src/pad_engine.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <vector>

using openstems::WorshipPadEngine;

namespace {

// Suma de |L| + |R| de [seconds] segundos, en bloques de 256 frames.
double energy(WorshipPadEngine& pad, double seconds, int rate = WorshipPadEngine::kRate) {
  const int total = int(seconds * rate);
  std::vector<float> buf(512);
  double sum = 0.0;
  int done = 0;
  while (done < total) {
    const int n = std::min(256, total - done);
    std::fill(buf.begin(), buf.end(), 0.0f);
    pad.render(buf.data(), n);
    for (int i = 0; i < 2 * n; ++i) sum += std::fabs(double(buf[std::size_t(i)]));
    done += n;
  }
  return sum;
}

int fails = 0;
void check(bool ok, const char* what) {
  if (!ok) {
    std::fprintf(stderr, "FAIL: %s\n", what);
    ++fails;
  }
}

}  // namespace

int main() {
  WorshipPadEngine pad;
  pad.setParams(0.55f, 0.35f, 0.8f);

  // Apagado: silencio total.
  check(energy(pad, 0.2) == 0.0, "apagado no debe sonar");

  // Encendido en C: suena.
  pad.setKey(0);
  pad.setEnabled(true);
  check(energy(pad, 0.5) > 1e-4, "encendido debe sonar");

  // Cambio de tecla (C → E): crossfade de 3.5 s sin quedarse mudo.
  pad.setKey(4);
  check(energy(pad, 1.0) > 1e-4, "crossfade debe seguir sonando");
  check(energy(pad, 3.0) > 1e-4, "crossfade hasta el final");

  // Stop con Keep Pad = false (por defecto): fade-out de 4 s y luego silencio.
  pad.onTransportStop();
  check(energy(pad, 2.0) > 1e-4, "a mitad del fade-out todavía suena");
  energy(pad, 2.5);  // pasa de 4 s
  check(energy(pad, 0.2) == 0.0, "tras el fade-out de 4 s debe callar");

  // Keep Pad: al parar la canción sigue sonando; al volver a sonar la canción sigue.
  pad.setKeepOnStop(true);
  pad.onTransportPlay();
  check(energy(pad, 0.5) > 1e-4, "la canción arranca y el pad vuelve");
  pad.onTransportStop();
  check(energy(pad, 1.0) > 1e-4, "Keep Pad mantiene el sonido al parar");
  pad.onTransportPlay();

  // Apagar con el interruptor hace fade-out aunque Keep Pad esté puesto.
  pad.setEnabled(false);
  energy(pad, 4.5);
  check(energy(pad, 0.2) == 0.0, "apagado: fade-out y silencio");

  // Parámetros extremos no revientan.
  pad.setParams(-1.0f, 2.0f, 0.0f);
  pad.setKey(11);
  pad.setEnabled(true);
  energy(pad, 0.2);
  pad.setParams(1.0f, 0.0f, 1.0f);
  energy(pad, 0.2);
  pad.setKey(99);  // fuera de rango: se ignora
  check(energy(pad, 0.1) >= 0.0, "parámetros extremos");

  // active(): si queda algo por sonar (la salida de audio debe seguir abierta tras pausar).
  check(pad.active(), "encendido y sonando: active() = true");
  pad.setKeepOnStop(false);
  pad.setEnabled(false);
  energy(pad, 4.5);
  check(!pad.active(), "apagado tras el fade-out: active() = false");
  check(energy(pad, 0.1) == 0.0, "apagado: silencio");
  pad.setEnabled(true);
  energy(pad, 0.2);
  check(pad.active(), "vuelto a encender: active() = true");
  pad.onTransportStop();
  energy(pad, 2.0);
  check(pad.active(), "a mitad del fade-out: active() = true");
  energy(pad, 2.5);
  check(!pad.active(), "terminado el fade-out: active() = false");
  pad.setKeepOnStop(true);
  pad.setEnabled(true);
  energy(pad, 0.2);
  pad.onTransportStop();
  energy(pad, 1.0);
  check(pad.active(), "Keep Pad: al parar sigue activo");
  pad.reset();
  check(!pad.active() && energy(pad, 0.1) == 0.0, "reset(): silencio inmediato");

  if (fails == 0) std::printf("pad_engine: OK\n");
  return fails == 0 ? 0 : 1;
}
