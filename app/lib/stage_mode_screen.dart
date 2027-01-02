// 3단계 — NOW/NEXT Stage Mode 화면(stage_mode_screen.dart).
//
// 어두운 예배실에서 한눈에 읽히는 고대비·큰 글씨 화면이다. 위젯 색은 앱 테마(밝게/어둡게)와
// 상관없이 M3 dark 토큰(ui/theme.dart의 DarkTokens)으로 고정한다.
//
// Material 3 표면 톤 계층으로 영역을 나눈다(테두리 대신):
//  - 배경: surface — 화면 바탕
//  - NOW: surfaceContainerHigh — 지금 섹션(초대형 이름·마디/박자)
//  - NEXT: surfaceContainer, 예약 중이면 primaryContainer/onPrimaryContainer 배지로 강조
//  - 섹션 그리드: surfaceContainer 타일, 지금=primaryContainer, 예약=tertiaryContainer
//  - 하단 엄지 존: surfaceContainerLow — 재생/일시정지·서비스 락·루프
//
// 보여 주는 것:
//  - NOW: 지금 섹션 이름(초대형), 지금 마디/전체 마디, 남은 마디, 다음 마디 경계까지 남은 박,
//    박자 점(지금 몇 번째 박인지)
//  - NEXT: 다음 섹션(또는 예약된 점프 대상)과 몇 마디 뒤인지, '다음 마디에 실행' 배지
//  - 원터치 섹션 점프 그리드: 누르면 다음 마디 첫 박에 실행되도록 예약, 다시 누르면 취소
//  - 현재 섹션 반복(루프) 토글
//  - 패드 Keep 상태 표시와 빠른 제어(켜기·12키·Keep)
//  - 재생/일시정지, 서비스 락(길게 눌러 해제)
//
// 상태는 부모(_MixerScreenState)가 [ValueListenable<StageModeState>]로 흘려보내고,
// 이 화면은 보여 주고 콜백으로 알리기만 한다(위젯 테스트에서 상태를 직접 넣을 수 있다).
import 'i18n.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine/section_markers.dart';
import 'engine/section_queue.dart';
import 'engine/lyrics.dart';
import 'engine/track_kind.dart';
import 'engine/worship_pad.dart';
import 'ui/palette.dart';
import 'ui/section_guide.dart';
import 'ui/service_lock_button.dart';
import 'ui/theme.dart';
import 'ui/track_kind_badge.dart';

/// Stage Mode 화면 하나가 그리는 데 필요한 값 전부.
class StageModeState {
  const StageModeState({
    required this.title,
    required this.snapshot,
    required this.pad,
    required this.locked,
    this.tempoPct = 100,
    this.kind = TrackKind.unknown,
    this.lyrics,
    this.posSec = 0,
    this.pairKind,
  });

  /// 곡 제목.
  final String title;

  /// NOW/NEXT·마디·박자 계산 결과.
  final SectionSnapshot snapshot;

  /// 워십 패드 설정과 상태.
  final WorshipPadState pad;

  /// 서비스 락이 켜져 있는가.
  final bool locked;

  /// 재생 속도(%). 100이 아니면 머리줄에 보여 준다.
  final int tempoPct;

  /// MR(반주) / AR(원곡). NOW·NEXT 카드의 작은 배지로 보여 준다.
  final TrackKind kind;

  /// 이 곡의 가사 (없으면 null). NOW/NEXT 아래에 현재 줄·다음 줄을 보여 준다.
  final Lyrics? lyrics;

  /// 지금 재생 위치(초). 가사의 현재 줄을 고르는 데 쓴다.
  final double posSec;

  /// AR/MR 짝이 연결돼 있으면 짝 곡의 유형 (버튼 한 번으로 전환).
  final TrackKind? pairKind;

  @override
  bool operator ==(Object other) =>
      other is StageModeState &&
      other.title == title &&
      other.snapshot == snapshot &&
      other.pad == pad &&
      other.locked == locked &&
      other.tempoPct == tempoPct &&
      other.kind == kind &&
      other.lyrics == lyrics &&
      other.posSec == posSec &&
      other.pairKind == pairKind;

  @override
  int get hashCode => Object.hash(
    title,
    snapshot,
    pad,
    locked,
    tempoPct,
    kind,
    lyrics,
    posSec,
    pairKind,
  );
}

/// 패드 상태를 한 줄로: 꺼짐 · C 키 재생 중 · G 키 유지 중 · G 키로 전환 중… · 4초 페이드아웃 중.
String stagePadStatus(WorshipPadState state) {
  String sec(double s) =>
      s == s.roundToDouble() ? s.round().toString() : s.toStringAsFixed(1);
  if (!state.enabled || state.phase == PadPhase.off) {
    return tr('Apagado', 'Off', '꺼짐');
  }
  final k = state.key.label;
  switch (state.phase) {
    case PadPhase.off:
      return tr('Apagado', 'Off', '꺼짐');
    case PadPhase.fadingOut:
      final s = sec(state.fadeOutSec);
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

class StageModeScreen extends StatefulWidget {
  const StageModeScreen({
    super.key,
    required this.state,
    required this.onJump,
    required this.onToggleLoop,
    required this.onPlayPause,
    required this.onPadEnabled,
    required this.onPadKey,
    required this.onPadKeep,
    required this.onLock,
    required this.onUnlock,
    this.onSwitchPair,
  });

  /// 부모가 들고 있는 최신 상태. 바뀔 때마다 화면이 다시 그려진다.
  final ValueListenable<StageModeState> state;

  /// 섹션 타일을 눌렀을 때(그 마커의 차례). 같은 타일을 다시 누르면 부모가 예약을 취소한다.
  final ValueChanged<int> onJump;

  /// 현재 섹션 반복 토글.
  final VoidCallback onToggleLoop;

  /// 재생/일시정지.
  final VoidCallback onPlayPause;

  final ValueChanged<bool> onPadEnabled;
  final ValueChanged<PadKey> onPadKey;
  final ValueChanged<bool> onPadKeep;

  /// 서비스 락 켜기 / 해제 확인 뒤.
  final VoidCallback onLock;
  final VoidCallback onUnlock;

  /// AR/MR 짝이 있을 때: 버튼 한 번으로 짝 곡으로 전환.
  final VoidCallback? onSwitchPair;

  @override
  State<StageModeScreen> createState() => _StageModeScreenState();
}

class _StageModeScreenState extends State<StageModeScreen> {
  void _noticeLocked() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Bloqueo de servicio: mantén pulsado el candado 2 s para desbloquear',
              'Service lock: hold the lock 2 s to unlock',
              '서비스 락 중이에요 — 자물쇠를 2초 길게 눌러 해제하세요',
            ),
          ),
        ),
      );
  }

  Future<void> _onUnlockRequested() async {
    final ok = await confirmServiceUnlock(
      context,
      confirmKey: const ValueKey('stage-lock-confirm'),
    );
    if (ok && mounted) widget.onUnlock();
  }

  void _exit() {
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    // Escenario: siempre oscuro (M3 dark), independiente del tema de la app.
    final theme = buildAppTheme(darkColorScheme(), light: false).copyWith(
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: DarkTokens.onSurface,
        contentTextStyle: TextStyle(color: DarkTokens.surface, fontSize: 16),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return Theme(
      data: theme,
      child: ValueListenableBuilder<StageModeState>(
        valueListenable: widget.state,
        builder: (context, s, _) {
          final cs = theme.colorScheme;
          return PopScope(
            canPop: !s.locked,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && s.locked) _noticeLocked();
            },
            child: Scaffold(
              backgroundColor: cs.surface,
              body: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(s, cs),
                    if (s.locked) _lockBanner(cs),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(
                          Spacing.md,
                          Spacing.sm,
                          Spacing.md,
                          Spacing.md,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _nowPanel(s, cs),
                            const SizedBox(height: Spacing.sm),
                            _nextPanel(s, cs),
                            if (s.lyrics != null && !s.lyrics!.isEmpty) ...[
                              const SizedBox(height: Spacing.md),
                              _lyricsPanel(s, cs),
                            ],
                            const SizedBox(height: Spacing.md),
                            _jumpGrid(s, cs),
                            const SizedBox(height: Spacing.md),
                            _padPanel(s, cs),
                          ],
                        ),
                      ),
                    ),
                    _thumbZone(s, cs),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ── 머리줄 ────────────────────────────────────────────────────
  Widget _header(StageModeState s, ColorScheme cs) {
    final facts = [
      tr('Modo escenario', 'Stage Mode', '무대 모드'),
      if (s.tempoPct != 100) '${s.tempoPct} %',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('stage-exit'),
            tooltip: tr('Salir', 'Exit', '나가기'),
            iconSize: 28,
            color: cs.onSurface,
            onPressed: s.locked ? _noticeLocked : _exit,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: Spacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  facts,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 13,
                    fontFeatures: Palette.tabular,
                  ),
                ),
              ],
            ),
          ),
          if (s.pairKind != null && widget.onSwitchPair != null) ...[
            const SizedBox(width: Spacing.xs),
            Tooltip(
              message: tr(
                'Cambiar a ${s.pairKind!.label}',
                'Switch to ${s.pairKind!.label}',
                '${s.pairKind!.label}(으)로 전환',
              ),
              child: OutlinedButton.icon(
                key: const ValueKey('stage-pair-switch'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(
                    Sizes.minTouchTarget,
                    Sizes.minTouchTarget,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: cs.onSurface,
                  side: BorderSide(color: cs.outlineVariant),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Radii.sm),
                  ),
                ),
                onPressed: widget.onSwitchPair,
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: Text(
                  s.pairKind!.badge,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
          // 섹션 구분 «?» 가이드 (48 dp).
          SectionGuideButton(
            iconKey: const ValueKey('stage-section-guide'),
            color: cs.onSurfaceVariant,
          ),
        ],
      ),
    );
  }

  Widget _lockBanner(ColorScheme cs) => Container(
    key: const ValueKey('stage-lock-banner'),
    margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(Radii.md),
    ),
    child: Row(
      children: [
        Icon(Icons.lock_rounded, color: cs.onPrimaryContainer, size: 22),
        const SizedBox(width: Spacing.sm),
        Expanded(
          child: Text(
            tr(
              'Bloqueo de servicio · Permitido: saltos, bucle, pad, play/pausa · '
                  'Bloqueado: salir, editar o borrar marcas',
              'Service lock · Allowed: jumps, loop, pad, play/pause · '
                  'Locked: exit, edit or delete marks',
              '서비스 락 켜짐 · 허용: 섹션 점프·반복·패드·재생/일시정지 · '
                  '잠김: 나가기·마커 편집·삭제',
            ),
            style: TextStyle(
              color: cs.onPrimaryContainer,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );

  // ── NOW (surfaceContainerHigh) ────────────────────────────────
  Widget _nowPanel(StageModeState s, ColorScheme cs) {
    final snap = s.snapshot;
    final now = snap.now;
    final String label;
    var big = true;
    if (now != null) {
      label = now.label;
    } else if (snap.markers.isEmpty) {
      label = tr('Sin marcas', 'No marks', '마커 없음');
      big = false;
    } else {
      label = tr('Antes de la primera', 'Before the first section', '첫 섹션 전');
      big = false;
    }
    final meta = <Widget>[
      if (snap.barsLeftInNow != null)
        _meta(
          const ValueKey('stage-now-remaining'),
          tr(
            'Quedan ${snap.barsLeftInNow} compases',
            '${snap.barsLeftInNow} bars left',
            '남은 ${snap.barsLeftInNow}마디',
          ),
          cs,
        ),
      if (snap.beatInBar != null && snap.beatsInBar != null)
        _meta(
          const ValueKey('stage-beat-count'),
          tr(
            'Pulso ${snap.beatInBar} / ${snap.beatsInBar}',
            'Beat ${snap.beatInBar} / ${snap.beatsInBar}',
            '${snap.beatInBar} / ${snap.beatsInBar}박',
          ),
          cs,
        ),
      if (snap.toBoundaryBeats != null)
        _meta(
          const ValueKey('stage-to-boundary'),
          tr(
            'Faltan ${_beatsText(snap.toBoundaryBeats!)} pulsos para el compás',
            '${_beatsText(snap.toBoundaryBeats!)} beats to next bar',
            '다음 마디까지 ${_beatsText(snap.toBoundaryBeats!)}박',
          ),
          cs,
        ),
      if (snap.hasLoop)
        _meta(
          const ValueKey('stage-loop-status'),
          tr(
            'Bucle: ${snap.looping?.label ?? ''}',
            'Looping: ${snap.looping?.label ?? ''}',
            '반복 중: ${snap.looping?.label ?? ''}',
          ),
          cs,
          color: DarkTokens.success,
        ),
    ];
    return Container(
      key: const ValueKey('stage-now-panel'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'NOW',
                style: TextStyle(
                  color: cs.primary,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.6,
                ),
              ),
              if (s.kind != TrackKind.unknown) ...[
                const SizedBox(width: Spacing.sm),
                TrackKindBadge(
                  key: const ValueKey('stage-now-kind'),
                  kind: s.kind,
                  scheme: cs,
                ),
              ],
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: snap.currentBar == null
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            snap.totalBars != null
                                ? tr(
                                    'Compás ${snap.currentBar} / ${snap.totalBars}',
                                    'Bar ${snap.currentBar} / ${snap.totalBars}',
                                    '마디 ${snap.currentBar} / ${snap.totalBars}',
                                  )
                                : tr(
                                    'Compás ${snap.currentBar}',
                                    'Bar ${snap.currentBar}',
                                    '마디 ${snap.currentBar}',
                                  ),
                            key: const ValueKey('stage-bar-count'),
                            maxLines: 1,
                            style: TextStyle(
                              color: cs.onSurface,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              fontFeatures: Palette.tabular,
                            ),
                          ),
                        ),
                      ),
              ),
              if (snap.beatInBar != null && snap.beatsInBar != null) ...[
                const SizedBox(width: Spacing.sm),
                _beatDots(snap.beatInBar!, snap.beatsInBar!, cs),
              ],
            ],
          ),
          const SizedBox(height: Spacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                key: const ValueKey('stage-now-label'),
                maxLines: 1,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: big ? 64 : 32,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                  letterSpacing: -0.5,
                ),
              ),
            ),
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: Spacing.md),
            Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: meta),
          ],
        ],
      ),
    );
  }

  Widget _beatDots(int beat, int beats, ColorScheme cs) {
    final n = beats.clamp(1, 12);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var k = 1; k <= n; k++) ...[
          if (k > 1) const SizedBox(width: Spacing.xs),
          Container(
            width: k == 1 ? 14 : 10,
            height: k == 1 ? 14 : 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: k == beat
                  ? cs.primary
                  : (k < beat ? cs.onSurfaceVariant : cs.outlineVariant),
            ),
          ),
        ],
      ],
    );
  }

  /// 마디·박 수치는 tabular 숫자로 고정 폭. 톤이 있는 작은 칩(surfaceContainerHighest).
  Widget _meta(Key key, String text, ColorScheme cs, {Color? color}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        child: Text(
          text,
          key: key,
          style: TextStyle(
            color: color ?? cs.onSurfaceVariant,
            fontSize: 15,
            fontWeight: FontWeight.w700,
            fontFeatures: Palette.tabular,
          ),
        ),
      );

  // ── NEXT (surfaceContainer; pendiente → primaryContainer badge) ─
  Widget _nextPanel(StageModeState s, ColorScheme cs) {
    final snap = s.snapshot;
    final pending = snap.pending;
    final next = snap.next;
    final hasPending = snap.hasPending;
    String label;
    if (hasPending) {
      label = pending?.label ?? '—';
    } else if (next != null) {
      label = next.label;
    } else {
      label = snap.markers.isEmpty ? '—' : tr('Fin', 'End', '마지막 섹션');
    }
    final String detail;
    if (hasPending) {
      detail = tr(
        'Reservado · se ejecuta en el primer tiempo del próximo compás · pulsa otra vez para cancelar',
        'Armed · runs on the next bar downbeat · tap again to cancel',
        '예약됨 · 다음 마디 첫 박에 실행 · 다시 누르면 취소',
      );
    } else if (next != null) {
      detail = snap.barsToNext != null
          ? tr(
              'En ${snap.barsToNext} compases',
              'In ${snap.barsToNext} bars',
              '${snap.barsToNext}마디 뒤',
            )
          : tr('Siguiente sección', 'Next section', '다음 섹션');
    } else {
      detail = snap.markers.isEmpty
          ? tr(
              'Marca las secciones en el mezclador',
              'Mark the sections in the mixer',
              '믹서 화면에서 섹션 마커를 먼저 찍어 주세요',
            )
          : tr('Última sección', 'Last section', '마지막 섹션');
    }
    final accentColor = hasPending ? cs.primary : cs.onSurfaceVariant;
    return Container(
      key: const ValueKey('stage-next-panel'),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      decoration: BoxDecoration(
        color: hasPending ? cs.surfaceContainerHigh : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'NEXT',
                style: TextStyle(
                  color: accentColor,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.6,
                ),
              ),
              if (s.kind != TrackKind.unknown) ...[
                const SizedBox(width: Spacing.sm),
                TrackKindBadge(
                  key: const ValueKey('stage-next-kind'),
                  kind: s.kind,
                  scheme: cs,
                ),
              ],
              const SizedBox(width: Spacing.sm),
              if (hasPending)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Container(
                      key: const ValueKey('stage-pending-badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(Radii.full),
                      ),
                      child: Text(
                        tr('En el próximo compás', 'Next bar', '다음 마디에 실행'),
                        style: TextStyle(
                          color: cs.onPrimaryContainer,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          fontFeatures: Palette.tabular,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Spacing.xs),
          Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                key: const ValueKey('stage-next-label'),
                maxLines: 1,
                style: TextStyle(
                  color: hasPending ? cs.primary : cs.onSurface,
                  fontSize: 36,
                  fontWeight: FontWeight.w900,
                  height: 1.1,
                ),
              ),
            ),
          ),
          const SizedBox(height: Spacing.xs),
          Text(
            detail,
            key: const ValueKey('stage-next-meta'),
            style: TextStyle(
              color: accentColor,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.35,
              fontFeatures: Palette.tabular,
            ),
          ),
        ],
      ),
    );
  }

  // ── 가사 (NOW/NEXT 아래) ───────────────────────────────────────
  // 타임스탬프(줄별 시간·Whisper)가 있으면 현재 줄을 크게, 다음 줄을 그 아래 작게.
  // 시간이 없는 일반 .txt 가사는 스크롤되는 깔끔한 목록으로 보여 준다.
  Widget _lyricsPanel(StageModeState s, ColorScheme cs) {
    final lyr = s.lyrics!;
    final timed = lyr.hasTiming;
    final at = timed ? lyr.linesNowNext(s.posSec) : (now: -1, next: -1);
    final nowLine = timed && at.now >= 0 ? lyr.lines[at.now] : null;
    final nextLine = timed && at.next >= 0 ? lyr.lines[at.next] : null;
    return Container(
      key: const ValueKey('stage-lyrics-panel'),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.lyrics_outlined, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: Spacing.sm),
              Text(
                tr('Letra', 'Lyrics', '가사'),
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
              const Spacer(),
              if (nowLine?.section != null) _sectionPill(nowLine!.section!, cs),
            ],
          ),
          const SizedBox(height: Spacing.sm),
          if (timed) ...[
            if (nowLine != null)
              Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    nowLine.text,
                    key: const ValueKey('stage-lyric-now'),
                    maxLines: 1,
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      height: 1.15,
                    ),
                  ),
                ),
              )
            else
              Text(
                tr('Aún no empieza', 'Not started yet', '아직 시작 전'),
                key: const ValueKey('stage-lyric-now'),
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (nextLine != null) ...[
              const SizedBox(height: Spacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    nextLine.text,
                    key: const ValueKey('stage-lyric-next'),
                    maxLines: 1,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
            ],
          ] else
            SizedBox(
              height: 180,
              child: ListView.separated(
                key: const ValueKey('stage-lyric-list'),
                itemCount: lyr.lines.length,
                separatorBuilder: (_, _) => const SizedBox(height: Spacing.xs),
                itemBuilder: (context, i) {
                  final l = lyr.lines[i];
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (l.section != null) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: _sectionPill(l.section!, cs),
                        ),
                        const SizedBox(width: Spacing.sm),
                      ],
                      Expanded(
                        child: Text(
                          l.text,
                          style: TextStyle(
                            color: cs.onSurface,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _sectionPill(SectionType type, ColorScheme cs) => Container(
    key: const ValueKey('stage-lyric-tag'),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(Radii.full),
    ),
    child: Text(
      type.label,
      maxLines: 1,
      style: TextStyle(
        color: cs.onPrimaryContainer,
        fontSize: 13,
        fontWeight: FontWeight.w900,
      ),
    ),
  );

  // ── 원터치 섹션 점프 그리드 ────────────────────────────────────
  Widget _jumpGrid(StageModeState s, ColorScheme cs) {
    final snap = s.snapshot;
    if (snap.markers.isEmpty) return const SizedBox.shrink();
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: snap.markers.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: Spacing.sm,
        crossAxisSpacing: Spacing.sm,
        childAspectRatio: 1.5,
      ),
      itemBuilder: (context, i) => _jumpTile(s, i, cs),
    );
  }

  Widget _jumpTile(StageModeState s, int i, ColorScheme cs) {
    final snap = s.snapshot;
    final m = snap.markers[i];
    final isNow = i == snap.nowIndex;
    final isPending = i == snap.pendingIndex;
    final isLoop = i == snap.loopIndex;
    // Colores M3 por pares «container / on-container»: sin bordes.
    final Color bg;
    final Color fg;
    final Color metaFg;
    if (isPending) {
      bg = cs.tertiaryContainer;
      fg = cs.onTertiaryContainer;
      metaFg = cs.onTertiaryContainer;
    } else if (isNow) {
      bg = cs.primaryContainer;
      fg = cs.onPrimaryContainer;
      metaFg = cs.onPrimaryContainer;
    } else if (isLoop) {
      bg = cs.surfaceContainerHighest;
      fg = cs.onSurface;
      metaFg = DarkTokens.success;
    } else {
      bg = cs.surfaceContainer;
      fg = cs.onSurface;
      metaFg = cs.onSurfaceVariant;
    }
    final bar = m.startBar;
    final tags = <String>[
      if (isPending) tr('Reservado', 'Armed', '예약'),
      if (isNow && !isPending) tr('Ahora', 'Now', '지금'),
      if (isLoop) tr('Bucle', 'Loop', '반복'),
    ];
    final meta = [
      if (bar != null)
        tr('Compás $bar', 'Bar $bar', '마디 $bar')
      else
        fmtTime(Duration(microseconds: (m.startSec * 1e6).round())),
      ...tags,
    ].join(' · ');
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('stage-jump-${m.id}'),
        // 섹션 점프는 서비스 락 중에도 허용되는 안전한 제어다.
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onJump(i);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: Sizes.minTouchTarget,
            minWidth: Sizes.minTouchTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      m.label,
                      maxLines: 1,
                      style: TextStyle(
                        color: fg,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 1,
                      style: TextStyle(
                        color: metaFg,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: Palette.tabular,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── 하단 엄지 존 (surfaceContainerLow) ────────────────────────
  Widget _thumbZone(StageModeState s, ColorScheme cs) => Container(
    key: const ValueKey('stage-thumb-zone'),
    decoration: BoxDecoration(
      color: cs.surfaceContainerLow,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.lg)),
    ),
    padding: const EdgeInsets.fromLTRB(
      Spacing.md,
      Spacing.sm + Spacing.xs,
      Spacing.md,
      Spacing.sm + Spacing.xs,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: _playButton(s, cs)),
            const SizedBox(width: Spacing.sm + Spacing.xs),
            ServiceLockButton(
              key: const ValueKey('stage-lock'),
              locked: s.locked,
              onLock: widget.onLock,
              onUnlockRequested: _onUnlockRequested,
              size: 56,
              iconSize: 28,
            ),
          ],
        ),
        const SizedBox(height: Spacing.sm),
        _loopButton(s, cs),
      ],
    ),
  );

  // ── 현재 섹션 반복 ────────────────────────────────────────────
  Widget _loopButton(StageModeState s, ColorScheme cs) {
    final snap = s.snapshot;
    final on = snap.hasLoop;
    final canLoop = snap.nowIndex >= 0 || on;
    return SizedBox(
      height: 56,
      child: FilledButton(
        key: const ValueKey('stage-loop'),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
          backgroundColor: on ? DarkTokens.success : cs.surfaceContainerHigh,
          foregroundColor: on ? DarkTokens.onSuccess : cs.onSurface,
          disabledBackgroundColor: cs.surfaceContainer,
          disabledForegroundColor: cs.outline,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        onPressed: canLoop ? widget.onToggleLoop : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(on ? Icons.repeat_on_rounded : Icons.repeat_rounded, size: 24),
            const SizedBox(width: Spacing.sm),
            Flexible(
              child: Text(
                on
                    ? tr(
                        'Quitar bucle · ${snap.looping?.label ?? ''}',
                        'Stop loop · ${snap.looping?.label ?? ''}',
                        '섹션 반복 끄기 · ${snap.looping?.label ?? ''}',
                      )
                    : tr(
                        'Repetir esta sección',
                        'Loop this section',
                        '현재 섹션 반복',
                      ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── 패드 빠른 제어 ────────────────────────────────────────────
  Widget _padPanel(StageModeState s, ColorScheme cs) {
    final pad = s.pad;
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(Radii.md),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Spacing.md,
          12,
          Spacing.sm,
          Spacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.waves_rounded, color: cs.onSurfaceVariant, size: 22),
                const SizedBox(width: Spacing.sm),
                Text(
                  tr('Pad', 'Pad', '패드'),
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stagePadStatus(pad),
                    key: const ValueKey('stage-pad-status'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: pad.sounding ? cs.primary : cs.onSurfaceVariant,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      fontFeatures: Palette.tabular,
                    ),
                  ),
                ),
                Semantics(
                  label: tr('Pad encendido', 'Pad on', '패드 켜기'),
                  child: Switch(
                    key: const ValueKey('stage-pad-toggle'),
                    value: pad.enabled,
                    onChanged: widget.onPadEnabled,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.xs),
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                for (final k in PadKey.values) _padKey(k, pad.key == k, cs),
              ],
            ),
            const SizedBox(height: Spacing.xs),
            SwitchListTile(
              key: const ValueKey('stage-pad-keep'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                tr(
                  'Mantener el pad al parar',
                  'Keep pad on stop',
                  '정지·멘트 시 패드 유지',
                ),
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              value: pad.keepOnStop,
              onChanged: widget.onPadKeep,
            ),
          ],
        ),
      ),
    );
  }

  Widget _padKey(PadKey k, bool selected, ColorScheme cs) => SizedBox(
    height: Sizes.minTouchTarget,
    width: Sizes.minTouchTarget,
    child: OutlinedButton(
      key: ValueKey('stage-pad-key-${k.name}'),
      style: OutlinedButton.styleFrom(
        padding: EdgeInsets.zero,
        backgroundColor: selected ? cs.primary : cs.surfaceContainerHigh,
        foregroundColor: selected ? cs.onPrimary : cs.onSurface,
        side: BorderSide(color: selected ? cs.primary : cs.outlineVariant),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
      onPressed: () {
        HapticFeedback.selectionClick();
        widget.onPadKey(k);
      },
      child: Text(k.label),
    ),
  );

  // ── 재생/일시정지 ─────────────────────────────────────────────
  Widget _playButton(StageModeState s, ColorScheme cs) {
    final playing = s.snapshot.playing;
    return SizedBox(
      height: 64,
      child: FilledButton.icon(
        key: const ValueKey('stage-play'),
        style: FilledButton.styleFrom(
          backgroundColor: cs.primary,
          foregroundColor: cs.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          textStyle: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
        ),
        onPressed: widget.onPlayPause,
        icon: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 34,
        ),
        label: Text(
          playing
              ? tr('Pausa', 'Pause', '일시정지')
              : tr('Reproducir', 'Play', '재생'),
        ),
      ),
    );
  }
}

String _beatsText(double b) =>
    b == b.roundToDouble() ? b.round().toString() : b.toStringAsFixed(1);
