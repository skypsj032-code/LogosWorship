// 3단계 — NOW/NEXT Stage Mode 화면(stage_mode_screen.dart).
//
// 어두운 예배실에서 한눈에 읽히는 고대비·큰 글씨 화면이다. 위젯 색은 앱 테마(밝게/어둡게)와
// 상관없이 검은 바탕·흰 글씨로 고정한다.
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

import 'engine/section_queue.dart';
import 'engine/worship_pad.dart';
import 'ui/palette.dart';
import 'ui/service_lock_button.dart';

/// Stage Mode 화면 하나가 그리는 데 필요한 값 전부.
class StageModeState {
  const StageModeState({
    required this.title,
    required this.snapshot,
    required this.pad,
    required this.locked,
    this.tempoPct = 100,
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

  @override
  bool operator ==(Object other) =>
      other is StageModeState &&
      other.title == title &&
      other.snapshot == snapshot &&
      other.pad == pad &&
      other.locked == locked &&
      other.tempoPct == tempoPct;

  @override
  int get hashCode => Object.hash(title, snapshot, pad, locked, tempoPct);
}

/// Stage Mode 전용 색: 검은 바탕에 흰 글씨, 강조는 금색·하늘색·초록.
abstract final class _StageColors {
  static const bg = Color(0xFF000000);
  static const panel = Color(0xFF101318);
  static const panel2 = Color(0xFF1B2029);
  static const line = Color(0xFF3A4252);
  static const text = Color(0xFFFFFFFF);
  static const muted = Color(0xFFB8BFCC);
  static const accent = Color(0xFFFFC857);
  static const pending = Color(0xFF56D0FF);
  static const go = Color(0xFF4BE38A);
  static const dark = Color(0xFF05070A);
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
    final dark = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: _StageColors.accent,
            brightness: Brightness.dark,
          ).copyWith(
            primary: _StageColors.accent,
            onPrimary: _StageColors.dark,
            surface: _StageColors.panel,
            onSurface: _StageColors.text,
          ),
      scaffoldBackgroundColor: _StageColors.bg,
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: _StageColors.text,
        contentTextStyle: TextStyle(color: _StageColors.dark, fontSize: 16),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return Theme(
      data: dark,
      child: ValueListenableBuilder<StageModeState>(
        valueListenable: widget.state,
        builder: (context, s, _) => PopScope(
          canPop: !s.locked,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && s.locked) _noticeLocked();
          },
          child: Scaffold(
            backgroundColor: _StageColors.bg,
            body: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(s),
                  if (s.locked) _lockBanner(),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _nowPanel(s),
                          const SizedBox(height: 10),
                          _nextPanel(s),
                          const SizedBox(height: 14),
                          _jumpGrid(s),
                          const SizedBox(height: 14),
                          _loopButton(s),
                          const SizedBox(height: 14),
                          _padPanel(s),
                          const SizedBox(height: 14),
                          _playButton(s),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── 머리줄 ────────────────────────────────────────────────────
  Widget _header(StageModeState s) {
    final facts = [
      tr('Modo escenario', 'Stage Mode', '무대 모드'),
      if (s.tempoPct != 100) '${s.tempoPct} %',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 8, 4),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('stage-exit'),
            tooltip: tr('Salir', 'Exit', '나가기'),
            iconSize: 28,
            color: _StageColors.text,
            onPressed: s.locked ? _noticeLocked : _exit,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _StageColors.text,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  facts,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _StageColors.muted,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          ServiceLockButton(
            key: const ValueKey('stage-lock'),
            locked: s.locked,
            onLock: widget.onLock,
            onUnlockRequested: _onUnlockRequested,
            size: 56,
            iconSize: 30,
          ),
        ],
      ),
    );
  }

  Widget _lockBanner() => Container(
    key: const ValueKey('stage-lock-banner'),
    margin: const EdgeInsets.fromLTRB(16, 2, 16, 6),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: _StageColors.accent.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: _StageColors.accent, width: 1.5),
    ),
    child: Row(
      children: [
        const Icon(Icons.lock_rounded, color: _StageColors.accent, size: 22),
        const SizedBox(width: 8),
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
            style: const TextStyle(
              color: _StageColors.accent,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );

  // ── NOW ───────────────────────────────────────────────────────
  Widget _nowPanel(StageModeState s) {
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
        ),
      if (snap.beatInBar != null && snap.beatsInBar != null)
        _meta(
          const ValueKey('stage-beat-count'),
          tr(
            'Pulso ${snap.beatInBar} / ${snap.beatsInBar}',
            'Beat ${snap.beatInBar} / ${snap.beatsInBar}',
            '${snap.beatInBar} / ${snap.beatsInBar}박',
          ),
        ),
      if (snap.toBoundaryBeats != null)
        _meta(
          const ValueKey('stage-to-boundary'),
          tr(
            'Faltan ${_beatsText(snap.toBoundaryBeats!)} pulsos para el compás',
            '${_beatsText(snap.toBoundaryBeats!)} beats to next bar',
            '다음 마디까지 ${_beatsText(snap.toBoundaryBeats!)}박',
          ),
        ),
      if (snap.hasLoop)
        _meta(
          const ValueKey('stage-loop-status'),
          tr(
            'Bucle: ${snap.looping?.label ?? ''}',
            'Looping: ${snap.looping?.label ?? ''}',
            '반복 중: ${snap.looping?.label ?? ''}',
          ),
          color: _StageColors.go,
        ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: _StageColors.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _StageColors.accent, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'NOW',
                style: TextStyle(
                  color: _StageColors.accent,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.6,
                ),
              ),
              const SizedBox(width: 12),
              if (snap.currentBar != null)
                Text(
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
                  style: const TextStyle(
                    color: _StageColors.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontFeatures: Palette.tabular,
                  ),
                ),
              const Spacer(),
              if (snap.beatInBar != null && snap.beatsInBar != null)
                _beatDots(snap.beatInBar!, snap.beatsInBar!),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                key: const ValueKey('stage-now-label'),
                maxLines: 1,
                style: TextStyle(
                  color: _StageColors.text,
                  fontSize: big ? 56 : 30,
                  fontWeight: FontWeight.w900,
                  height: 1.1,
                ),
              ),
            ),
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 14, runSpacing: 4, children: meta),
          ],
        ],
      ),
    );
  }

  Widget _beatDots(int beat, int beats) {
    final n = beats.clamp(1, 12);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var k = 1; k <= n; k++) ...[
          if (k > 1) const SizedBox(width: 4),
          Container(
            width: k == 1 ? 14 : 10,
            height: k == 1 ? 14 : 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: k == beat
                  ? _StageColors.accent
                  : (k < beat ? _StageColors.muted : _StageColors.line),
            ),
          ),
        ],
      ],
    );
  }

  Widget _meta(Key key, String text, {Color color = _StageColors.muted}) =>
      Text(
        text,
        key: key,
        style: TextStyle(
          color: color,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          fontFeatures: Palette.tabular,
        ),
      );

  // ── NEXT ──────────────────────────────────────────────────────
  Widget _nextPanel(StageModeState s) {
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
    final accentColor = hasPending ? _StageColors.pending : _StageColors.muted;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: hasPending
            ? _StageColors.pending.withValues(alpha: 0.12)
            : _StageColors.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: hasPending ? _StageColors.pending : _StageColors.line,
          width: hasPending ? 2 : 1,
        ),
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
              const SizedBox(width: 12),
              if (hasPending)
                Container(
                  key: const ValueKey('stage-pending-badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _StageColors.pending,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    tr('En el próximo compás', 'Next bar', '다음 마디에 실행'),
                    style: const TextStyle(
                      color: _StageColors.dark,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                key: const ValueKey('stage-next-label'),
                maxLines: 1,
                style: TextStyle(
                  color: hasPending ? _StageColors.pending : _StageColors.text,
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            key: const ValueKey('stage-next-meta'),
            style: TextStyle(
              color: accentColor,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }

  // ── 원터치 섹션 점프 그리드 ────────────────────────────────────
  Widget _jumpGrid(StageModeState s) {
    final snap = s.snapshot;
    if (snap.markers.isEmpty) return const SizedBox.shrink();
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: snap.markers.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.7,
      ),
      itemBuilder: (context, i) => _jumpTile(s, i),
    );
  }

  Widget _jumpTile(StageModeState s, int i) {
    final snap = s.snapshot;
    final m = snap.markers[i];
    final isNow = i == snap.nowIndex;
    final isPending = i == snap.pendingIndex;
    final isLoop = i == snap.loopIndex;
    final bg = isPending
        ? _StageColors.pending
        : isNow
        ? _StageColors.accent.withValues(alpha: 0.22)
        : _StageColors.panel2;
    final edge = isPending
        ? _StageColors.pending
        : isNow
        ? _StageColors.accent
        : isLoop
        ? _StageColors.go
        : _StageColors.line;
    final fg = isPending ? _StageColors.dark : _StageColors.text;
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
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: edge, width: isNow || isPending ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('stage-jump-${m.id}'),
        // 섹션 점프는 서비스 락 중에도 허용되는 안전한 제어다.
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onJump(i);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  m.label,
                  maxLines: 1,
                  style: TextStyle(
                    color: fg,
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  meta,
                  maxLines: 1,
                  style: TextStyle(
                    color: isPending ? _StageColors.dark : _StageColors.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: Palette.tabular,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── 현재 섹션 반복 ────────────────────────────────────────────
  Widget _loopButton(StageModeState s) {
    final snap = s.snapshot;
    final on = snap.hasLoop;
    final canLoop = snap.nowIndex >= 0 || on;
    return SizedBox(
      height: 64,
      child: FilledButton.icon(
        key: const ValueKey('stage-loop'),
        style: FilledButton.styleFrom(
          backgroundColor: on ? _StageColors.go : _StageColors.panel2,
          foregroundColor: on ? _StageColors.dark : _StageColors.text,
          disabledBackgroundColor: _StageColors.panel,
          disabledForegroundColor: _StageColors.line,
          side: BorderSide(
            color: on ? _StageColors.go : _StageColors.line,
            width: 1.5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        onPressed: canLoop ? widget.onToggleLoop : null,
        icon: Icon(
          on ? Icons.repeat_on_rounded : Icons.repeat_rounded,
          size: 28,
        ),
        label: Text(
          on
              ? tr(
                  'Quitar bucle · ${snap.looping?.label ?? ''}',
                  'Stop loop · ${snap.looping?.label ?? ''}',
                  '섹션 반복 끄기 · ${snap.looping?.label ?? ''}',
                )
              : tr('Repetir esta sección', 'Loop this section', '현재 섹션 반복'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  // ── 패드 빠른 제어 ────────────────────────────────────────────
  Widget _padPanel(StageModeState s) {
    final pad = s.pad;
    return Material(
      color: _StageColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: _StageColors.line, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.waves_rounded,
                  color: _StageColors.muted,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  tr('Pad', 'Pad', '패드'),
                  style: const TextStyle(
                    color: _StageColors.text,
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
                      color: pad.sounding
                          ? _StageColors.accent
                          : _StageColors.muted,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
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
            const SizedBox(height: 4),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final k in PadKey.values) _padKey(k, pad.key == k),
              ],
            ),
            const SizedBox(height: 2),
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
                style: const TextStyle(
                  color: _StageColors.text,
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

  Widget _padKey(PadKey k, bool selected) => SizedBox(
    height: 44,
    width: 44,
    child: OutlinedButton(
      key: ValueKey('stage-pad-key-${k.name}'),
      style: OutlinedButton.styleFrom(
        padding: EdgeInsets.zero,
        backgroundColor: selected ? _StageColors.accent : _StageColors.panel2,
        foregroundColor: selected ? _StageColors.dark : _StageColors.text,
        side: BorderSide(
          color: selected ? _StageColors.accent : _StageColors.line,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
      ),
      onPressed: () {
        HapticFeedback.selectionClick();
        widget.onPadKey(k);
      },
      child: Text(k.label),
    ),
  );

  // ── 재생/일시정지 ─────────────────────────────────────────────
  Widget _playButton(StageModeState s) {
    final playing = s.snapshot.playing;
    return SizedBox(
      height: 72,
      child: FilledButton.icon(
        key: const ValueKey('stage-play'),
        style: FilledButton.styleFrom(
          backgroundColor: _StageColors.text,
          foregroundColor: _StageColors.dark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
        ),
        onPressed: widget.onPlayPause,
        icon: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 38,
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
