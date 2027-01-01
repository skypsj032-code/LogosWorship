// Español, inglés o coreano. Sin archivos de traducciones: cada frase lleva sus versiones
// donde se usa, `tr('Cancelar', 'Cancel', '취소')`. El coreano es opcional: si falta,
// se muestra el inglés.
import 'dart:ui';

/// Idioma elegido en Ajustes (se guarda en ajustes.json).
enum AppLanguage { auto, ko, es, en }

/// Idioma en uso. Es global de cada Isolate: quien lance uno que escriba textos debe pasarlo.
bool spanish = true;
bool korean = false;

/// En las pruebas: idioma del teléfono que se usa en lugar del real.
Locale? debugLocaleOverride;

/// Idioma que se usa de verdad: [AppLanguage.auto] sigue al del teléfono (español, coreano o inglés).
AppLanguage resolveLanguage(AppLanguage l) => switch (l) {
  AppLanguage.es => AppLanguage.es,
  AppLanguage.en => AppLanguage.en,
  AppLanguage.ko => AppLanguage.ko,
  AppLanguage.auto => switch ((debugLocaleOverride ??
          PlatformDispatcher.instance.locale)
      .languageCode) {
    'es' => AppLanguage.es,
    'ko' => AppLanguage.ko,
    _ => AppLanguage.en,
  },
};

/// Fija [spanish] y [korean] según el idioma elegido (o el del teléfono con [AppLanguage.auto]).
void applyLanguage(AppLanguage l) {
  final r = resolveLanguage(l);
  spanish = r == AppLanguage.es;
  korean = r == AppLanguage.ko;
}

String tr(String es, String en, [String? ko]) =>
    korean ? (ko ?? en) : (spanish ? es : en);
