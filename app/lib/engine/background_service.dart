// Servicio en primer plano y notificación de progreso (Android).
//
// El motor (separar pistas, analizar, reproducir) vive en el proceso de la app: si Android
// lo cierra al salir de la app, el trabajo se corta. Para que siga aunque la pantalla se
// apague o el usuario se vaya a otra app, Flutter manda el estado a un servicio en primer
// plano nativo (canal `open_stems/background`) que muestra una notificación con título,
// texto, barra/porcentaje y, si se puede, botón de cancelar. Al acabar, la notificación se
// convierte en un aviso de «terminado» que abre la app al tocarlo.
//
// Este archivo no usa widgets: se puede probar con una plataforma falsa.
import 'dart:async';

import '../i18n.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'separation_job.dart';

/// Tipo de notificación de primer plano: trabajo con progreso o reproducción.
enum BgMode { progress, playback }

/// Estado que se refleja en la notificación.
enum BgStatus { running, done, failed, cancelled }

/// Lo que se pide a la plataforma que muestre.
@immutable
class BgNotification {
  const BgNotification({
    required this.mode,
    required this.status,
    required this.title,
    required this.text,
    this.percent,
    this.cancelLabel,
    this.pauseLabel,
  });

  final BgMode mode;
  final BgStatus status;

  /// Nombre de la canción (título de la notificación).
  final String title;

  /// Línea de estado («트랙 분리 중… 42 %»…).
  final String text;

  /// 0..100. null = barra indeterminada (animada).
  final int? percent;

  /// Botón «Cancelar». null = sin botón.
  final String? cancelLabel;

  /// Botón «Pausa» (solo reproducción). null = sin botón.
  final String? pauseLabel;

  bool get running => status == BgStatus.running;
  bool get hasCancel => cancelLabel != null;

  BgNotification copyWith({
    BgMode? mode,
    BgStatus? status,
    String? title,
    String? text,
    int? percent,
    bool clearPercent = false,
    String? cancelLabel,
    bool clearCancel = false,
    String? pauseLabel,
  }) => BgNotification(
    mode: mode ?? this.mode,
    status: status ?? this.status,
    title: title ?? this.title,
    text: text ?? this.text,
    percent: clearPercent ? null : (percent ?? this.percent),
    cancelLabel: clearCancel ? null : (cancelLabel ?? this.cancelLabel),
    pauseLabel: pauseLabel ?? this.pauseLabel,
  );

  @override
  bool operator ==(Object other) =>
      other is BgNotification &&
      other.mode == mode &&
      other.status == status &&
      other.title == title &&
      other.text == text &&
      other.percent == percent &&
      other.cancelLabel == cancelLabel &&
      other.pauseLabel == pauseLabel;

  @override
  int get hashCode =>
      Object.hash(mode, status, title, text, percent, cancelLabel, pauseLabel);

  @override
  String toString() =>
      'BgNotification(${mode.name}, ${status.name}, "$title", "$text", '
      'percent: $percent, cancel: $cancelLabel, pause: $pauseLabel)';
}

/// Acciones que llegan de los botones de la notificación: `cancel`, `pause`.
abstract class BackgroundPlatform {
  /// Pide permiso de notificaciones (Android 13+). true si se pueden mostrar.
  Future<bool> requestPermission();

  /// ¿Las notificaciones están permitidas? No muestra ningún diálogo.
  Future<bool> enabled();

  /// Inicia o actualiza la notificación en primer plano.
  Future<void> show(BgNotification n);

  /// Quita la notificación en primer plano y deja un aviso de terminado.
  Future<void> finish({required String title, required String text});

  /// Quita la notificación en primer plano sin dejar aviso.
  Future<void> stop();

  /// Botones pulsados en la notificación.
  Stream<String> get actions;
}

/// Implementación real: canal `open_stems/background` con MainActivity/BackgroundTaskService.
/// Si el canal no existe (pruebas de widgets, escritorio), todo es un no-op silencioso.
class MethodChannelBackgroundPlatform implements BackgroundPlatform {
  MethodChannelBackgroundPlatform({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('open_stems/background') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onAction') {
        final action = call.arguments;
        if (action is String) _actions.add(action);
      }
      return null;
    });
  }

  final MethodChannel _channel;
  final _actions = StreamController<String>.broadcast();

  @override
  Stream<String> get actions => _actions.stream;

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> requestPermission() async =>
      await _call<bool>('requestPermission') ?? false;

  @override
  Future<bool> enabled() async => await _call<bool>('enabled') ?? false;

  @override
  Future<void> show(BgNotification n) => _call<void>('show', {
    'mode': n.mode.name,
    'title': n.title,
    'text': n.text,
    if (n.percent != null) 'percent': n.percent,
    if (n.cancelLabel != null) 'cancelLabel': n.cancelLabel,
    if (n.pauseLabel != null) 'pauseLabel': n.pauseLabel,
  });

  @override
  Future<void> finish({required String title, required String text}) =>
      _call<void>('finish', {'title': title, 'text': text});

  @override
  Future<void> stop() => _call<void>('stop');
}

BackgroundPlatform? _defaultPlatform;

/// Plataforma compartida del proceso (se crea al primer uso).
BackgroundPlatform get backgroundPlatform =>
    _defaultPlatform ??= MethodChannelBackgroundPlatform();

// ── Ranura única: una sola notificación de primer plano a la vez ───────────────
Object? _slot;

/// Reserva la ranura para [owner]. Con [preempt] la quita a quien la tenga
/// (separar pistas manda sobre la reproducción). Devuelve si quedó reservada.
bool claimBackgroundSlot(Object owner, {bool preempt = false}) {
  if (_slot == null || identical(_slot, owner)) {
    _slot = owner;
    return true;
  }
  if (preempt) {
    _slot = owner;
    return true;
  }
  return false;
}

/// Suelta la ranura solo si es de [owner]. Devuelve si era suya.
bool releaseBackgroundSlot(Object owner) {
  if (!identical(_slot, owner)) return false;
  _slot = null;
  return true;
}

@visibleForTesting
void resetBackgroundSlot() => _slot = null;

// ── Textos de la separación ────────────────────────────────────────────────────

String _mmss(Duration d) {
  final m = d.inMinutes;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Traduce el estado de [SeparationJob] a la notificación que ve el usuario.
BgNotification separationNotification(
  JobState s,
  String song, {
  Duration elapsed = Duration.zero,
}) {
  final pct = (s.overall.clamp(0.0, 1.0) * 100).floor();
  final cancel = tr('Cancelar', 'Cancel', '취소');
  switch (s.phase) {
    case JobPhase.loadingModel:
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.running,
        title: song,
        text: tr('Cargando el modelo…', 'Loading the model…', '모델을 불러오는 중…'),
        cancelLabel: cancel,
      );
    case JobPhase.decoding:
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.running,
        title: song,
        text: tr('Leyendo la canción…', 'Reading the song…', '곡을 읽는 중…'),
        cancelLabel: cancel,
      );
    case JobPhase.separating:
      final what = s.twoPasses
          ? tr('Voz, batería y bajo', 'Vocals, drums and bass', '보컬·드럼·베이스 분리')
          : tr('Separando', 'Separating', '트랙 분리');
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.running,
        title: song,
        text: '$what… $pct %',
        percent: pct,
        cancelLabel: cancel,
      );
    case JobPhase.refining:
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.running,
        title: song,
        text: tr(
          'Guitarra y piano… $pct %',
          'Guitar and piano… $pct %',
          '기타·피아노 분리 중… $pct %',
        ),
        percent: pct,
        cancelLabel: cancel,
      );
    case JobPhase.done:
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.done,
        title: song,
        text: tr(
          'Lista en ${_mmss(elapsed)}',
          'Done in ${_mmss(elapsed)}',
          '${_mmss(elapsed)} 만에 완료',
        ),
        percent: 100,
      );
    case JobPhase.cancelled:
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.cancelled,
        title: song,
        text: s.refineOnly
            ? tr(
                'Cancelada · sigue con 4 pistas',
                'Cancelled · keeping 4 stems',
                '취소됨 · 4트랙 유지',
              )
            : tr('Cancelada', 'Cancelled', '취소됨'),
      );
    case JobPhase.failed:
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.failed,
        title: song,
        text: s.refineOnly
            ? tr(
                'No se pudieron sacar guitarra y piano',
                'Couldn\'t extract guitar and piano',
                '기타와 피아노를 분리하지 못했어요',
              )
            : tr('No se pudo separar', 'Couldn\'t separate', '트랙을 나누지 못했어요'),
      );
  }
}

// ── Controlador de la biblioteca: separar / refinar / preparar carpeta ────────

/// Lleva el estado de un trabajo largo a la notificación (y lo guarda para la interfaz).
class BackgroundJobController extends ChangeNotifier {
  BackgroundJobController({BackgroundPlatform? platform})
    : _platform = platform ?? backgroundPlatform,
      _owner = Object() {
    _actionSub = _platform.actions.listen(_onAction);
  }

  final BackgroundPlatform _platform;
  final Object _owner;
  StreamSubscription<String>? _actionSub;
  StreamSubscription<JobState>? _jobSub;

  BgNotification? _notification;

  /// Última notificación mostrada (o null si no hay trabajo).
  BgNotification? get notification => _notification;
  bool get busy => _notification?.running ?? false;

  VoidCallback? _onCancel;
  bool _cancelRequested = false;
  bool _cancelling = false;
  final _clock = Stopwatch();

  /// Permiso pedido una vez por controlador (Android 13+).
  bool _permissionAsked = false;

  Future<void> _askPermission() async {
    if (_permissionAsked) return;
    _permissionAsked = true;
    await _platform.requestPermission();
  }

  bool _claim({bool preempt = false}) =>
      claimBackgroundSlot(_owner, preempt: preempt);

  void _publish(BgNotification? n) {
    if (_notification == n) return;
    _notification = n;
    notifyListeners();
  }

  /// Sigue una separación («Separar canción» o «Pasar a Completo»).
  Future<void> trackSeparation({
    required Stream<JobState> states,
    required JobState initial,
    required String song,
    required VoidCallback onCancel,
  }) async {
    await _jobSub?.cancel();
    _jobSub = null;
    _cancelRequested = false;
    _cancelling = false;
    _onCancel = onCancel;
    _clock
      ..reset()
      ..start();
    await _askPermission();
    _claim(preempt: true);
    _jobSub = states.listen(_onJob);
    _emit(separationNotification(initial, song));
  }

  void _onJob(JobState s) {
    final title = _notification?.title ?? '';
    if (s.running) {
      // Si ya se pidió cancelar, se queda «Cancelando…» hasta que el motor pare.
      if (_cancelRequested) return;
      _emit(separationNotification(s, title, elapsed: _clock.elapsed));
      return;
    }
    _clock.stop();
    _jobSub?.cancel();
    _jobSub = null;
    final finalState = separationNotification(
      s,
      title,
      elapsed: _clock.elapsed,
    );
    _publish(finalState);
    _onCancel = null;
    switch (s.phase) {
      case JobPhase.done:
      case JobPhase.failed:
        _platform.finish(title: finalState.title, text: finalState.text);
      case JobPhase.cancelled:
        _platform.stop();
      default:
        break;
    }
    releaseBackgroundSlot(_owner);
  }

  void _emit(BgNotification n) {
    final changed = _notification != n;
    _publish(n);
    if (changed && _claim()) _platform.show(n);
  }

  /// Tarea manual (preparar una carpeta importada): [percent] null = indeterminada.
  Future<void> startTask({
    required String title,
    required String text,
    int? percent,
  }) async {
    await _jobSub?.cancel();
    _jobSub = null;
    _onCancel = null;
    _cancelRequested = false;
    _cancelling = false;
    await _askPermission();
    _claim(preempt: true);
    _publish(
      BgNotification(
        mode: BgMode.progress,
        status: BgStatus.running,
        title: title,
        text: text,
        percent: percent,
      ),
    );
    _platform.show(_notification!);
  }

  /// Avance de la tarea manual.
  void updateTask({required String text, int? percent}) {
    final cur = _notification;
    if (cur == null || cur.mode != BgMode.progress) return;
    final next = cur.copyWith(
      status: BgStatus.running,
      text: text,
      percent: percent,
      clearPercent: percent == null,
      clearCancel: true,
    );
    if (next == cur) return;
    _publish(next);
    if (_claim()) _platform.show(next);
  }

  /// La tarea manual acaba bien: aviso de terminado que abre la app.
  void finishTask({required String text}) {
    final cur = _notification;
    if (cur == null) return;
    final done = BgNotification(
      mode: BgMode.progress,
      status: BgStatus.done,
      title: cur.title,
      text: text,
      percent: 100,
    );
    _publish(done);
    _platform.finish(title: done.title, text: done.text);
    releaseBackgroundSlot(_owner);
  }

  /// La tarea manual falla: aviso de error.
  void failTask({required String text}) {
    final cur = _notification;
    if (cur == null) return;
    final failed = BgNotification(
      mode: BgMode.progress,
      status: BgStatus.failed,
      title: cur.title,
      text: text,
    );
    _publish(failed);
    _platform.finish(title: failed.title, text: failed.text);
    releaseBackgroundSlot(_owner);
  }

  /// Quita la notificación sin aviso (p. ej. al cerrar la tarjeta del trabajo).
  Future<void> dismiss() async {
    await _jobSub?.cancel();
    _jobSub = null;
    _onCancel = null;
    final had = _notification != null;
    _publish(null);
    final owned = releaseBackgroundSlot(_owner);
    if (had && owned) await _platform.stop();
  }

  void _onAction(String action) {
    if (action != 'cancel' || _cancelling) return;
    final cancel = _onCancel;
    if (cancel == null) return;
    _cancelling = true;
    _cancelRequested = true;
    _onCancel = null;
    final cur = _notification;
    if (cur != null) {
      _emit(
        cur.copyWith(
          text: tr('Cancelando…', 'Cancelling…', '취소하는 중…'),
          clearPercent: true,
          clearCancel: true,
        ),
      );
    }
    cancel();
  }

  @override
  void dispose() {
    _actionSub?.cancel();
    _jobSub?.cancel();
    if (_notification?.running ?? false) {
      releaseBackgroundSlot(_owner);
      _platform.stop();
    }
    super.dispose();
  }
}

// ── Sesión del mezclador: análisis con progreso o reproducción en segundo plano ─

/// Mantiene la notificación del mezclador al día: una sola notificación que muestra el
/// análisis en curso (si lo hay) o, si no, la reproducción cuando la app está oculta.
class BackgroundSession {
  BackgroundSession({BackgroundPlatform? platform})
    : _platform = platform ?? backgroundPlatform,
      _owner = Object() {
    _actionSub = _platform.actions.listen((a) {
      if (a == 'pause') onPause?.call();
      if (a == 'resume') onResume?.call();
    });
  }

  final BackgroundPlatform _platform;
  final Object _owner;
  StreamSubscription<String>? _actionSub;
  BgNotification? _shown;
  bool _permissionAsked = false;
  Future<bool> _queue = Future<bool>.value(false);

  /// Botón «Pausa» de la notificación de reproducción.
  VoidCallback? onPause;

  /// Botón «Reanudar» (si se muestra).
  VoidCallback? onResume;

  /// Notificación visible ahora mismo (null = ninguna).
  BgNotification? get shown => _shown;

  /// Ajusta la notificación a [desired]; null la quita. Devuelve si quedó mostrada.
  /// Las llamadas se aplican en orden (una cola): un «quitar» nunca queda detrás de un
  /// «mostrar» viejo.
  Future<bool> sync(BgNotification? desired) {
    final run = _queue.then((_) => _apply(desired));
    _queue = run.then((v) => v, onError: (_) => false);
    return run;
  }

  Future<bool> _apply(BgNotification? desired) async {
    if (desired == _shown) return _shown != null;
    if (desired == null) {
      if (_shown == null) return false;
      _shown = null;
      releaseBackgroundSlot(_owner);
      await _platform.stop();
      return false;
    }
    if (_shown == null) {
      if (!claimBackgroundSlot(_owner)) return false;
      if (!_permissionAsked) {
        _permissionAsked = true;
        await _platform.requestPermission();
      }
    }
    _shown = desired;
    await _platform.show(desired);
    return true;
  }

  void dispose() {
    _actionSub?.cancel();
    if (_shown != null) {
      _shown = null;
      releaseBackgroundSlot(_owner);
      _platform.stop();
    }
  }
}
