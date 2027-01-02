// Letra de una canción: lyrics.json junto a las pistas (lo escribe os_lyrics_transcribe,
// whisper.cpp sobre la voz separada), partida en líneas para mostrar y con los acordes encima.
import '../i18n.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';

import 'chords.dart';
import 'openstems_ffi.dart';
import 'section_markers.dart' show SectionType;

/// Archivo del modelo de voz en `filesDir/models/` (Whisper small, cuantizado q5_1).
const lyricsModelFile = 'ggml-small-q5_1.bin';

/// Una palabra y el segundo en que empieza a cantarse.
class LyricWord {
  const LyricWord(this.time, this.text);
  final double time;
  final String text;
}

/// Una línea para mostrar: sus palabras y cuándo empieza y acaba.
///
/// En las letras escritas o importadas por el usuario ([Lyrics.isUserLyrics])
/// cada línea es un solo verso: [at] es su hora (null si aún no está sincronizada),
/// [section] su etiqueta de sección opcional (절·후렴·브릿지…) y [para] el párrafo
/// al que pertenece (0, 1, 2…; las líneas en blanco separan párrafos).
class LyricLine {
  const LyricLine(this.words, this.end, {this.section, this.at, this.para = 0});
  final List<LyricWord> words;
  final double end;

  /// Etiqueta de sección de esta línea (opcional, también en archivos antiguos).
  final SectionType? section;

  /// Hora de la línea puesta a mano o sacada de un .lrc (null si no tiene).
  final double? at;

  /// Párrafo al que pertenece dentro de la letra (las líneas en blanco lo cambian).
  final int para;

  double get start => at ?? words.first.time;
  String get text => words.map((w) => w.text).join(' ');

  /// ¿Tiene una hora de línea puesta por el usuario o por un .lrc?
  bool get timed => at != null;

  LyricLine withSection(SectionType? type) =>
      LyricLine(words, end, section: type, at: at, para: para);

  /// Copia con otra hora de línea (null la quita). El verso queda como una sola pieza.
  LyricLine withAt(double? time) => LyricLine(
    [LyricWord(time ?? 0, text)],
    end,
    section: section,
    at: time,
    para: para,
  );

  LyricLine withEnd(double value) =>
      LyricLine(words, value, section: section, at: at, para: para);
}

/// Un párrafo de la letra y la sección que la app propone para él.
class SectionBlockSuggestion {
  const SectionBlockSuggestion({
    required this.lines,
    required this.type,
    required this.repeated,
  });

  /// Índices de las líneas del párrafo.
  final List<int> lines;

  /// Sección propuesta.
  final SectionType type;

  /// ¿El mismo párrafo (mismo texto) sale más de una vez?
  final bool repeated;
}

/// Un acorde colocado sobre una palabra de una línea.
class PlacedChord {
  const PlacedChord(this.word, this.chord);
  final int word; // índice de la palabra en la línea
  final ChordEvent chord;
}

/// Pausa a partir de la cual una mayúscula empieza otra línea, y pausa que corta siempre.
const _breakWithCapital = 0.8, _breakAlways = 2.0;

/// Más palabras que esto en una línea no caben bien en un móvil: se corta en la mayor pausa.
const _maxWords = 12;

/// Segundos por palabra al repartir las que quedan fuera de lo oído (al principio o al final).
const _wordStep = 0.35;

class Lyrics {
  Lyrics(
    this.lines, {
    this.language = '',
    this.length = 0,
    this.manual = false,
    this.source = sourceHeard,
  });

  /// La letra salió de la voz (Whisper): los tiempos están palabra a palabra.
  static const sourceHeard = 'heard';

  /// La pegó o escribió el usuario: los tiempos son por línea ([LyricLine.at]).
  static const sourceText = 'text';

  /// Se importó de un archivo .lrc: los tiempos son por línea ([LyricLine.at]).
  static const sourceLrc = 'lrc';

  final List<LyricLine> lines;
  final String language;
  final double length;

  /// Corregida o pegada a mano (cada línea es un verso del usuario: no se vuelve a partir).
  final bool manual;

  /// De dónde salió: [sourceHeard] (voz), [sourceText] (usuario) o [sourceLrc] (.lrc).
  final String source;

  bool get isEmpty => lines.isEmpty;

  /// Letra escrita o importada por el usuario (no transcrita de la voz).
  bool get isUserLyrics => source != sourceHeard;

  /// ¿Hay horas con las que resaltar la línea que suena?
  ///
  /// La de la voz siempre las trae (palabra a palabra); la del usuario, solo si tiene
  /// alguna línea con [LyricLine.at] (puesta a mano o traída de un .lrc).
  bool get hasTiming =>
      lines.isNotEmpty &&
      (source == sourceHeard || lines.any((l) => l.at != null));

  /// ¿Alguna línea tiene etiqueta de sección (절·후렴·브릿지…)?
  bool get hasSectionTags => lines.any((l) => l.section != null);

  /// Copia con la misma información de cabecera y otras líneas.
  Lyrics withLines(
    List<LyricLine> next, {
    bool? manual,
    String? source,
    String? language,
    double? length,
  }) => Lyrics(
    next,
    language: language ?? this.language,
    length: length ?? this.length,
    manual: manual ?? this.manual,
    source: source ?? this.source,
  );

  /// Lee el json del motor. Whisper suele juntar dos versos en un segmento («…arrogante De
  /// piedra…»): se parte donde hay una pausa y la palabra siguiente va en mayúscula.
  static Lyrics parse(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    final manual = m['manual'] == true;
    final src = m['source'];
    final source = src == sourceText || src == sourceLrc
        ? src as String
        : sourceHeard;
    final out = <LyricLine>[];
    for (final seg in (m['lines'] as List? ?? const [])) {
      final s = seg as Map<String, dynamic>;
      final words = [
        for (final w in (s['words'] as List? ?? const []))
          LyricWord((w[0] as num).toDouble(), w[1] as String),
      ];
      if (words.isEmpty) continue;
      final end = (s['end'] as num?)?.toDouble() ?? 0;
      final section = SectionType.byId(s['section']);
      final at = (s['at'] as num?)?.toDouble();
      final para = (s['para'] as num?)?.toInt() ?? 0;
      if (manual || source != sourceHeard) {
        // Las del usuario (o corregidas a mano) no se vuelven a partir.
        out.add(LyricLine(words, end, section: section, at: at, para: para));
      } else {
        out.addAll(splitSegment(words, end));
      }
    }
    return Lyrics(
      out,
      language: m['language'] as String? ?? '',
      length: (m['length'] as num?)?.toDouble() ?? 0,
      manual: manual || source != sourceHeard,
      source: source,
    );
  }

  /// El json con el mismo formato que el del motor (una línea por segmento) más los
  /// campos opcionales del usuario: `at` (hora de la línea), `section` (etiqueta de
  /// sección) y `para` (párrafo). Un lector antiguo ignora lo que no conoce.
  String toJson() => jsonEncode({
    if (source != sourceHeard) 'schemaVersion': 2,
    if (source != sourceHeard) 'source': source,
    'language': language,
    'length': length,
    if (manual || source != sourceHeard) 'manual': true,
    'lines': [
      for (final l in lines)
        {
          if (l.at != null) 'at': l.at,
          'start': l.start,
          'end': l.end,
          if (l.section != null) 'section': l.section!.id,
          if (l.para > 0) 'para': l.para,
          'words': [
            for (final w in l.words) [w.time, w.text],
          ],
        },
    ],
  });

  /// Todas las palabras oídas, en orden.
  List<LyricWord> get words => [for (final l in lines) ...l.words];

  /// Letra escrita por el usuario ([text], un verso por línea; las vacías se ignoran) con
  /// los tiempos de lo que se oyó: se alinean las dos listas de palabras (como un diff que
  /// admite parecidos) y cada palabra escrita toma el tiempo de la oída que le corresponde.
  /// Las que no tienen pareja se reparten entre sus vecinas.
  static Lyrics align(Lyrics heard, String text) {
    final hw = heard.words;
    final verses = <List<String>>[];
    final paras = <int>[];
    var para = 0;
    for (final raw in const LineSplitter().convert(text)) {
      final t = raw.trim();
      if (t.isEmpty) {
        if (verses.isNotEmpty && paras.last == para) para++;
        continue;
      }
      verses.add(t.split(RegExp(r'\s+')));
      paras.add(para);
    }
    final ww = [for (final v in verses) ...v];
    final times = List<double?>.filled(ww.length, null);
    if (hw.isNotEmpty && ww.isNotEmpty) {
      final pairs = _alignWords([for (final w in hw) w.text], ww);
      for (final (h, w) in pairs) {
        times[w] = hw[h].time;
      }
    }
    final filled = _fillTimes(times, heard.length);
    final lines = <LyricLine>[];
    var k = 0;
    for (final (vi, v) in verses.indexed) {
      lines.add(
        LyricLine(
          [for (final t in v) LyricWord(filled[k++], t)],
          0,
          para: paras[vi],
        ),
      );
    }
    final lastEnd = heard.lines.isEmpty
        ? heard.length
        : math.max(
            heard.lines.last.end,
            lines.isEmpty ? 0.0 : lines.last.start,
          );
    return Lyrics(
      [
        for (var i = 0; i < lines.length; i++)
          LyricLine(
            lines[i].words,
            i + 1 < lines.length ? lines[i + 1].start : lastEnd,
            para: lines[i].para,
          ),
      ],
      language: heard.language,
      length: heard.length,
      manual: true,
    );
  }

  /// Lee texto pegado por el usuario: cada línea no vacía es un verso. Las líneas en
  /// blanco separan párrafos (`para`) y las cabeceras entre corchetes (`[후렴]`,
  /// `[Chorus]`, `[Verse 1]`…) se convierten en etiqueta de sección y no se muestran.
  static Lyrics parseText(String text) {
    final out = <LyricLine>[];
    var para = 0;
    var paraHasLines = false;
    SectionType? section;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) {
        if (paraHasLines) {
          para++;
          paraHasLines = false;
        }
        continue;
      }
      final header = sectionHeader(line);
      if (header != null) {
        section = header;
        if (paraHasLines) {
          para++;
          paraHasLines = false;
        }
        continue;
      }
      out.add(LyricLine([LyricWord(0, line)], 0, section: section, para: para));
      paraHasLines = true;
    }
    return Lyrics(out, manual: true, source: sourceText);
  }

  /// Lee un archivo .lrc: etiquetas `[mm:ss.xx]` / `[mm:ss.xxx]` (varias en una misma
  /// línea = el mismo verso repetido a esas horas), cabeceras de sección (`[Chorus]`,
  /// `[후렴]`…) y metadatos (`[ti:]`, `[ar:]`…) que se ignoran sin romper nada.
  static Lyrics parseLrc(String lrc, {double length = 0}) {
    final out = <LyricLine>[];
    var para = 0;
    var paraHasLines = false;
    SectionType? section;
    for (final raw in const LineSplitter().convert(lrc)) {
      final line = raw.trim();
      if (line.isEmpty) {
        if (paraHasLines) {
          para++;
          paraHasLines = false;
        }
        continue;
      }
      final times = [for (final m in _timeTag.allMatches(line)) _tagSeconds(m)];
      if (times.isEmpty) {
        final header = sectionHeader(line);
        if (header != null) {
          section = header;
          if (paraHasLines) {
            para++;
            paraHasLines = false;
          }
          continue;
        }
        // Metadatos [ti:…], [ar:…], [offset:…]: se ignoran.
        if (_isBracketOnly(line)) continue;
        // Un verso sin hora dentro de un .lrc: se muestra sin sincronizar.
        out.add(
          LyricLine([LyricWord(0, line)], 0, section: section, para: para),
        );
        paraHasLines = true;
        continue;
      }
      final text = line.replaceAll(_timeTag, '').trim();
      if (text.isEmpty) continue;
      for (final t in times) {
        out.add(
          LyricLine(
            [LyricWord(t, text)],
            0,
            section: section,
            at: t,
            para: para,
          ),
        );
      }
      paraHasLines = true;
    }
    // Si todo tiene hora, la letra se muestra en orden de tiempo.
    if (out.isNotEmpty && out.every((l) => l.at != null)) {
      final withIndex = [for (final (i, l) in out.indexed) (i, l)];
      withIndex.sort((a, b) {
        final c = a.$2.at!.compareTo(b.$2.at!);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
      out
        ..clear()
        ..addAll([for (final (_, l) in withIndex) l]);
    }
    return Lyrics(
      _withEnds(out, length),
      length: length,
      manual: true,
      source: sourceLrc,
    );
  }

  /// Lo que el usuario pega o trae de un archivo: si trae horas de .lrc, [parseLrc];
  /// si no, [parseText].
  static Lyrics parseAny(String content, {double length = 0}) =>
      _timeTag.hasMatch(content)
      ? parseLrc(content, length: length)
      : parseText(content);

  /// Etiqueta de sección de una línea entre corchetes (`[후렴]`, `[Chorus]`, `[1절]`,
  /// `[Pre-Chorus]`, `[싸비]`…). Si no es una cabecera conocida, null.
  static SectionType? sectionHeader(String rawLine) {
    final t = rawLine.trim();
    if (t.length < 3 || !t.startsWith('[') || !t.endsWith(']')) return null;
    if (_timeTag.hasMatch(t)) return null;
    final inner = t.substring(1, t.length - 1).trim();
    if (inner.isEmpty || inner.contains('[') || inner.contains(']')) {
      return null;
    }
    if (inner.contains(':')) return null; // [ti:…], [ar:…], [offset:…]
    var k = inner.toLowerCase();
    k = k.replaceAll(RegExp(r'\([^)]*\)'), '');
    k = k.replaceAll(RegExp(r'[\s\-_·.]+'), '');
    k = k.replaceAll(RegExp(r'\d+'), '');
    if (k.isEmpty) return null;
    return _sectionHeaders[k];
  }

  static final _timeTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');

  static bool _isBracketOnly(String line) =>
      line.length >= 2 && line.startsWith('[') && line.endsWith(']');

  static double _tagSeconds(RegExpMatch m) {
    final min = int.parse(m.group(1)!);
    final sec = int.parse(m.group(2)!);
    final frac = m.group(3);
    final part = frac == null
        ? 0.0
        : int.parse(frac) / math.pow(10, frac.length);
    return min * 60 + sec + part;
  }

  /// Nombres de cabecera de sección (sin espacios, guiones ni números) → tipo.
  static const _sectionHeaders = <String, SectionType>{
    'intro': SectionType.intro,
    '인': SectionType.intro,
    '인트로': SectionType.intro,
    '전주': SectionType.intro,
    'introduccion': SectionType.intro,
    'introducción': SectionType.intro,
    'verse': SectionType.verse,
    'verso': SectionType.verse,
    'versos': SectionType.verse,
    'estrofa': SectionType.verse,
    '절': SectionType.verse,
    '버스': SectionType.verse,
    'prechorus': SectionType.preChorus,
    'pre': SectionType.preChorus,
    '프리': SectionType.preChorus,
    '프리코러스': SectionType.preChorus,
    'precoro': SectionType.preChorus,
    'preestribillo': SectionType.preChorus,
    'chorus': SectionType.chorus,
    '코러스': SectionType.chorus,
    '후렴': SectionType.chorus,
    '싸비': SectionType.chorus,
    'coro': SectionType.chorus,
    'estribillo': SectionType.chorus,
    'refrain': SectionType.chorus,
    'bridge': SectionType.bridge,
    '브릿지': SectionType.bridge,
    '브리지': SectionType.bridge,
    'puente': SectionType.bridge,
    'outro': SectionType.outro,
    '아웃': SectionType.outro,
    '아웃트로': SectionType.outro,
    '후주': SectionType.outro,
    'final': SectionType.outro,
  };

  /// Pone fin a cada línea: donde empieza la siguiente (o [length] en la última).
  static List<LyricLine> _withEnds(List<LyricLine> lines, double length) {
    final out = <LyricLine>[];
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      final next = i + 1 < lines.length ? lines[i + 1] : null;
      final double end;
      if (l.at != null) {
        final base = next?.at != null
            ? next!.at!
            : (length > 0 ? length : l.at! + 4);
        end = math.max(l.at!, base);
      } else {
        end = length > 0 ? length : 0;
      }
      out.add(l.withEnd(end));
    }
    return out;
  }

  /// Misma letra con los fines recalculados (tras poner o quitar horas).
  Lyrics normalizedEnds() => withLines(_withEnds(lines, length));

  /// Pares (oída, escrita) por programación dinámica: sustituir cuesta 1 − parecido y
  /// saltarse una palabra 0,7 (así una palabra mal oída se empareja con la buena en su sitio).
  static List<(int, int)> _alignWords(List<String> a, List<String> b) {
    const gap = 0.7;
    final na = [for (final s in a) _norm(s)],
        nb = [for (final s in b) _norm(s)];
    final n = a.length, m = b.length;
    final d = List.generate(n + 1, (_) => List<double>.filled(m + 1, 0));
    for (var i = 1; i <= n; i++) {
      d[i][0] = i * gap;
    }
    for (var j = 1; j <= m; j++) {
      d[0][j] = j * gap;
    }
    for (var i = 1; i <= n; i++) {
      for (var j = 1; j <= m; j++) {
        d[i][j] = math.min(
          d[i - 1][j - 1] + 1 - _similar(na[i - 1], nb[j - 1]),
          math.min(d[i - 1][j], d[i][j - 1]) + gap,
        );
      }
    }
    final out = <(int, int)>[];
    var i = n, j = m;
    while (i > 0 && j > 0) {
      final sub = d[i - 1][j - 1] + 1 - _similar(na[i - 1], nb[j - 1]);
      if ((d[i][j] - sub).abs() < 1e-9) {
        out.add((i - 1, j - 1));
        i--;
        j--;
      } else if ((d[i][j] - (d[i - 1][j] + gap)).abs() < 1e-9) {
        i--;
      } else {
        j--;
      }
    }
    return out.reversed.toList();
  }

  /// Minúsculas, sin tildes ni signos.
  static String _norm(String s) {
    const from = 'áàäâéèëêíìïîóòöôúùüûñç', to = 'aaaaeeeeiiiioooouuuunc';
    final b = StringBuffer();
    for (final r in s.toLowerCase().runes) {
      final c = String.fromCharCode(r);
      final i = from.indexOf(c);
      if (i >= 0) {
        b.write(to[i]);
      } else if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(c)) {
        b.write(c);
      }
    }
    return b.toString();
  }

  /// Parecido de 0 a 1 según la distancia de edición entre letras.
  static double _similar(String a, String b) {
    if (a == b) return 1;
    if (a.isEmpty || b.isEmpty) return 0;
    var prev = List<int>.generate(b.length + 1, (j) => j);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, i);
      for (var j = 1; j <= b.length; j++) {
        cur[j] = math.min(
          prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
          math.min(prev[j], cur[j - 1]) + 1,
        );
      }
      prev = cur;
    }
    return 1 - prev[b.length] / math.max(a.length, b.length);
  }

  /// Tiempos de las palabras sin pareja: entre dos conocidas, repartidas por igual; en los
  /// extremos, a [_wordStep] s de la conocida más cercana. Nunca van hacia atrás.
  static List<double> _fillTimes(List<double?> t, double length) {
    final out = List<double>.filled(t.length, 0);
    final known = [
      for (var i = 0; i < t.length; i++)
        if (t[i] != null) i,
    ];
    if (known.isEmpty) {
      // Nada que alinear: repartidas por toda la canción.
      for (var i = 0; i < t.length; i++) {
        out[i] = length * i / math.max(1, t.length);
      }
      return out;
    }
    for (var i = 0; i < t.length; i++) {
      final v = t[i];
      if (v != null) {
        out[i] = v;
        continue;
      }
      final next = known.indexWhere((k) => k > i);
      final prevK = next == -1
          ? known.last
          : (next == 0 ? -1 : known[next - 1]);
      final nextK = next == -1 ? -1 : known[next];
      if (prevK < 0) {
        out[i] = math.max(0, t[nextK]! - _wordStep * (nextK - i));
      } else if (nextK < 0) {
        out[i] = t[prevK]! + _wordStep * (i - prevK);
        if (length > 0) out[i] = math.min(out[i], length);
      } else {
        out[i] =
            t[prevK]! + (t[nextK]! - t[prevK]!) * (i - prevK) / (nextK - prevK);
      }
    }
    for (var i = 1; i < out.length; i++) {
      if (out[i] < out[i - 1]) out[i] = out[i - 1];
    }
    return out;
  }

  /// Lo que oyó Whisper la primera vez: se guarda aparte al corregir, para alinear siempre
  /// contra ello y poder volver.
  static const _heardFile = 'lyrics.heard.json';

  /// Guarda la letra escrita por el usuario (ver [align]) y la devuelve.
  static Future<Lyrics> saveManual(String stemsDir, String text) async {
    final main = File('$stemsDir/lyrics.json');
    final heardFile = File('$stemsDir/$_heardFile');
    if (!heardFile.existsSync()) await main.copy(heardFile.path);
    final heard = parse(await heardFile.readAsString());
    final l = align(heard, text);
    await main.writeAsString(l.toJson(), flush: true);
    return l;
  }

  /// Vuelve a la letra sacada de la voz (null si nunca se corrigió).
  static Future<Lyrics?> restoreHeard(String stemsDir) async {
    final heardFile = File('$stemsDir/$_heardFile');
    if (!heardFile.existsSync()) return null;
    await heardFile.copy('$stemsDir/lyrics.json');
    await heardFile.delete();
    return parse(await File('$stemsDir/lyrics.json').readAsString());
  }

  /// Parte las palabras de un segmento en líneas (ver [parse]).
  static List<LyricLine> splitSegment(List<LyricWord> words, double end) {
    final groups = <List<LyricWord>>[[]];
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      if (i > 0 && groups.last.isNotEmpty) {
        final gap = w.time - words[i - 1].time;
        final capital = _startsUpper(w.text);
        if (gap >= _breakAlways || (capital && gap >= _breakWithCapital)) {
          groups.add([]);
        }
      }
      groups.last.add(w);
    }
    // Las demasiado largas, por su mayor pausa (repetido hasta que quepan).
    final fitted = <List<LyricWord>>[];
    void fit(List<LyricWord> g) {
      if (g.length <= _maxWords) {
        fitted.add(g);
        return;
      }
      var cut = 1;
      var best = -1.0;
      for (var i = 2; i < g.length - 1; i++) {
        final gap = g[i].time - g[i - 1].time;
        if (gap > best) {
          best = gap;
          cut = i;
        }
      }
      fit(g.sublist(0, cut));
      fit(g.sublist(cut));
    }

    groups.forEach(fit);
    return [
      for (var i = 0; i < fitted.length; i++)
        LyricLine(
          fitted[i],
          i + 1 < fitted.length ? fitted[i + 1].first.time : end,
        ),
    ];
  }

  static bool _startsUpper(String s) {
    if (s.isEmpty) return false;
    final c = String.fromCharCode(s.runes.first);
    return c != c.toLowerCase() && c == c.toUpperCase();
  }

  /// Línea que suena en [sec]: la última que ya empezó (−1 antes de la primera).
  ///
  /// En la letra escrita o importada por el usuario solo cuentan las líneas con hora
  /// ([LyricLine.at]); una línea sin hora nunca se resalta.
  int lineAt(double sec) {
    if (source != sourceHeard) return timedLineAt(sec);
    var lo = 0, hi = lines.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].start <= sec) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }

  /// Línea con hora ([LyricLine.at]) que suena en [sec]: la de hora más grande que ya
  /// pasó (−1 si ninguna).
  int timedLineAt(double sec) {
    var best = -1;
    var bestAt = double.negativeInfinity;
    for (var i = 0; i < lines.length; i++) {
      final a = lines[i].at;
      if (a != null && a <= sec && a >= bestAt) {
        best = i;
        bestAt = a;
      }
    }
    return best;
  }

  /// La línea que suena y la siguiente en [sec] (Stage Mode: ahora / luego).
  ///
  /// Si todavía no empezó ninguna, ahora = −1 y luego = 0. Si ya no hay siguiente, −1.
  ({int now, int next}) linesNowNext(double sec) {
    final cur = hasTiming ? lineAt(sec) : -1;
    if (cur < 0) return (now: -1, next: lines.isEmpty ? -1 : 0);
    return (now: cur, next: cur + 1 < lines.length ? cur + 1 : -1);
  }

  /// Copia con la etiqueta de sección de la línea [index] cambiada (null la quita).
  Lyrics withLineSection(int index, SectionType? type) {
    if (index < 0 || index >= lines.length) return this;
    final next = [...lines];
    next[index] = next[index].withSection(type);
    return withLines(next);
  }

  /// Copia con la hora de la línea [index] puesta a [sec] (null la quita).
  Lyrics withLineTime(int index, double? sec) {
    if (index < 0 || index >= lines.length) return this;
    final next = [...lines];
    next[index] = next[index].withAt(sec);
    return withLines(_withEnds(next, length));
  }

  /// Copia sin ninguna hora de línea (la letra queda para sincronizar de nuevo).
  Lyrics withTimesCleared() =>
      withLines(_withEnds([for (final l in lines) l.withAt(null)], length));

  /// Copia con las etiquetas de sección de [byLine] puestas por índice de línea.
  /// Si [clearOthers] es verdad, las líneas que no están en el mapa se quedan sin etiqueta.
  Lyrics withSections(
    Map<int, SectionType> byLine, {
    bool clearOthers = false,
  }) {
    final next = <LyricLine>[];
    for (var i = 0; i < lines.length; i++) {
      final t = byLine[i];
      if (t != null) {
        next.add(lines[i].withSection(t));
      } else if (clearOthers) {
        next.add(lines[i].withSection(null));
      } else {
        next.add(lines[i]);
      }
    }
    return withLines(next);
  }

  /// Párrafos (bloques de líneas seguidas con el mismo [LyricLine.para]) con su
  /// propuesta de sección, determinista y sin red ni modelos:
  ///  - un bloque que aparece 2 veces o más (mismo texto) → 후렴(chorus)
  ///  - los bloques únicos de la parte de adelante → 절(verse)
  ///  - un bloque único y corto de la parte de atrás → 브릿지(bridge)
  List<SectionBlockSuggestion> suggestSectionBlocks() {
    if (lines.isEmpty) return const [];
    final blocks = <List<int>>[];
    for (var i = 0; i < lines.length; i++) {
      if (i == 0 || lines[i].para != lines[i - 1].para) {
        blocks.add([i]);
      } else {
        blocks.last.add(i);
      }
    }
    String key(List<int> b) =>
        b.map((i) => _blockKey(lines[i].text)).join('\n');
    final keys = [for (final b in blocks) key(b)];
    final counts = <String, int>{};
    for (final k in keys) {
      counts[k] = (counts[k] ?? 0) + 1;
    }
    bool repeated(int i) => counts[keys[i]]! >= 2;
    var lastChorus = -1;
    for (var i = 0; i < blocks.length; i++) {
      if (repeated(i)) lastChorus = i;
    }
    final maxLines = blocks.map((b) => b.length).reduce(math.max);
    bool isShort(int i) =>
        blocks[i].length <= 2 || blocks[i].length * 2 <= maxLines;
    final out = <SectionBlockSuggestion>[];
    for (var i = 0; i < blocks.length; i++) {
      final SectionType type;
      if (repeated(i)) {
        type = SectionType.chorus;
      } else if (lastChorus < 0) {
        // Sin 후렴: la mitad de adelante es 절, y detrás solo lo corto es 브릿지.
        type = i < blocks.length / 2
            ? SectionType.verse
            : (isShort(i) ? SectionType.bridge : SectionType.verse);
      } else if (i < lastChorus) {
        type = SectionType.verse;
      } else {
        // Después del last 후렴: un bloque único y corto es 브릿지.
        type = isShort(i) ? SectionType.bridge : SectionType.verse;
      }
      out.add(
        SectionBlockSuggestion(
          lines: blocks[i],
          type: type,
          repeated: repeated(i),
        ),
      );
    }
    return out;
  }

  /// Lo mismo que [suggestSectionBlocks] como índice de línea → sección.
  Map<int, SectionType> suggestSections() {
    final out = <int, SectionType>{};
    for (final b in suggestSectionBlocks()) {
      for (final i in b.lines) {
        out[i] = b.type;
      }
    }
    return out;
  }

  static String _blockKey(String text) =>
      text.toLowerCase().replaceAll(RegExp("[\\s.,!?~…·\\-–—\"'“”‘’()]+"), '');

  /// La letra en formato .lrc (solo las líneas con hora), con cabeceras de sección.
  String toLrc() {
    final b = StringBuffer();
    SectionType? lastSection;
    int? lastPara;
    for (final l in lines) {
      final at = l.at;
      if (at == null) continue;
      if (l.section != null && l.section != lastSection) {
        b.writeln('[${_lrcHeader(l.section!)}]');
        lastSection = l.section;
      }
      if (lastPara != null && l.para != lastPara) b.writeln();
      lastPara = l.para;
      b.writeln('[${_lrcTime(at)}] ${l.text}');
    }
    return b.toString();
  }

  static String _lrcTime(double sec) {
    final cs = (sec * 100).round();
    final mm = cs ~/ 6000;
    final ss = (cs ~/ 100) % 60;
    final cc = cs % 100;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(mm)}:${two(ss)}.${two(cc)}';
  }

  static String _lrcHeader(SectionType t) => switch (t) {
    SectionType.intro => 'Intro',
    SectionType.verse => 'Verse',
    SectionType.preChorus => 'Pre-Chorus',
    SectionType.chorus => 'Chorus',
    SectionType.bridge => 'Bridge',
    SectionType.outro => 'Outro',
  };

  /// Nombre del .lrc que acompaña a `lyrics.json` (compatible con otros programas).
  static const lrcFile = 'lyrics.lrc';

  static int _saveSeq = 0;

  /// Guarda la letra escrita/importada por el usuario: `lyrics.json` (formato propio)
  /// y `lyrics.lrc` si hay horas. Escribe a un temporal y lo renombra.
  ///
  /// Es síncrono a propósito: el texto pesa unos pocos KB y así dos toques seguidos
  /// («지금 찍기» dos veces) nunca se pisan ni dejan la UI esperando al disco.
  static Lyrics saveUser(String stemsDir, Lyrics lyrics) {
    final out = lyrics.isUserLyrics ? lyrics.normalizedEnds() : lyrics;
    final json = File('$stemsDir/lyrics.json');
    final tmp = File(
      '${json.path}.${DateTime.now().microsecondsSinceEpoch}-${_saveSeq++}.tmp',
    );
    try {
      tmp.writeAsStringSync(out.toJson(), flush: true);
      tmp.renameSync(json.path);
    } catch (_) {
      if (tmp.existsSync()) tmp.deleteSync();
      rethrow;
    }
    final lrc = File('$stemsDir/$lrcFile');
    if (out.isUserLyrics && out.hasTiming) {
      final tmpL = File(
        '${lrc.path}.${DateTime.now().microsecondsSinceEpoch}-${_saveSeq++}.tmp',
      );
      try {
        tmpL.writeAsStringSync(out.toLrc(), flush: true);
        tmpL.renameSync(lrc.path);
      } catch (_) {
        if (tmpL.existsSync()) tmpL.deleteSync();
        rethrow;
      }
    } else if (lrc.existsSync()) {
      lrc.deleteSync();
    }
    return out;
  }

  /// Acordes que empiezan durante cada línea, sobre la palabra que se canta en ese momento.
  /// El acorde que ya sonaba al empezar la línea va sobre la primera palabra (como en un
  /// cancionero), salvo que sea el mismo que cerró la línea anterior.
  List<List<PlacedChord>> placeChords(ChordChart chart) {
    final out = <List<PlacedChord>>[];
    String? last;
    for (final line in lines) {
      final placed = <PlacedChord>[];
      final first = chart.indexAt(line.start);
      final ws = line.words;
      if (first >= 0 && !chart.chords[first].isNone) {
        final c = chart.chords[first];
        if (c.label != last) placed.add(PlacedChord(0, c));
        last = c.label;
      }
      for (var ci = first + 1; ci < chart.chords.length; ci++) {
        final c = chart.chords[ci];
        if (c.time >= line.end) break;
        if (c.isNone || c.label == last) continue;
        // Palabra que se está cantando cuando entra el acorde.
        var wi = 0;
        while (wi + 1 < ws.length && ws[wi + 1].time <= c.time) {
          wi++;
        }
        // Dos acordes sobre la misma palabra: se queda el último.
        if (placed.isNotEmpty && placed.last.word == wi) placed.removeLast();
        placed.add(PlacedChord(wi, c));
        last = c.label;
      }
      out.add(placed);
    }
    return out;
  }

  /// Lee `lyrics.json` si ya existe (null si no se ha transcrito o está dañado).
  /// Si no hay `lyrics.json`, mira `lyrics.lrc`.
  static Future<Lyrics?> cached(String stemsDir) async {
    try {
      return parse(await File('$stemsDir/lyrics.json').readAsString());
    } on FileSystemException {
      // Sin json: se prueba el .lrc.
    } on FormatException {
      // Json dañado: se prueba el .lrc.
    } on TypeError {
      // Json con otra forma: se prueba el .lrc.
    }
    try {
      final raw = await File('$stemsDir/$lrcFile').readAsString();
      final l = parseLrc(raw);
      return l.lines.isEmpty ? null : l;
    } on Object {
      return null;
    }
  }

  /// Transcribe la voz en otro Isolate y escribe `lyrics.json`. [onProgress] recibe de 0 a 1.
  /// [language]: «es», «en»… o «auto». Lanza StateError si falta el modelo o falla.
  static Future<Lyrics> transcribe(
    String stemsDir, {
    required String modelPath,
    required int threads,
    String language = 'auto',
    void Function(double)? onProgress,
  }) async {
    if (!File(modelPath).existsSync()) {
      throw StateError(
        tr(
          'Falta el modelo de voz ($lyricsModelFile)',
          'Missing speech model ($lyricsModelFile)',
          '음성 인식 모델이 없어요 ($lyricsModelFile)',
        ),
      );
    }
    final file = File('$stemsDir/lyrics.json');
    // Una transcripción nueva deja sin sentido la guardada para corregir.
    final heard = File('$stemsDir/$_heardFile');
    if (heard.existsSync()) await heard.delete();
    final prog = calloc<Float>();
    final poll = Timer.periodic(const Duration(milliseconds: 250), (_) {
      onProgress?.call(prog.value.clamp(0.0, 1.0));
    });
    try {
      final error = await _transcribe(
        stemsDir,
        modelPath,
        file.path,
        language,
        threads,
        prog.address,
      );
      if (error != null) throw StateError(error);
      onProgress?.call(1);
      return parse(await file.readAsString());
    } finally {
      poll.cancel();
      calloc.free(prog);
    }
  }
}

/// En función aparte: el cierre que va al Isolate solo debe ver valores que se puedan enviar.
Future<String?> _transcribe(
  String stemsDir,
  String modelPath,
  String jsonPath,
  String language,
  int threads,
  int progressAddr,
) => Isolate.run(() {
  final lib = OpenStemsLib.load();
  const errLen = 512;
  final err = calloc<Uint8>(errLen).cast<Utf8>();
  final dir = stemsDir.toNativeUtf8();
  final model = modelPath.toNativeUtf8();
  final out = jsonPath.toNativeUtf8();
  final lang = language.toNativeUtf8();
  try {
    final rc = lib.lyricsTranscribe(
      dir,
      model,
      out,
      lang,
      threads,
      Pointer<Float>.fromAddress(progressAddr),
      err,
      errLen,
    );
    return rc == OsResult.ok ? null : err.toDartString();
  } finally {
    calloc.free(err);
    calloc.free(dir);
    calloc.free(model);
    calloc.free(out);
    calloc.free(lang);
  }
});
