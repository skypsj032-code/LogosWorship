// 서비스 락 버튼: 풀려 있을 때는 한 번 눌러 잠그고, 잠겨 있을 때는 2초 길게 눌러야 해제를 묻는다.
//
// 실수 탭으로 락이 풀리지 않도록 해제는 [ServiceLock.holdToUnlock] 길게 누르기 + 확인
// 대화상자 두 단계다. 누르는 동안 남은 시간이 고리로 차오른다.
// 상태(잠겼는지)는 화면이 들고, 이 위젯은 알리기만 한다.
// 색은 테마의 ColorScheme(M3 역할)에서 읽는다: Stage Mode는 고정 dark, 믹서는 앱 테마.
import '../i18n.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/service_lock.dart';
import 'theme.dart';

class ServiceLockButton extends StatefulWidget {
  const ServiceLockButton({
    super.key,
    required this.locked,
    required this.onLock,
    required this.onUnlockRequested,
    this.size = Sizes.minTouchTarget,
    this.iconSize = 24,
  });

  /// 지금 잠겨 있는가.
  final bool locked;

  /// 풀린 상태에서 눌렀을 때: 락을 켠다.
  final VoidCallback onLock;

  /// 잠긴 상태에서 [ServiceLock.holdToUnlock] 동안 길게 눌렀을 때: 해제 확인을 묻는다.
  final VoidCallback onUnlockRequested;

  /// 버튼 터치 영역(한 변, dp). 최소 48.
  final double size;

  final double iconSize;

  @override
  State<ServiceLockButton> createState() => _ServiceLockButtonState();
}

class _ServiceLockButtonState extends State<ServiceLockButton> {
  Timer? _hold;
  double _progress = 0;

  @override
  void didUpdateWidget(ServiceLockButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.locked) _stopHold();
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  void _startHold() {
    _hold?.cancel();
    const stepMs = 16;
    final total = ServiceLock.holdToUnlock.inMilliseconds;
    var elapsed = 0;
    // 실제 시간(Stopwatch)이 아니라 타이머가 흐른 시간을 센다: 위젯 테스트의 가짜 시간에서도
    // 똑같이 2초가 차고, 기기에서는 33 ms 틱에 누적 오차가 16 ms 안쪽이다.
    _hold = Timer.periodic(const Duration(milliseconds: stepMs), (t) {
      elapsed += stepMs;
      final f = elapsed / total;
      if (f >= 1) {
        t.cancel();
        _hold = null;
        if (mounted) setState(() => _progress = 0);
        HapticFeedback.heavyImpact();
        widget.onUnlockRequested();
      } else if (mounted) {
        setState(() => _progress = f);
      }
    });
  }

  void _stopHold() {
    _hold?.cancel();
    _hold = null;
    if (_progress != 0 && mounted) setState(() => _progress = 0);
  }

  bool get _holding => _hold != null && _progress > 0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final locked = widget.locked;
    final icon = locked ? Icons.lock_rounded : Icons.lock_open_rounded;
    final tip = locked
        ? tr(
            'Servicio bloqueado — mantén pulsado 2 s para desbloquear',
            'Service locked — hold 2 s to unlock',
            '서비스 락 켜짐 — 2초 길게 눌러 해제',
          )
        : tr('Bloquear el servicio', 'Lock service', '서비스 락 켜기');
    final bg = locked ? cs.primaryContainer : cs.surfaceContainerHigh;
    final color = locked ? cs.onPrimaryContainer : cs.onSurface;
    // Tooltip으로 감싸지 않는다: Tooltip의 길게 누르기 인식기가 제스처 경합에서 이겨
    // 정작 2초 길게 누르기(onTapDown)가 전달되지 않는다. 안내는 Semantics로 남긴다.
    return Semantics(
      button: true,
      label: tip,
      hint: tip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: locked ? null : widget.onLock,
        onTapDown: locked ? (_) => _startHold() : null,
        onTapUp: locked ? (_) => _stopHold() : null,
        onTapCancel: locked ? _stopHold : null,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // M3 tonal container: 잠김=primaryContainer, 풀림=surfaceContainerHigh.
              Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              ),
              if (_holding)
                SizedBox.square(
                  dimension: widget.size - 4,
                  child: CircularProgressIndicator(
                    value: _progress,
                    strokeWidth: 3,
                    color: cs.primary,
                    backgroundColor: cs.outlineVariant,
                  ),
                ),
              Icon(
                icon,
                size: widget.iconSize,
                color: _holding ? cs.primary : color,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 서비스 락 해제 확인 대화상자. 해제하면 true.
Future<bool> confirmServiceUnlock(
  BuildContext context, {
  Key confirmKey = const ValueKey('service-lock-confirm'),
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        tr(
          '¿Quitar el bloqueo de servicio?',
          'Unlock service mode?',
          '서비스 락을 해제할까요?',
        ),
      ),
      content: Text(
        tr(
          'Se vuelven a poder usar salir de la canción, editar marcas y borrarlas. '
              'Vuelve a bloquearlo durante el culto.',
          'Leaving the song, editing marks and deleting them become available again. '
              'Lock it again during the service.',
          '해제하면 곡 나가기·마커 편집·삭제가 다시 가능해요. 예배 중에는 다시 잠가 두세요.',
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('service-lock-cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('Cancelar', 'Cancel', '취소')),
        ),
        FilledButton(
          key: confirmKey,
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('Desbloquear', 'Unlock', '해제')),
        ),
      ],
    ),
  );
  return ok == true;
}
