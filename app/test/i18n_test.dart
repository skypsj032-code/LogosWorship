import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/i18n.dart';

void main() {
  setUp(() {
    spanish = true;
    korean = false;
    debugLocaleOverride = null;
  });
  tearDown(() {
    spanish = true;
    korean = false;
    debugLocaleOverride = null;
  });

  test('tr elige español, inglés o coreano', () {
    expect(tr('Cancelar', 'Cancel', '취소'), 'Cancelar');
    spanish = false;
    expect(tr('Cancelar', 'Cancel', '취소'), 'Cancel');
    korean = true;
    expect(tr('Cancelar', 'Cancel', '취소'), '취소');
  });

  test('si falta la versión coreana, se muestra el inglés', () {
    korean = true;
    spanish = false;
    expect(tr('Solo', 'Solo'), 'Solo');
  });

  test('applyLanguage fija spanish y korean', () {
    applyLanguage(AppLanguage.ko);
    expect(korean, isTrue);
    expect(spanish, isFalse);
    applyLanguage(AppLanguage.es);
    expect(korean, isFalse);
    expect(spanish, isTrue);
    applyLanguage(AppLanguage.en);
    expect(korean, isFalse);
    expect(spanish, isFalse);
  });

  test('auto sigue el idioma del teléfono', () {
    debugLocaleOverride = const Locale('ko', 'KR');
    expect(resolveLanguage(AppLanguage.auto), AppLanguage.ko);
    applyLanguage(AppLanguage.auto);
    expect(korean, isTrue);
    expect(spanish, isFalse);
    expect(tr('Ajustes', 'Settings', '설정'), '설정');

    debugLocaleOverride = const Locale('es', 'MX');
    expect(resolveLanguage(AppLanguage.auto), AppLanguage.es);

    debugLocaleOverride = const Locale('en', 'US');
    expect(resolveLanguage(AppLanguage.auto), AppLanguage.en);

    debugLocaleOverride = const Locale('ja');
    expect(resolveLanguage(AppLanguage.auto), AppLanguage.en);
  });

  test('ko, es y en no dependen del teléfono', () {
    expect(resolveLanguage(AppLanguage.ko), AppLanguage.ko);
    expect(resolveLanguage(AppLanguage.es), AppLanguage.es);
    expect(resolveLanguage(AppLanguage.en), AppLanguage.en);
  });
}
