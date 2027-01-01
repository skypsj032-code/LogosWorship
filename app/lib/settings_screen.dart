import 'i18n.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'engine/model_store.dart';
import 'main.dart';

import 'package:flutter/services.dart';

import 'models_screen.dart';
import 'ui/palette.dart';

/// Ajustes guardados en `filesDir/ajustes.json` (sin dependencias extra).
/// Solo el build de GitHub lleva el aviso de donación (`--dart-define=DONACIONES=true`);
/// el de Google Play nunca (política de pagos).
const kDonations = bool.fromEnvironment('DONACIONES');
const kDonateUrl = String.fromEnvironment('DONACION_URL');

class Settings {
  Settings({
    this.quality = Quality.normal,
    this.theme = AppThemeMode.dark,
    this.language = AppLanguage.auto,
  });
  Quality quality;
  AppThemeMode theme;
  AppLanguage language;

  static File _file(String filesDir) => File('$filesDir/ajustes.json');

  static Settings load(String filesDir) {
    try {
      final j = jsonDecode(_file(filesDir).readAsStringSync());
      final m = j as Map<String, Object?>;
      return Settings(
        quality: Quality.values.firstWhere(
          (q) => q.name == m['quality'],
          orElse: () => Quality.normal,
        ),
        theme: AppThemeMode.values.firstWhere(
          (t) => t.name == m['theme'],
          orElse: () => AppThemeMode.dark,
        ),
        language: AppLanguage.values.firstWhere(
          (l) => l.name == m['language'],
          orElse: () => AppLanguage.auto,
        ),
      );
    } on Object {
      return Settings(); // sin archivo o dañado: valores por defecto
    }
  }

  void save(String filesDir) => _file(filesDir).writeAsStringSync(
    jsonEncode({
      'quality': quality.name,
      'theme': theme.name,
      'language': language.name,
    }),
    flush: true,
  );
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.info});
  final DeviceInfo info;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _gb(num mb) =>
      '${(mb / 1024).toStringAsFixed(1).replaceAll('.', tr(',', '.', '.'))} GB';

  /// Nombre de cada idioma en su propia lengua.
  String _languageName(AppLanguage l) => switch (l) {
    AppLanguage.auto => tr('Automático', 'Automatic', '자동'),
    AppLanguage.ko => '한국어',
    AppLanguage.es => 'Español',
    AppLanguage.en => 'English',
  };

  Future<void> _pickLanguage(AppLanguage current) async {
    final picked = await showDialog<AppLanguage>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Idioma', 'Language', '언어')),
        children: [
          for (final l in AppLanguage.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, l),
              child: Row(
                children: [
                  Icon(
                    l == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: l == current ? Palette.text : Palette.muted,
                  ),
                  const SizedBox(width: 12),
                  Text(_languageName(l)),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    (Settings.load(
      widget.info.filesDir,
    )..language = picked).save(widget.info.filesDir);
    appLanguage.value = picked;
  }

  Future<void> _openModels() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ModelsScreen(info: widget.info)),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final info = widget.info;
    Widget heading(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 4),
      child: Semantics(
        header: true,
        child: Text(
          s,
          style: t.titleSmall?.copyWith(
            color: Palette.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(tr('Ajustes', 'Settings', '설정'))),
      body: ListView(
        children: [
          heading(tr('Apariencia', 'Appearance', '화면')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: ValueListenableBuilder<AppThemeMode>(
              valueListenable: appThemeMode,
              builder: (context, mode, _) => SegmentedButton<AppThemeMode>(
                showSelectedIcon: false,
                segments: [
                  for (final m in AppThemeMode.values)
                    ButtonSegment(value: m, label: Text(m.label)),
                ],
                selected: {mode},
                onSelectionChanged: (v) {
                  appThemeMode.value = v.first;
                  (Settings.load(
                    widget.info.filesDir,
                  )..theme = v.first).save(widget.info.filesDir);
                },
              ),
            ),
          ),
          heading(tr('Idioma', 'Language', '언어')),
          ValueListenableBuilder<AppLanguage>(
            valueListenable: appLanguage,
            builder: (context, language, _) => ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: Text(_languageName(language)),
              subtitle: language == AppLanguage.auto
                  ? Text(
                      tr(
                        'Sigue al idioma del teléfono',
                        'Follows the language of the phone',
                        '휴대폰 언어를 따라가요',
                      ),
                      style: TextStyle(color: Palette.muted),
                    )
                  : null,
              trailing: Icon(Icons.chevron_right, color: Palette.muted),
              onTap: () => _pickLanguage(language),
            ),
          ),
          heading(tr('Modelos', 'Models', '모델')),
          ListTile(
            title: Text(tr('Modelos de la app', 'App models', '앱 모델')),
            subtitle: Text(
              tr(
                '${kModels.where((m) => File('${widget.info.filesDir}/models/${m.file}').existsSync()).length}'
                    ' de ${kModels.length} instalados · descargar o quitar',
                '${kModels.where((m) => File('${widget.info.filesDir}/models/${m.file}').existsSync()).length} of ${kModels.length} installed · download or remove',
                '${kModels.where((m) => File('${widget.info.filesDir}/models/${m.file}').existsSync()).length} / ${kModels.length}개 설치됨 · 다운로드 또는 삭제',
              ),
              style: TextStyle(color: Palette.muted),
            ),
            trailing: Icon(Icons.chevron_right, color: Palette.muted),
            onTap: _openModels,
          ),
          heading(tr('Acerca de', 'About', '정보')),
          ListTile(
            title: Text(
              tr(
                'LogosWorship · pistas de acompañamiento (MR) y multipista en vivo',
                'LogosWorship · worship backing tracks (MR) and live multitrack',
                '로고스 워십 · 예배 반주(MR)와 멀티트랙 라이브 플레이어',
              ),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              tr(
                'GPL-3.0 · basado en arielwanted/stemo',
                'GPL-3.0 · based on arielwanted/stemo',
                'GPL-3.0 · 원작 arielwanted/stemo 기반',
              ),
              style: TextStyle(color: Palette.muted),
            ),
          ),
          ListTile(
            title: Text(
              tr(
                'Todo se procesa en el teléfono',
                'Everything runs on your phone',
                '모든 처리는 휴대폰 안에서',
              ),
            ),
            subtitle: Text(
              tr(
                'Ninguna canción sale del dispositivo. Internet solo sirve para descargar los modelos. Sin cuentas ni pagos.',
                'No song ever leaves the device. Internet is only used to download the models. No accounts, no payments.',
                '어떤 곡도 기기 밖으로 나가지 않아요. 인터넷은 모델 다운로드에만 써요. 계정도 결제도 없어요.',
              ),
              style: TextStyle(color: Palette.muted),
            ),
          ),
          ListTile(
            title: Text(tr('Este teléfono', 'This phone', '이 휴대폰')),
            subtitle: Text(
              tr(
                '${info.cores} núcleos · ${_gb(info.totalRamMb)} de RAM',
                '${info.cores} cores · ${_gb(info.totalRamMb)} of RAM',
                '코어 ${info.cores}개 · RAM ${_gb(info.totalRamMb)}',
              ),
              style: TextStyle(
                color: Palette.muted,
                fontFeatures: Palette.tabular,
              ),
            ),
          ),
          ListTile(
            title: Text(tr('Licencias', 'Licenses', '라이선스')),
            subtitle: Text(
              tr(
                'App libre GPL-3.0 · HTDemucs, ONNX Runtime, Beat This!, '
                    'whisper.cpp y Whisper (MIT) · SoundTouch (LGPL-2.1) · '
                    'Chordino (GPL-2.0+)',
                'Free software, GPL-3.0 · HTDemucs, ONNX Runtime, Beat This!, whisper.cpp and Whisper (MIT) · SoundTouch (LGPL-2.1) · Chordino (GPL-2.0+)',
                '자유 소프트웨어 GPL-3.0 · HTDemucs, ONNX Runtime, Beat This!, whisper.cpp 및 Whisper (MIT) · SoundTouch (LGPL-2.1) · Chordino (GPL-2.0+)',
              ),
              style: TextStyle(color: Palette.muted),
            ),
            trailing: Icon(Icons.chevron_right, color: Palette.muted),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'LogosWorship',
              applicationLegalese: 'GPL-3.0',
            ),
          ),
          if (kDonations && kDonateUrl.isNotEmpty)
            ListTile(
              title: Text(
                tr('Apoyar el proyecto', 'Support the project', '프로젝트 후원'),
              ),
              subtitle: Text(
                tr(
                  'LogosWorship es gratis y libre. Si te sirve, puedes ayudar a mantenerla.',
                  'LogosWorship is free and open source. If it\'s useful to you, you can help keep it going.',
                  '로고스 워십은 무료 자유 소프트웨어예요. 도움이 됐다면 유지에 함께해 주세요.',
                ),
                style: TextStyle(color: Palette.muted),
              ),
              trailing: Icon(Icons.open_in_new, color: Palette.muted),
              onTap: () =>
                  const MethodChannel('open_stems/platform')
                      .invokeMethod<void>('openUrl', {'url': kDonateUrl}),
            ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}
