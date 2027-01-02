// 수동 싱크 편집기 + 가사 줄 섹션 태그 시트.
//
// 재생 위치를 보며 가사 줄을 탭하거나 «지금 찍기»를 누르면 그 순간의 재생 시간이
// 해당 줄의 타임스탬프(`at`)로 기록된다. 되돌리기·줄별 시간 지우기·전체 초기화를
// 지원하고, 줄마다 인·절·프리·후렴·브릿지·아웃 태그를 붙일 수 있다. 태그와 시간이
// 있으면 «섹션 마커로 찍기»로 기존 sections.json에 그 구간을 한 번에 반영한다.
//
// 편집 결과는 화면(mixer)이 lyrics.json · lyrics.lrc로 저장한다.
import '../i18n.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/lyrics.dart';
import '../engine/section_markers.dart';
import 'palette.dart';
import 'theme.dart';

/// 시간을 `m:ss.s`로 (10분의 1초까지, tabular 숫자로 흔들리지 않게).
String fmtSyncTime(double seconds) {
  final tenths = (seconds * 10).round();
  final m = tenths ~/ 600;
  final s = (tenths ~/ 10) % 60;
  final t = tenths % 10;
  return '$m:${s.toString().padLeft(2, '0')}.$t';
}

/// 섹션 태그 시트의 결과. [type]이 null이면 «태그 없음», 시트를 그냥 닫으면 null.
class SectionTagChoice {
  const SectionTagChoice(this.type);
  final SectionType? type;
}

/// 줄에 붙일 섹션(인·절·프리·후렴·브릿지·아웃)을 고르는 바텀시트.
Future<SectionTagChoice?> showLyricSectionSheet(
  BuildContext context, {
  SectionType? current,
}) => showModalBottomSheet<SectionTagChoice>(
  context: context,
  isScrollControlled: true,
  builder: (context) => _LyricSectionSheet(current: current),
);

class _LyricSectionSheet extends StatelessWidget {
  const _LyricSectionSheet({this.current});

  final SectionType? current;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('lyric-section-sheet'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                tr('Etiqueta de sección', 'Section tag', '섹션 태그'),
                style: t.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: cs.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              tr(
                'Marca a qué parte de la canción pertenece esta línea',
                'Mark which part of the song this line belongs to',
                '이 줄이 어느 구간인지 표시해요 (인·절·프리·후렴·브릿지·아웃)',
              ),
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            for (final type in SectionType.values)
              ListTile(
                key: ValueKey('lyric-section-${type.id}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                minTileHeight: Sizes.minTouchTarget,
                title: Text(
                  lyricSectionOptionLabel(type),
                  style: TextStyle(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                trailing: current == type
                    ? Icon(Icons.check_rounded, color: cs.primary)
                    : null,
                onTap: () => Navigator.pop(context, SectionTagChoice(type)),
              ),
            const Divider(),
            ListTile(
              key: const ValueKey('lyric-section-none'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              minTileHeight: Sizes.minTouchTarget,
              title: Text(
                tr('Sin etiqueta', 'No tag', '태그 없음'),
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              trailing: current == null
                  ? Icon(Icons.check_rounded, color: cs.primary)
                  : null,
              onTap: () => Navigator.pop(context, const SectionTagChoice(null)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 태그 선택 시트에 보여 주는 이름 (한국어는 짧은 이름 그대로).
String lyricSectionOptionLabel(SectionType type) {
  final name = switch (type) {
    SectionType.intro => tr('Intro', 'Intro', '인'),
    SectionType.verse => tr('Verso', 'Verse', '절'),
    SectionType.preChorus => tr('Pre', 'Pre', '프리'),
    SectionType.chorus => tr('Coro', 'Chorus', '후렴'),
    SectionType.bridge => tr('Puente', 'Bridge', '브릿지'),
    SectionType.outro => tr('Outro', 'Outro', '아웃'),
  };
  final extra = switch (type) {
    SectionType.intro => tr(' · preludio', ' · prelude', ' · 전주'),
    SectionType.verse => tr(' · 1.ª/2.ª estrofa', ' · verse 1/2', ' · 1절/2절'),
    SectionType.preChorus => tr('', ' · Pre-Chorus', ' · Pre-Chorus'),
    SectionType.chorus => tr(' · estribillo', ' · hook', ' · 싸비'),
    SectionType.bridge => tr('', ' · Bridge', ' · Bridge'),
    SectionType.outro => tr(' · final', ' · postlude', ' · 후주'),
  };
  return '$name$extra';
}

/// 재생 위치를 보며 가사 줄에 시간을 찍는 편집기.
class LyricsSyncEditor extends StatefulWidget {
  const LyricsSyncEditor({
    super.key,
    required this.lyrics,
    required this.position,
    required this.onChanged,
    this.onPlayPause,
    this.onSeek,
    this.onAddSectionMarker,
  });

  /// 처음 상태 (사용자 가사: source text/lrc).
  final Lyrics lyrics;

  /// 지금 재생 위치 (mixer가 33 ms마다 갱신).
  final ValueListenable<Duration> position;

  /// 줄 시간·태그가 바뀔 때마다. mixer가 저장한다.
  final ValueChanged<Lyrics> onChanged;

  /// 재생/일시정지 버튼.
  final VoidCallback? onPlayPause;

  /// 줄의 시간으로 이동 (시간 표시를 누르면).
  final ValueChanged<double>? onSeek;

  /// «섹션 마커로 찍기»: 태그와 시간이 있는 줄을 sections.json에 마커로 반영.
  final void Function(SectionType type, double sec)? onAddSectionMarker;

  @override
  State<LyricsSyncEditor> createState() => _LyricsSyncEditorState();
}

class _LyricsSyncEditorState extends State<LyricsSyncEditor> {
  late Lyrics _current = widget.lyrics;
  final _undo = <Lyrics>[];
  static const _undoMax = 30;

  double get _now => widget.position.value.inMicroseconds / 1e6;

  @override
  void didUpdateWidget(covariant LyricsSyncEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // El padre cambió la letra por fuera (p. ej. volvió de otra hoja): se sigue.
    if (!identical(widget.lyrics, _current) && !_undo.contains(widget.lyrics)) {
      _current = widget.lyrics;
    }
  }

  void _push(Lyrics before) {
    _undo.add(before);
    if (_undo.length > _undoMax) _undo.removeAt(0);
  }

  void _apply(Lyrics next, {bool record = true}) {
    if (identical(next, _current)) return;
    if (record) _push(_current);
    setState(() => _current = next);
    widget.onChanged(next);
  }

  /// 줄 [i]에 지금 재생 시간을 기록한다.
  void _recordAt(int i) {
    if (i < 0 || i >= _current.lines.length) return;
    HapticFeedback.mediumImpact();
    _apply(_current.withLineTime(i, _now));
  }

  /// «지금 찍기»: 아직 시간이 없는 첫 줄, 다 있으면 지금 줄의 다음 줄.
  int _nextTarget() {
    for (var i = 0; i < _current.lines.length; i++) {
      if (_current.lines[i].at == null) return i;
    }
    final cur = _current.lineAt(_now);
    return cur >= 0 && cur + 1 < _current.lines.length ? cur + 1 : -1;
  }

  void _recordNext() {
    final i = _nextTarget();
    if (i < 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'No hay una línea siguiente: toca una línea para cambiar su hora',
                'No next line: tap a line to change its time',
                '찍을 다음 줄이 없어요. 줄을 직접 눌러 시간을 바꿔 보세요',
              ),
            ),
          ),
        );
      return;
    }
    _recordAt(i);
  }

  void _clearAt(int i) {
    HapticFeedback.selectionClick();
    _apply(_current.withLineTime(i, null));
  }

  void _clearAll() {
    if (!_current.lines.any((l) => l.at != null)) return;
    HapticFeedback.selectionClick();
    _apply(_current.withTimesCleared());
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    final prev = _undo.removeLast();
    setState(() => _current = prev);
    widget.onChanged(prev);
  }

  Future<void> _pickTag(int i) async {
    final res = await showLyricSectionSheet(
      context,
      current: _current.lines[i].section,
    );
    if (res == null || !mounted) return;
    _apply(_current.withLineSection(i, res.type));
  }

  String get _hint => tr(
    'Toca una línea o «Marcar ahora» para guardar la hora en que suena. '
        'Toca la etiqueta de una línea para poner 절·후렴…',
    'Tap a line or “Mark now” to save the time it plays. '
        'Tap a line’s tag to set Verse·Chorus…',
    '재생하며 줄을 누르거나 「지금 찍기」를 누르면 지금 시간이 그 줄에 기록돼요. '
        '줄의 태그를 누르면 절·후렴 같은 섹션을 붙일 수 있어요.',
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final lines = _current.lines;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Sincronizar a mano', 'Manual sync', '수동 싱크')),
        actions: [
          IconButton(
            key: const ValueKey('lyric-sync-undo'),
            tooltip: tr('Deshacer', 'Undo', '되돌리기'),
            onPressed: _undo.isEmpty ? null : _undoLast,
            icon: const Icon(Icons.undo_rounded),
          ),
          TextButton(
            key: const ValueKey('lyric-sync-reset-all'),
            onPressed: lines.any((l) => l.at != null) ? _clearAll : null,
            child: Text(tr('Quitar horas', 'Clear times', '싱크 지우기')),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Material(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(Radii.lg),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
                  child: Row(
                    children: [
                      if (widget.onPlayPause != null)
                        IconButton(
                          key: const ValueKey('lyric-sync-play'),
                          tooltip: tr(
                            'Play / Pausa',
                            'Play / Pause',
                            '재생/일시정지',
                          ),
                          constraints: const BoxConstraints.tightFor(
                            width: Sizes.minTouchTarget,
                            height: Sizes.minTouchTarget,
                          ),
                          onPressed: widget.onPlayPause,
                          icon: const Icon(Icons.play_arrow_rounded, size: 26),
                        ),
                      const SizedBox(width: 4),
                      ValueListenableBuilder<Duration>(
                        valueListenable: widget.position,
                        builder: (context, pos, _) => Text(
                          fmtSyncTime(pos.inMicroseconds / 1e6),
                          key: const ValueKey('lyric-sync-position'),
                          style: t.titleMedium?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w800,
                            fontFeatures: Palette.tabular,
                          ),
                        ),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        key: const ValueKey('lyric-sync-now'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(
                            Sizes.minTouchTarget,
                            Sizes.minTouchTarget,
                          ),
                        ),
                        onPressed: _recordNext,
                        icon: const Icon(Icons.touch_app_outlined, size: 20),
                        label: Text(tr('Marcar ahora', 'Mark now', '지금 찍기')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              child: Text(
                _hint,
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                itemCount: lines.length,
                itemBuilder: (context, i) => _lineRow(i, lines[i], cs, t),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lineRow(int i, LyricLine line, ColorScheme cs, TextTheme t) {
    final tag = line.section;
    final at = line.at;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: at != null ? cs.surfaceContainer : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('lyric-sync-line-$i'),
          onTap: () => _recordAt(i),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
            child: Row(
              children: [
                // 섹션 태그 (48 dp 터치 영역).
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: Sizes.minTouchTarget,
                    minHeight: Sizes.minTouchTarget,
                  ),
                  child: OutlinedButton(
                    key: ValueKey('lyric-sync-tag-$i'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(
                        Sizes.minTouchTarget,
                        Sizes.minTouchTarget,
                      ),
                      backgroundColor: tag != null
                          ? cs.primaryContainer
                          : cs.surfaceContainerHigh,
                      foregroundColor: tag != null
                          ? cs.onPrimaryContainer
                          : cs.onSurfaceVariant,
                      side: BorderSide(
                        color: tag != null ? cs.primary : cs.outlineVariant,
                      ),
                    ),
                    onPressed: () => _pickTag(i),
                    child: Text(
                      tag == null
                          ? tr('Tag', 'Tag', '태그')
                          : lyricSectionOptionLabel(tag).split(' · ').first,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        line.text,
                        style: t.bodyLarge?.copyWith(
                          color: cs.onSurface,
                          fontWeight: at != null
                              ? FontWeight.w600
                              : FontWeight.w400,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            at == null
                                ? tr('Sin hora', 'No time', '미싱크')
                                : fmtSyncTime(at),
                            key: ValueKey('lyric-sync-time-$i'),
                            style: t.labelMedium?.copyWith(
                              color: at == null
                                  ? cs.onSurfaceVariant
                                  : cs.primary,
                              fontWeight: FontWeight.w800,
                              fontFeatures: Palette.tabular,
                            ),
                          ),
                          if (at != null && tag != null) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '· ${lyricSectionOptionLabel(tag)}',
                                overflow: TextOverflow.ellipsis,
                                style: t.labelSmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (tag != null &&
                    at != null &&
                    widget.onAddSectionMarker != null)
                  IconButton(
                    key: ValueKey('lyric-sync-marker-$i'),
                    tooltip: tr(
                      'Marcar esta sección en la canción',
                      'Add as a section mark',
                      '섹션 마커로 찍기',
                    ),
                    constraints: const BoxConstraints.tightFor(
                      width: Sizes.minTouchTarget,
                      height: Sizes.minTouchTarget,
                    ),
                    padding: EdgeInsets.zero,
                    color: cs.primary,
                    icon: const Icon(Icons.bookmark_add_outlined, size: 22),
                    onPressed: () => widget.onAddSectionMarker!(tag, at),
                  ),
                IconButton(
                  key: ValueKey('lyric-sync-clear-$i'),
                  tooltip: tr('Quitar la hora', 'Clear time', '시간 지우기'),
                  constraints: const BoxConstraints.tightFor(
                    width: Sizes.minTouchTarget,
                    height: Sizes.minTouchTarget,
                  ),
                  padding: EdgeInsets.zero,
                  color: cs.onSurfaceVariant,
                  onPressed: at == null ? null : () => _clearAt(i),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «구간 자동 추천» 미리보기 시트: 문단마다 추천한 섹션을 보여 주고 «적용»을 눌러야만 반영한다.
class LyricSectionSuggestionSheet extends StatelessWidget {
  const LyricSectionSuggestionSheet({
    super.key,
    required this.lyrics,
    required this.blocks,
  });

  final Lyrics lyrics;
  final List<SectionBlockSuggestion> blocks;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('lyric-suggestion-sheet'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                tr('Sugerencia de secciones', 'Section suggestion', '구간 자동 추천'),
                style: t.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: cs.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              tr(
                'Los párrafos que se repiten 2 veces o más van como coro (estribillo); '
                    'los de adelante, verso; un párrafo corto del final, puente. '
                    'No se aplica hasta que lo confirmes.',
                'Paragraphs repeated 2+ times are suggested as chorus; earlier ones as verse; '
                    'a short late one as bridge. Nothing changes until you apply it.',
                '빈 줄로 나눈 문단을 보고 2번 이상 반복되는 문단은 후렴(싸비), 앞쪽 문단은 절, '
                    '뒤쪽의 짧은 문단은 브릿지로 추천했어요. 「적용」을 눌러야 붙어요.',
              ),
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            for (final (i, b) in blocks.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  key: ValueKey('lyric-suggestion-$i'),
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(Radii.md),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: b.type == SectionType.chorus
                              ? cs.primaryContainer
                              : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(Radii.full),
                        ),
                        child: Text(
                          b.type.label,
                          style: TextStyle(
                            color: b.type == SectionType.chorus
                                ? cs.onPrimaryContainer
                                : cs.onSurface,
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              b.lines.isEmpty
                                  ? ''
                                  : lyrics.lines[b.lines.first].text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.bodyMedium?.copyWith(
                                color: cs.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              tr(
                                '${b.lines.length} líneas'
                                    '${b.repeated ? ' · se repite' : ''}',
                                '${b.lines.length} lines'
                                    '${b.repeated ? ' · repeated' : ''}',
                                '${b.lines.length}줄'
                                    '${b.repeated ? ' · 반복' : ''}',
                              ),
                              style: t.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontFeatures: Palette.tabular,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  key: const ValueKey('lyrics-suggestion-cancel'),
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(tr('Cancelar', 'Cancel', '취소')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('lyrics-suggestion-apply'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(tr('Aplicar', 'Apply', '적용')),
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
