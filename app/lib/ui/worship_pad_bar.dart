// 12키 워십 패드 바: 켜기/끄기, 12키(C~B) 선택, Tone·Motion·Volume, 정지·멘트 시 패드 유지.
//
// 곡 사이 정지·멘트 구간을 부드럽게 채워 주는 패드(샘플 없이 합성)의 조작부다.
// 상태(키·단계·슬라이더)는 믹서 화면이 들고, 이 위젯은 보여 주고 알리기만 한다.
// Material 3: surfaceContainerLow 카드 하나로 묶고, 칩·스위치·슬라이더는 48 dp 터치 영역.
import '../i18n.dart';

import 'package:flutter/material.dart';

import '../engine/worship_pad.dart';
import 'palette.dart';
import 'theme.dart';

class WorshipPadBar extends StatelessWidget {
  const WorshipPadBar({
    super.key,
    required this.state,
    required this.onEnabled,
    required this.onKey,
    required this.onTone,
    required this.onMotion,
    required this.onVolume,
    required this.onKeep,
  });

  /// 지금 패드 설정과 상태.
  final WorshipPadState state;

  /// 패드 스위치를 켜거나 껐을 때.
  final ValueChanged<bool> onEnabled;

  /// 12키 중 하나를 눌렀을 때.
  final ValueChanged<PadKey> onKey;

  /// Tone 슬라이더 0~1.
  final ValueChanged<double> onTone;

  /// Motion 슬라이더 0~1.
  final ValueChanged<double> onMotion;

  /// Volume 슬라이더 0~1.
  final ValueChanged<double> onVolume;

  /// Keep Pad 토글. 켜면 정지·멘트 때 패드를 유지하고, 끄면 페이드아웃한다.
  final ValueChanged<bool> onKeep;

  static String _secText(double s) =>
      s == s.roundToDouble() ? s.round().toString() : s.toStringAsFixed(1);

  /// 머리줄 옆의 짧은 상태 안내.
  String get _status {
    if (!state.enabled) return tr('Apagado', 'Off', '꺼짐');
    final k = state.key.label;
    switch (state.phase) {
      case PadPhase.off:
        return tr('Apagado', 'Off', '꺼짐');
      case PadPhase.fadingOut:
        final s = _secText(state.fadeOutSec);
        return tr('Desvaneciendo · $s s', 'Fading out · $s s', '$s초 페이드아웃 중');
      case PadPhase.crossfading:
        return tr('Cambiando a $k…', 'Changing to $k…', '$k 키로 전환 중…');
      case PadPhase.sounding:
        if (state.held) {
          return tr('Sostenido en $k', 'Held on $k', '$k 키 유지 중');
        }
        return tr('Sonando en $k', 'Sounding $k', '$k 키 재생 중');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final small = t.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
      fontFeatures: Palette.tabular,
    );
    final empty = !state.enabled;
    final sec = _secText(state.fadeOutSec);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Material(
        key: const ValueKey('pad-card'),
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.lg),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Spacing.md,
            12,
            Spacing.sm + Spacing.xs,
            12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.waves_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: Spacing.sm),
                  Text(
                    tr('Pad de adoración', 'Worship pad', '워십 패드'),
                    style: t.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Expanded(
                    child: Text(
                      _status,
                      style: small?.copyWith(
                        color: state.sounding
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Switch(
                    key: const ValueKey('pad-toggle'),
                    value: state.enabled,
                    onChanged: onEnabled,
                  ),
                ],
              ),
              const SizedBox(height: Spacing.sm),
              Padding(
                padding: const EdgeInsets.only(right: Spacing.sm),
                child: Wrap(
                  spacing: Spacing.sm - 2,
                  runSpacing: Spacing.sm - 2,
                  children: [for (final k in PadKey.values) _keyChip(k, cs)],
                ),
              ),
              const SizedBox(height: Spacing.md),
              _slider(
                context,
                sliderKey: const ValueKey('pad-tone'),
                label: tr('Tono', 'Tone', '톤'),
                hint: tr('Cálido ↔ Brillante', 'Warm ↔ Bright', '따뜻함 ↔ 밝음'),
                value: state.tone,
                onChanged: onTone,
              ),
              _slider(
                context,
                sliderKey: const ValueKey('pad-motion'),
                label: tr('Movimiento', 'Motion', '모션'),
                hint: tr('Fijo ↔ Lento', 'Still ↔ Slow', '정지 ↔ 느린 변화'),
                value: state.motion,
                onChanged: onMotion,
              ),
              _slider(
                context,
                sliderKey: const ValueKey('pad-volume'),
                label: tr('Volumen', 'Volume', '볼륨'),
                hint: tr('Nivel del pad', 'Pad level', '패드 소리 크기'),
                value: state.volume,
                onChanged: onVolume,
              ),
              const SizedBox(height: Spacing.xs),
              SwitchListTile(
                key: const ValueKey('pad-keep'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  tr(
                    'Mantener el pad al parar',
                    'Keep pad on stop',
                    '정지·멘트 시 패드 유지',
                  ),
                  style: t.bodyMedium?.copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  state.keepOnStop
                      ? tr(
                          'El pad sigue durante el aviso o la oración',
                          'The pad keeps playing through the message or prayer',
                          '멘트·기도 동안 패드가 이어져요',
                        )
                      : tr(
                          'Al parar, se desvanece en $sec s',
                          'On stop it fades out over $sec s',
                          '정지하면 $sec초 동안 페이드아웃해요',
                        ),
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                value: state.keepOnStop,
                onChanged: onKeep,
              ),
              if (empty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    tr(
                      'Enciéndelo y el pad llena los huecos entre canciones',
                      'Turn it on and the pad fills the gaps between songs',
                      '켜 두면 곡 사이와 멘트 구간을 패드가 채워요',
                    ),
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 12키 버튼 하나. 고른 키는 primaryContainer 톤으로 채워지고, 터치 영역은 48×48.
  Widget _keyChip(PadKey k, ColorScheme cs) {
    final selected = k == state.key;
    return Tooltip(
      message: '${k.label} · ${k.koreanLabel}',
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: Sizes.minTouchTarget,
          minHeight: Sizes.minTouchTarget,
        ),
        child: ChoiceChip(
          key: ValueKey('pad-key-${k.name}'),
          visualDensity: VisualDensity.standard,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          showCheckmark: false,
          labelPadding: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          side: BorderSide(color: selected ? cs.primary : cs.outlineVariant),
          backgroundColor: cs.surfaceContainerHigh,
          selectedColor: cs.primaryContainer,
          labelStyle: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 14,
            color: selected ? cs.onPrimaryContainer : cs.onSurface,
          ),
          label: Text(k.label),
          selected: selected,
          onSelected: (_) => onKey(k),
        ),
      ),
    );
  }

  /// 이름·보조 설명·값을 한 줄에 두고 아래에 슬라이더를 놓는다.
  Widget _slider(
    BuildContext context, {
    required Key sliderKey,
    required String label,
    required String hint,
    required double value,
    required ValueChanged<double> onChanged,
  }) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final small = t.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
      fontFeatures: Palette.tabular,
      fontWeight: FontWeight.w700,
    );
    final pct = '${(value * 100).round()} %';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              label,
              style: t.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(width: Spacing.sm),
            Expanded(
              child: Text(
                hint,
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(pct, style: small),
          ],
        ),
        const SizedBox(height: 2),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(trackHeight: 4),
          child: Slider(
            key: sliderKey,
            min: 0,
            max: 1,
            divisions: 20,
            value: value.clamp(0.0, 1.0),
            label: pct,
            semanticFormatterCallback: (x) => '$label ${(x * 100).round()} %',
            // 48 dp de alto táctil.
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
