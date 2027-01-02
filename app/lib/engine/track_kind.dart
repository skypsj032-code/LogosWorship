// Tipo de pista de una canción: MR (acompañamiento, sin voz) o AR (original con voz).
//
// Se guarda en `song.json` junto a las pistas (`{"kind":"mr"}` / `{"kind":"ar"}`).
// Las canciones antiguas no tienen el archivo: se deduce del nombre (pistas como «MR»,
// «inst», «반주», «AR», «원곡»…) y, si no hay pista en el nombre, de si la voz está
// silenciada en la mezcla guardada. Si aun así no se sabe, queda [TrackKind.unknown]
// y el usuario lo elige con un toque. Nada de esto depende de Flutter.
import 'dart:convert';
import 'dart:io';

import '../i18n.dart';

/// MR (acompañamiento) · AR (canción original) · unknown (sin elegir).
enum TrackKind {
  mr('mr'),
  ar('ar'),
  unknown('unknown');

  const TrackKind(this.id);

  /// Valor que se guarda en `song.json` y se pasa a la interfaz nativa.
  final String id;

  static TrackKind parse(Object? raw) => switch (raw) {
    'mr' => TrackKind.mr,
    'ar' => TrackKind.ar,
    _ => TrackKind.unknown,
  };

  /// Texto corto de la insignia.
  String get badge => switch (this) {
    TrackKind.mr => 'MR',
    TrackKind.ar => 'AR',
    TrackKind.unknown => '?',
  };

  /// Nombre largo para accesibilidad, avisos y hojas de selección.
  String get label => switch (this) {
    TrackKind.mr => tr('MR · acompañamiento', 'MR · backing track', 'MR · 반주'),
    TrackKind.ar => tr('AR · original', 'AR · original', 'AR · 원곡'),
    TrackKind.unknown => tr('Tipo sin definir', 'Type not set', '유형 미지정'),
  };
}

/// De dónde salió la sugerencia inicial.
enum TrackKindHint { name, vocalsMuted, none }

/// Sugerencia inicial (solo es un valor propuesto: el usuario decide).
class TrackKindGuess {
  const TrackKindGuess(this.kind, this.hint);

  final TrackKind kind;
  final TrackKindHint hint;

  @override
  bool operator ==(Object other) =>
      other is TrackKindGuess && other.kind == kind && other.hint == hint;

  @override
  int get hashCode => Object.hash(kind, hint);

  @override
  String toString() => 'TrackKindGuess($kind, $hint)';
}

// Palabras que delatan MR (acompañamiento). En ASCII se exige que no haya letras
// pegadas (así «guitar» o «star» no cuentan como «ar», ni «Instagram» como «inst»);
// las palabras coreanas van tal cual, también dentro de otra palabra («찬양반주»).
final _mrPattern = RegExp(
  r'(?<![a-z])(mr|inst|instrumental|backing|karaoke|off[ _-]?vocal|no[ _-]?vocal|sin[ _-]?voz)(?![a-z])'
  r'|반주|노래방|무보컬|경음악|연주곡',
  caseSensitive: false,
);
final _arPattern = RegExp(
  r'(?<![a-z])(ar|original|orig)(?![a-z])|원곡|원키',
  caseSensitive: false,
);

/// Sugerencia de tipo a partir del nombre (del archivo, de la carpeta o de la canción)
/// y, en segundo lugar, de si la voz está silenciada en la mezcla guardada.
///
/// Si el nombre trae palabras de los dos tipos a la vez, no se adivina: queda
/// [TrackKind.unknown] y decide el usuario.
TrackKindGuess guessTrackKind(String name, {bool vocalsMuted = false}) {
  final mr = _mrPattern.allMatches(name).length;
  final ar = _arPattern.allMatches(name).length;
  if (mr > 0 || ar > 0) {
    if (mr > ar) return const TrackKindGuess(TrackKind.mr, TrackKindHint.name);
    if (ar > mr) return const TrackKindGuess(TrackKind.ar, TrackKindHint.name);
    return const TrackKindGuess(TrackKind.unknown, TrackKindHint.none);
  }
  if (vocalsMuted) {
    return const TrackKindGuess(TrackKind.mr, TrackKindHint.vocalsMuted);
  }
  return const TrackKindGuess(TrackKind.unknown, TrackKindHint.none);
}

/// Archivo donde se guarda el tipo, junto a las pistas de la canción.
const trackKindFile = 'song.json';

/// Lectura y escritura de `song.json` junto a las pistas.
class TrackKindStore {
  TrackKindStore._();

  static File file(String stemsDir) => File('$stemsDir/$trackKindFile');

  /// Tipo guardado explícitamente, o null si no hay archivo válido.
  static TrackKind? saved(String stemsDir) {
    try {
      final j = jsonDecode(file(stemsDir).readAsStringSync());
      if (j is! Map) return null;
      final k = TrackKind.parse(j['kind']);
      return k == TrackKind.unknown ? null : k;
    } on Object {
      return null; // sin archivo o dañado: se deduce
    }
  }

  /// Tipo efectivo: el guardado o, si no hay, la sugerencia del nombre/los stems.
  /// Nunca lanza: ante cualquier fallo devuelve [TrackKind.unknown].
  static TrackKind load(
    String stemsDir, {
    String name = '',
    bool vocalsMuted = false,
  }) {
    final s = saved(stemsDir);
    if (s != null) return s;
    return guessTrackKind(name, vocalsMuted: vocalsMuted).kind;
  }

  /// Guarda la elección del usuario. Devuelve false si no se pudo escribir.
  /// Conserva otras claves de `song.json` (p. ej. `pair` de la pareja AR/MR).
  static bool save(String stemsDir, TrackKind kind) {
    if (kind == TrackKind.unknown) return false;
    try {
      final dir = Directory(stemsDir);
      if (!dir.existsSync()) return false;
      final map = <String, Object?>{};
      try {
        final j = jsonDecode(file(stemsDir).readAsStringSync());
        if (j is Map) map.addAll(j.cast<String, Object?>());
      } on Object {
        // sin archivo o dañado: solo queda el tipo
      }
      map['kind'] = kind.id;
      file(stemsDir).writeAsStringSync(jsonEncode(map), flush: true);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// ¿La voz está silenciada en `mix.json`? (Pista para canciones ya separadas.)
  static bool vocalsMutedInMix(String stemsDir) {
    try {
      final j = jsonDecode(File('$stemsDir/mix.json').readAsStringSync());
      final muted = (j as Map)['muted'];
      return muted is List && muted.contains('vocals');
    } on Object {
      return false;
    }
  }
}
