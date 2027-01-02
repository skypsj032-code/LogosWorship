// 「뒤로가기 두 번으로 종료」 — 루트 화면(라이브러리)에서 쓰는 순수 상태.
//
// 첫 번째 뒤로가기: 바로 끄지 않고 안내를 띄운 뒤 [window](2초) 동안만 «종료 대기»로
// 무장한다. 그 안에 두 번째 뒤로가기가 오면 true(지금 종료), 2초가 지나면 저절로 풀리고
// 다음 뒤로가기는 다시 첫 번째가 된다. 위젯과 상관없이 시험할 수 있다.
import 'dart:async';

import '../i18n.dart';

/// 두 번째 뒤로가기를 기다리는 시간.
const doubleBackWindow = Duration(seconds: 2);

/// 첫 번째 뒤로가기 때 보여 주는 안내. [busy]면 진행 중인 작업이 취소된다고 알린다.
String backExitHint({required bool busy}) => busy
    ? tr(
        'Hay un trabajo en curso. Pulsa atrás otra vez para cancelarlo y salir.',
        'A job is running. Press back again to cancel it and exit.',
        '반주 작업이 진행 중이에요. 뒤로가기를 한 번 더 누르면 취소되고 종료됩니다',
      )
    : tr(
        'Pulsa atrás otra vez para salir.',
        'Press back again to exit.',
        '뒤로가기를 한 번 더 누르면 종료됩니다',
      );

class DoubleBackExit {
  DoubleBackExit({this.window = doubleBackWindow});

  /// Cuánto dura la espera del segundo toque.
  final Duration window;

  Timer? _timer;
  bool _armed = false;

  /// ¿Está esperando el segundo «atrás»?
  bool get armed => _armed;

  /// Pulsa «atrás». Devuelve true si es el segundo toque dentro de [window] (hay que salir).
  bool press({void Function()? onArmed, void Function()? onDisarm}) {
    if (_armed) {
      _timer?.cancel();
      _timer = null;
      _armed = false;
      return true;
    }
    _armed = true;
    _timer = Timer(window, () {
      _timer = null;
      _armed = false;
      onDisarm?.call();
    });
    onArmed?.call();
    return false;
  }

  /// Olvida el primer toque (p. ej. al salir de la pantalla).
  void reset() {
    _timer?.cancel();
    _timer = null;
    _armed = false;
  }
}
