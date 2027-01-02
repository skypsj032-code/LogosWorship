// Insignia MR / AR y hoja para elegir el tipo de una canción.
//
//  - [TrackKindBadge]: píldora pequeña con «MR» (primaryContainer) o «AR»
//    (tertiaryContainer). Si se pasa [onTap] es un botón de 48×48 dp como mínimo
//    (M3): en el mezclador se toca para cambiar el tipo.
//  - [showTrackKindSheet]: hoja de dos opciones («MR 반주» / «AR 원곡») que se
//    muestra al importar, con la sugerencia del nombre ya marcada.
import 'package:flutter/material.dart';

import '../engine/track_kind.dart';
import '../i18n.dart';
import 'palette.dart';
import 'theme.dart';

/// Texto de ayuda de la sugerencia (para la hoja de importar o el mezclador).
String trackKindHintText(TrackKindGuess guess) => switch (guess.hint) {
  TrackKindHint.name => tr(
    'Por el nombre parece ${guess.kind.label}. Puedes cambiarlo.',
    'The name suggests ${guess.kind.label}. You can change it.',
    '이름을 보면 ${guess.kind.label} 같아요. 다르면 바꿔 주세요.',
  ),
  TrackKindHint.vocalsMuted => tr(
    'La voz está silenciada en la mezcla guardada: ${guess.kind.label}.',
    'Vocals are muted in the saved mix: ${guess.kind.label}.',
    '보컬이 음소거된 믹스예요: ${guess.kind.label}. 다르면 바꿔 주세요.',
  ),
  TrackKindHint.none => tr(
    'El nombre no dice si es MR o AR. Elige uno.',
    'The name doesn\'t tell MR from AR. Pick one.',
    '이름에 힌트가 없어요. MR 또는 AR을 골라 주세요.',
  ),
};

/// Etiqueta de las dos opciones (siempre con el nombre en claro).
String trackKindOptionLabel(TrackKind kind) => switch (kind) {
  TrackKind.mr => 'MR ${tr('acomp.', 'backing', '반주')}',
  TrackKind.ar => 'AR ${tr('original', 'original', '원곡')}',
  TrackKind.unknown => trackKindOptionLabel(TrackKind.mr),
};

/// Insignia tonal de tipo. Sin [onTap] es solo texto (lista, Stage Mode);
/// con [onTap] la zona táctil mide al menos 48×48 dp.
class TrackKindBadge extends StatelessWidget {
  const TrackKindBadge({
    super.key,
    required this.kind,
    this.onTap,
    this.compact = true,
    this.scheme,
  });

  final TrackKind kind;
  final VoidCallback? onTap;

  /// Píldora pequeña (por defecto). Solo afecta al texto; la zona táctil sigue
  /// siendo de 48 dp cuando [onTap] no es null.
  final bool compact;

  /// Colores a usar (Stage Mode fija los oscuros; el resto hereda del tema).
  final ColorScheme? scheme;

  @override
  Widget build(BuildContext context) {
    final cs = scheme ?? Theme.of(context).colorScheme;
    final Color bg;
    final Color fg;
    switch (kind) {
      case TrackKind.mr:
        bg = cs.primaryContainer;
        fg = cs.onPrimaryContainer;
      case TrackKind.ar:
        bg = cs.tertiaryContainer;
        fg = cs.onTertiaryContainer;
      case TrackKind.unknown:
        bg = cs.surfaceContainerHighest;
        fg = cs.onSurfaceVariant;
    }
    final pill = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 6,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.full),
      ),
      child: Text(
        kind.badge,
        maxLines: 1,
        style: TextStyle(
          color: fg,
          fontSize: compact ? 12 : 15,
          fontWeight: FontWeight.w900,
          height: 1.15,
          letterSpacing: 0.3,
          fontFeatures: Palette.tabular,
        ),
      ),
    );
    final body = Semantics(
      label: kind.label,
      button: onTap != null,
      child: ExcludeSemantics(child: pill),
    );
    final tap = onTap;
    if (tap == null) return body;
    return Material(
      color: Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tap,
        customBorder: const StadiumBorder(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: Sizes.minTouchTarget,
            minHeight: Sizes.minTouchTarget,
          ),
          child: Center(widthFactor: 1, heightFactor: 1, child: body),
        ),
      ),
    );
  }
}

/// Abre la hoja «¿MR o AR?» y devuelve la elección, o null si se cancela.
Future<TrackKind?> showTrackKindSheet(
  BuildContext context, {
  required String name,
  required TrackKind initial,
  required TrackKindGuess guess,
  required String confirmLabel,
}) => showModalBottomSheet<TrackKind>(
  context: context,
  isScrollControlled: true,
  builder: (context) => TrackKindSheet(
    name: name,
    initial: initial,
    guess: guess,
    confirmLabel: confirmLabel,
  ),
);

/// Hoja de dos opciones: MR (acompañamiento) o AR (original).
class TrackKindSheet extends StatefulWidget {
  const TrackKindSheet({
    super.key,
    required this.name,
    required this.initial,
    required this.guess,
    required this.confirmLabel,
  });

  /// Nombre del archivo, carpeta o canción que se está importando.
  final String name;

  /// Opción marcada al abrir (nunca [TrackKind.unknown]).
  final TrackKind initial;

  /// Sugerencia que se explica en la hoja.
  final TrackKindGuess guess;

  /// Texto del botón de confirmar («Separar esta canción»…).
  final String confirmLabel;

  @override
  State<TrackKindSheet> createState() => _TrackKindSheetState();
}

class _TrackKindSheetState extends State<TrackKindSheet> {
  late TrackKind _selected = widget.initial == TrackKind.ar
      ? TrackKind.ar
      : TrackKind.mr;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final hint = trackKindHintText(widget.guess);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                tr('¿MR o AR?', 'MR or AR?', 'MR인가요, AR인가요?'),
                style: t.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.name,
              key: const ValueKey('kind-sheet-name'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              hint,
              key: const ValueKey('kind-sheet-hint'),
              style: t.bodyMedium?.copyWith(color: Palette.muted),
            ),
            const SizedBox(height: 16),
            SegmentedButton<TrackKind>(
              key: const ValueKey('kind-sheet-toggle'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: TrackKind.mr,
                  label: Text(
                    trackKindOptionLabel(TrackKind.mr),
                    key: const ValueKey('kind-option-mr'),
                  ),
                ),
                ButtonSegment(
                  value: TrackKind.ar,
                  label: Text(
                    trackKindOptionLabel(TrackKind.ar),
                    key: const ValueKey('kind-option-ar'),
                  ),
                ),
              ],
              selected: {_selected},
              onSelectionChanged: (v) => setState(() => _selected = v.first),
            ),
            const SizedBox(height: 10),
            Text(
              tr(
                'MR es la pista sin voz (acompañamiento); AR es la canción original con voz.',
                'MR is the backing track without vocals; AR is the original song with vocals.',
                'MR은 보컬 없는 반주, AR은 원곡(보컬 포함)이에요.',
              ),
              textAlign: TextAlign.center,
              style: t.bodySmall?.copyWith(color: Palette.muted),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                TextButton(
                  key: const ValueKey('kind-cancel'),
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('Cancelar', 'Cancel', '취소')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('kind-confirm'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: () => Navigator.pop(context, _selected),
                    child: Text(widget.confirmLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
