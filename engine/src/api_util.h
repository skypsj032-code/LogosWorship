// Ayudas internas de la API C (no se exportan): errores, json y pistas a mono.
#pragma once

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <string>
#include <vector>

#include "openstems/audio.h"

namespace openstems::api {

inline void set_err(char* err, int len, const std::string& msg) {
  if (!err || len <= 0) return;
  const size_t n = std::min<size_t>(msg.size(), size_t(len - 1));
  std::memcpy(err, msg.data(), n);
  err[n] = '\0';
}

inline std::string json_str(const std::string& s) {
  std::string o = "\"";
  for (unsigned char c : s) {
    if (c == '"' || c == '\\') { o += '\\'; o += char(c); }
    else if (c < 0x20) { char b[8]; std::snprintf(b, sizeof b, "\\u%04x", c); o += b; }
    else o += char(c);
  }
  return o + "\"";
}

// Se escribe aparte y se renombra: nunca queda un archivo a medias.
inline bool write_atomic(const std::string& path, const std::string& data) {
  const std::string tmp = path + ".tmp";
  FILE* f = std::fopen(tmp.c_str(), "wb");
  if (!f) return false;
  const bool ok = std::fwrite(data.data(), 1, data.size(), f) == data.size();
  if (std::fclose(f) != 0 || !ok || std::rename(tmp.c_str(), path.c_str()) != 0) {
    std::remove(tmp.c_str());
    return false;
  }
  return true;
}

// Cuántas pistas de secuencia MR (track01.wav…) se miran: las mismas que abre Mixer.
constexpr int kMaxTracks = 32;

inline bool wav_exists(const std::string& path) {
  FILE* probe = std::fopen(path.c_str(), "rb");
  if (!probe) return false;
  std::fclose(probe);
  return true;
}

// Decodifica <path> y lo suma en [mono] (la media de sus canales). [rate] sale de la primera
// pista. Devuelve "" o el motivo del fallo.
inline std::string add_mono(const std::string& path, std::vector<float>& mono, int& rate) {
  PcmAudio a;
  std::string e;
  if (!decode_wav(path, a, e)) return path + ": " + e;
  if (a.channels <= 0) return path + ": sin canales";
  if (rate == 0) rate = a.rate;
  if (a.rate != rate) return "frecuencias distintas";
  const size_t frames = a.interleaved.size() / a.channels;
  if (mono.size() < frames) mono.resize(frames, 0.0f);
  for (size_t f = 0; f < frames; ++f) {
    float s = 0;
    for (int c = 0; c < a.channels; ++c) s += a.interleaved[f * a.channels + c];
    mono[f] += s / a.channels;
  }
  return "";
}

// Suma en mono <dir>/<nombre>.wav de cada nombre. Con optional, se saltan las que no existen
// (falla si no hay ninguna). Devuelve "" o el motivo del fallo.
inline std::string stems_mono(const std::string& dir, std::initializer_list<const char*> names,
                              bool optional, std::vector<float>& mono, int& rate) {
  mono.clear();
  rate = 0;
  int found = 0;
  for (const char* name : names) {
    const std::string path = dir + "/" + name + ".wav";
    if (optional && !wav_exists(path)) continue;
    const std::string e = add_mono(path, mono, rate);
    if (!e.empty()) return e;
    ++found;
  }
  if (found == 0) return dir + ": no hay pistas";
  return "";
}

// Secuencia MR: track01.wav, track02.wav… sin huecos (hasta [max_tracks]), como las abre
// Mixer. Así entran un MR de un solo archivo (track01.wav) y una carpeta de pistas con
// nombre libre. La suma queda en [mono]. Devuelve "" o el motivo del fallo.
inline std::string tracks_mono(const std::string& dir, std::vector<float>& mono, int& rate,
                               int max_tracks = kMaxTracks) {
  mono.clear();
  rate = 0;
  int found = 0;
  for (int i = 0; i < max_tracks; ++i) {
    char name[24];
    std::snprintf(name, sizeof name, "track%02d", i + 1);
    const std::string path = dir + "/" + name + ".wav";
    if (!wav_exists(path)) break;  // la secuencia se acaba en el primer hueco
    const std::string e = add_mono(path, mono, rate);
    if (!e.empty()) return e;
    ++found;
  }
  if (found == 0) return dir + ": no hay pistas";
  return "";
}

// Las pistas separadas con esos nombres o, si no hay ninguna, la secuencia MR
// (track01.wav…). Para lo que se analiza igual con un MR de un solo archivo: los pulsos.
// Devuelve "" o el motivo del fallo.
inline std::string stems_or_tracks_mono(const std::string& dir,
                                        std::initializer_list<const char*> names,
                                        std::vector<float>& mono, int& rate) {
  for (const char* name : names) {
    if (wav_exists(dir + "/" + name + ".wav")) return stems_mono(dir, names, true, mono, rate);
  }
  return tracks_mono(dir, mono, rate);
}

}  // namespace openstems::api
