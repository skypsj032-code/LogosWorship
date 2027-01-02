// 1회 탭 섹션 마커 바: 섹션 버튼 6개(인·절·프리·후렴·브릿지·아웃)와 저장된 마커 목록.
//
// 곡을 재생하다 섹션이 시작되는 순간 버튼을 한 번 누르면 지금 위치에 마커가 찍히고,
// 목록에서 마커를 누르면 그 시각으로 이동한다. 이름 바꾸기·삭제·되돌리기도 여기서 한다.
// 상태(마커 책)는 화면이 들고, 이 위젯은 보여 주고 알리기만 한다.
// Material 3: surfaceContainerLow 카드, 48 dp 터치 영역, 지금 마커는 primaryContainer 톤.
import '../i18n.dart';

import 'package:flutter/material.dart';

import '../engine/section_markers.dart';
import 'palette.dart';
import 'section_guide.dart';
import 'theme.dart';

class SectionMarkerBar extends StatelessWidget {
  const SectionMarkerBar({
    super.key,
    required this.book,
    required this.onAdd,
    required this.onSeek,
    required this.onDelete,
    required this.onRename,
    this.onUndo,
    this.position,
    this.status,
    this.enabled = true,
  });

  /// 이 곡의 마커들.
  final SectionBook book;

  /// 섹션 버튼을 눌렀을 때. 지금 재생 위치에 마커를 찍는다.
  final ValueChanged<SectionType> onAdd;

  /// 목록의 마커를 눌렀을 때. 그 시작 시각(초)으로 이동한다.
  final ValueChanged<SectionMarker> onSeek;

  /// 마커의 삭제 버튼을 눌렀을 때.
  final ValueChanged<SectionMarker> onDelete;

  /// 이름을 바꿔 저장했을 때(빈 이름이면 기본 이름으로 돌아간다).
  final void Function(SectionMarker marker, String label) onRename;

  /// 되돌리기. null이면 버튼이 꺼진다.
  final VoidCallback? onUndo;

  /// 지금 재생 위치. 있으면 그 구간의 마커를 밝게 표시한다.
  final Duration? position;

  /// 박자 상태 안내 문구. null이면 [book]의 source로 만든다.
  final String? status;

  /// 거짓이면 저장된 마커를 아직 읽는 중이다: 섹션 버튼·이름 바꾸기·삭제·되돌리기가 꺼진다.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final small = t.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
      fontFeatures: Palette.tabular,
    );
    final markers = book.markers;
    final pos = position;
    final now = pos == null ? -1 : book.playingIndex(pos.inMicroseconds / 1e6);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: Material(
        key: const ValueKey('section-card'),
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.lg),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Spacing.md,
            10,
            Spacing.sm + Spacing.xs,
            12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.bookmark_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: Spacing.sm),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            tr('Marcas de sección', 'Section marks', '섹션 마커'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: Spacing.sm),
                        Flexible(
                          child: Text(
                            status ?? _statusText,
                            style: small,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // «?» 가이드: 인·절·프리·후렴·브릿지·아웃을 한눈에 (48 dp).
                  const SectionGuideButton(),
                  TextButton.icon(
                    key: const ValueKey('section-undo'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(
                        Sizes.minTouchTarget,
                        Sizes.minTouchTarget,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.standard,
                      foregroundColor: cs.primary,
                      disabledForegroundColor: cs.onSurface.withValues(
                        alpha: 0.38,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(Radii.sm),
                      ),
                    ),
                    onPressed: enabled ? onUndo : null,
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: Text(tr('Deshacer', 'Undo', '되돌리기')),
                  ),
                ],
              ),
              const SizedBox(height: Spacing.xs),
              _typeRow(cs),
              if (markers.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: Text(
                    tr(
                      'Toca un botón justo cuando empieza cada sección; queda guardada',
                      'Tap a button the moment a section starts; it is saved',
                      '섹션이 시작되는 순간 버튼을 한 번 누르면 저장돼요',
                    ),
                    style: small,
                  ),
                )
              else
                SizedBox(
                  height: 64,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(top: Spacing.sm),
                    itemCount: markers.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: Spacing.sm),
                    itemBuilder: (context, i) =>
                        _markerChip(context, markers[i], i == now),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String get _statusText => book.source == SectionBook.sourceBeats
      ? tr(
          'Toca y se pega al primer tiempo del compás más cercano',
          'Taps snap to the nearest bar downbeat',
          '누르면 가장 가까운 마디 첫 박에 붙어요',
        )
      : tr(
          'Sin pulsos: se marca la hora exacta en que tocas',
          'No beat grid: the exact time you tap',
          '박자 없이 누른 시각 그대로',
        );

  /// 섹션 버튼 6개. 보통은 한 줄에 균등 배치하고, 아주 좁으면(6×48dp가 안 되면)
  /// 가로 스크롤로 바꿔 터치 영역 48 dp와 오버플로 없음 둘 다 지킨다.
  Widget _typeRow(ColorScheme cs) {
    const gap = Spacing.xs;
    final need =
        Sizes.minTouchTarget * SectionType.values.length +
        gap * (SectionType.values.length - 1);
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= need) {
          return Row(
            children: [
              for (final (i, type) in SectionType.values.indexed) ...[
                if (i > 0) const SizedBox(width: gap),
                Expanded(child: _typeButton(type, cs)),
              ],
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, type) in SectionType.values.indexed) ...[
                if (i > 0) const SizedBox(width: gap),
                SizedBox(
                  width: Sizes.minTouchTarget,
                  child: _typeButton(type, cs),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// 지금 위치에 섹션 하나를 찍는 버튼. 손가락 하나로 누르기 좋게 한 줄에 6개.
  Widget _typeButton(SectionType type, ColorScheme cs) => OutlinedButton(
    key: ValueKey('section-add-${type.id}'),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(Sizes.minTouchTarget, Sizes.minTouchTarget),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      visualDensity: VisualDensity.standard,
      foregroundColor: cs.onSurface,
      disabledForegroundColor: cs.onSurface.withValues(alpha: 0.38),
      backgroundColor: cs.surfaceContainerHigh,
      side: BorderSide(color: cs.outlineVariant),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
    ),
    onPressed: enabled ? () => onAdd(type) : null,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        type.label,
        maxLines: 1,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
      ),
    ),
  );

  /// 저장된 마커 하나: 이름·시각·스냅 여부. 누르면 그 시각으로 가고, 옆의 아이콘으로
  /// 이름을 바꾸거나 지운다. 지금 구간은 primaryContainer / onPrimaryContainer 톤.
  Widget _markerChip(BuildContext context, SectionMarker m, bool current) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final bg = current ? cs.primaryContainer : cs.surfaceContainerHigh;
    final fg = current ? cs.onPrimaryContainer : cs.onSurface;
    final meta = current ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    final when = fmtTime(Duration(microseconds: (m.startSec * 1e6).round()));
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('section-chip-${m.id}'),
        onTap: () => onSeek(m),
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.label,
                    style: t.bodyMedium?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    '$when · ${snapLabel(m)}',
                    style: t.labelSmall?.copyWith(
                      color: meta,
                      fontFeatures: Palette.tabular,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              IconButton(
                key: ValueKey('section-rename-${m.id}'),
                tooltip: tr('Renombrar', 'Rename', '이름 바꾸기'),
                icon: const Icon(Icons.edit_outlined, size: 20),
                color: fg,
                constraints: const BoxConstraints.tightFor(
                  width: Sizes.minTouchTarget,
                  height: Sizes.minTouchTarget,
                ),
                padding: EdgeInsets.zero,
                onPressed: enabled ? () => _rename(context, m) : null,
              ),
              IconButton(
                key: ValueKey('section-delete-${m.id}'),
                tooltip: tr('Borrar marca', 'Delete mark', '마커 삭제'),
                icon: const Icon(Icons.close_rounded, size: 20),
                color: current ? cs.onPrimaryContainer : cs.error,
                constraints: const BoxConstraints.tightFor(
                  width: Sizes.minTouchTarget,
                  height: Sizes.minTouchTarget,
                ),
                padding: EdgeInsets.zero,
                onPressed: enabled ? () => onDelete(m) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, SectionMarker m) async {
    var text = m.label;
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Nombre de la sección', 'Section name', '섹션 이름')),
        content: TextFormField(
          initialValue: m.label,
          autofocus: true,
          maxLength: 12,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(hintText: m.type.label),
          onChanged: (v) => text = v,
          onFieldSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar', 'Cancel', '취소')),
          ),
          FilledButton(
            key: const ValueKey('section-rename-save'),
            onPressed: () => Navigator.pop(context, text),
            child: Text(tr('Guardar', 'Save', '저장')),
          ),
        ],
      ),
    );
    if (name != null) onRename(m, name);
  }
}

/// 마커가 박자 어디에 붙었는지: 마디 첫 박 스냅 · 박 스냅 · 스냅 없음.
String snapLabel(SectionMarker m) {
  final bar = m.startBar;
  if (bar != null) return tr('Compás $bar', 'Bar $bar', '마디 $bar 스냅');
  if (m.snapped) return tr('Al pulso', 'On the beat', '박 스냅');
  return tr('Sin ajuste', 'No snap', '스냅 없음');
}
