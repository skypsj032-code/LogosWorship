// Mundo visual «Focos de escenario»: escenario a oscuras, cada pista es un foco de su color.
// Los colores salen de los tokens Material 3 de `ui/theme.dart` (roles de color y los cinco
// niveles de surface container); esta clase solo elige entre el modo oscuro y el claro.
import '../i18n.dart';

import 'package:flutter/material.dart';

import '../engine/stem_player.dart';
import 'theme.dart';

/// Elección del usuario: seguir al sistema, claro u oscuro.
enum AppThemeMode {
  dark,
  light,
  system;

  String get label => switch (this) {
    dark => tr('Oscuro', 'Dark', '어둡게'),
    light => tr('Claro', 'Light', '밝게'),
    system => tr('Sistema', 'System', '시스템'),
  };
}

/// Colores de la app. Son getters (no constantes) porque cambian con el modo; al cambiarlo,
/// `OpenStemsApp` repinta todo el árbol. El oscuro es el original (M3 dark, OLED profundo);
/// el claro mantiene los mismos contrastes (texto 4,5:1 o más; las pistas son más oscuras
/// para verse sobre claro).
abstract final class Palette {
  /// Lo fija `OpenStemsApp` antes de construir la interfaz.
  static bool light = false;

  static Color _c(Color dark, Color lightValue) => light ? lightValue : dark;

  // ── Roles M3 (surface + 5 surface containers) ──────────────────────────────
  static Color get bg => _c(DarkTokens.surface, LightTokens.surface);
  static Color get surface =>
      _c(DarkTokens.surfaceContainer, LightTokens.surfaceContainerLowest);
  static Color get surfaceContainerLowest =>
      _c(DarkTokens.surfaceContainerLowest, LightTokens.surfaceContainerLowest);
  static Color get surfaceContainerLow =>
      _c(DarkTokens.surfaceContainerLow, LightTokens.surfaceContainerLow);
  static Color get surfaceContainer =>
      _c(DarkTokens.surfaceContainer, LightTokens.surfaceContainer);
  static Color get surfaceContainerHigh =>
      _c(DarkTokens.surfaceContainerHigh, LightTokens.surfaceContainerHigh);
  static Color get surfaceContainerHighest => _c(
    DarkTokens.surfaceContainerHighest,
    LightTokens.surfaceContainerHighest,
  );
  static Color get onSurface => _c(DarkTokens.onSurface, LightTokens.onSurface);
  static Color get onSurfaceVariant =>
      _c(DarkTokens.onSurfaceVariant, LightTokens.onSurfaceVariant);
  static Color get outline => _c(DarkTokens.outline, LightTokens.outline);
  static Color get outlineVariant =>
      _c(DarkTokens.outlineVariant, LightTokens.outlineVariant);
  static Color get primary => _c(DarkTokens.primary, LightTokens.primary);
  static Color get onPrimary => _c(DarkTokens.onPrimary, LightTokens.onPrimary);
  static Color get primaryContainer =>
      _c(DarkTokens.primaryContainer, LightTokens.primaryContainer);
  static Color get onPrimaryContainer =>
      _c(DarkTokens.onPrimaryContainer, LightTokens.onPrimaryContainer);
  static Color get secondaryContainer =>
      _c(DarkTokens.secondaryContainer, LightTokens.secondaryContainer);
  static Color get onSecondaryContainer =>
      _c(DarkTokens.onSecondaryContainer, LightTokens.onSecondaryContainer);
  static Color get tertiary => _c(DarkTokens.tertiary, LightTokens.tertiary);
  static Color get onTertiary =>
      _c(DarkTokens.onTertiary, LightTokens.onTertiary);
  static Color get tertiaryContainer =>
      _c(DarkTokens.tertiaryContainer, LightTokens.tertiaryContainer);
  static Color get onTertiaryContainer =>
      _c(DarkTokens.onTertiaryContainer, LightTokens.onTertiaryContainer);
  static Color get error => _c(DarkTokens.error, LightTokens.error);
  static Color get onError => _c(DarkTokens.onError, LightTokens.onError);
  static Color get errorContainer =>
      _c(DarkTokens.errorContainer, LightTokens.errorContainer);
  static Color get onErrorContainer =>
      _c(DarkTokens.onErrorContainer, LightTokens.onErrorContainer);
  static Color get success => _c(DarkTokens.success, LightTokens.success);
  static Color get onSuccess => _c(DarkTokens.onSuccess, LightTokens.onSuccess);

  // ── Alias de la app (compatibilidad con el resto de pantallas) ─────────────
  /// Hojas inferiores y elementos activos.
  static Color get raised =>
      _c(DarkTokens.surfaceContainerHigh, LightTokens.surfaceContainerLowest);

  /// Líneas decorativas y bordes de controles.
  static Color get line =>
      _c(DarkTokens.outlineVariant, LightTokens.outlineVariant);
  static Color get text => onSurface;
  // Oscuro: onSurfaceVariant sobre los cinco containers da 7,0:1 o más.
  static Color get muted => onSurfaceVariant;
  // Solo para cosas desactivadas o ya pasadas.
  static Color get faint => _c(DarkTokens.faint, LightTokens.faint);
  // Acordes y «lo que suena ahora».
  static Color get chord => primary;
  // Casilla que suena: oscuro, gris claro que no deslumbra; claro, gris oscuro.
  static Color get nowCell => _c(DarkTokens.nowCell, LightTokens.nowCell);
  static Color get danger => error;

  /// Color de lo que va escrito o dibujado SOBRE un relleno vivo (pista, acorde, píldora).
  static Color get onFill => _c(DarkTokens.onFill, LightTokens.onFill);

  static final _stemDark = {
    Stem.vocals: Color(0xFFA77BFF),
    Stem.drums: Color(0xFFFF8A3D),
    Stem.bass: Color(0xFF4C8DFF),
    Stem.other: Color(0xFF3FCF8E),
    Stem.guitar: Color(0xFFFF6FB5),
    Stem.piano: Color(0xFF3CC8E6),
  };
  static final _stemLight = {
    Stem.vocals: Color(0xFF6B3FD6),
    Stem.drums: Color(0xFFB8530A),
    Stem.bass: Color(0xFF1F5FD6),
    Stem.other: Color(0xFF12805A),
    Stem.guitar: Color(0xFFC21F7E),
    Stem.piano: Color(0xFF0A7F96),
  };
  static Map<Stem, Color> get stem => light ? _stemLight : _stemDark;

  /// Color de cualquier pista: las de una secuencia repiten la paleta.
  static Color of(Stem s) => stem[s] ?? stem[order[s.index % order.length]]!;

  /// Orden en pantalla (el motor usa drums, bass, other, vocals, guitar, piano).
  /// «Otros» al final: con 6 pistas es lo que queda tras sacar guitarra y piano.
  static const order = [
    Stem.vocals,
    Stem.drums,
    Stem.bass,
    Stem.guitar,
    Stem.piano,
    Stem.other,
  ];

  /// Las pistas de una canción en el orden de pantalla.
  static List<Stem> ordered(List<Stem> stems) => [
    for (final s in stems)
      if (s.isTrack) s,
    for (final s in order)
      if (stems.contains(s)) s,
  ];

  /// Números de ancho fijo: marcas, pulsos y tiempos no bailan al cambiar.
  static const tabular = [FontFeature.tabularFigures()];

  static ColorScheme colorScheme() =>
      light ? lightColorScheme() : darkColorScheme();

  static ThemeData theme() => buildAppTheme(colorScheme(), light: light);
}

String fmtTime(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
