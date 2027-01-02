import 'dart:isolate';
import 'dart:convert';

import 'i18n.dart';

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';

import 'engine/background_service.dart';
import 'engine/double_back_exit.dart';
import 'engine/song_import.dart';
import 'engine/separation_job.dart';
import 'engine/stem_player.dart';
import 'engine/track_kind.dart';
import 'engine/song_pair.dart';
import 'licenses.dart';
import 'mixer_screen.dart';
import 'models_screen.dart';
import 'settings_screen.dart';
import 'ui/palette.dart';
import 'ui/track_kind_badge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Sin servicio externo (privacidad): los errores solo se registran en local.
  FlutterError.onError = (d) {
    FlutterError.dumpErrorToConsole(d);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Error no capturado: $error\n$stack');
    return true;
  };
  ErrorWidget.builder = (d) => Material(
    color: Color(0xFF14141A),
    child: Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          tr(
            'Algo ha fallado en esta pantalla. Vuelve atrás e inténtalo de nuevo.',
            'Something went wrong on this screen. Go back and try again.',
            '이 화면에 문제가 생겼어요. 뒤로 가서 다시 시도해 주세요.',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white70),
        ),
      ),
    ),
  );
  registerNativeLicenses();
  try {
    final raw = await const MethodChannel('open_stems/platform')
        .invokeMapMethod<String, Object?>('info');
    final settings = Settings.load(raw!['filesDir']! as String);
    appThemeMode.value = settings.theme;
    appLanguage.value = settings.language;
  } on Object {
    // Sin ajustes legibles: modo oscuro, como siempre.
  }
  applyLanguage(appLanguage.value);
  runApp(const OpenStemsApp());
}

/// Modo de aspecto elegido (se guarda en ajustes.json).
final appThemeMode = ValueNotifier<AppThemeMode>(AppThemeMode.dark);

/// Idioma elegido (se guarda en ajustes.json).
final appLanguage = ValueNotifier<AppLanguage>(AppLanguage.auto);

/// Nombre de carpeta para una canción. Nunca vacío ni solo puntos: «stems/..»
/// sería la carpeta de datos entera y al limpiar se borraría todo.
String songFolderName(String base) {
  final safe = base.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
  return RegExp(r'^[.\s]*$').hasMatch(safe) ? 'cancion' : safe;
}

/// Solo una carpeta hija directa de stems/ se puede borrar entera.
bool isSongFolder(String path, String filesDir) {
  final root = '$filesDir/stems/';
  if (!path.startsWith(root)) return false;
  final name = path.substring(root.length);
  return songFolderName(name) == name;
}

class OpenStemsApp extends StatefulWidget {
  const OpenStemsApp({super.key});

  @override
  State<OpenStemsApp> createState() => _OpenStemsAppState();
}

class _OpenStemsAppState extends State<OpenStemsApp>
    with WidgetsBindingObserver {
  bool _systemLight() =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
      Brightness.light;

  bool _wantLight() => switch (appThemeMode.value) {
    AppThemeMode.dark => false,
    AppThemeMode.light => true,
    AppThemeMode.system => _systemLight(),
  };

  @override
  void initState() {
    super.initState();
    Palette.light = _wantLight();
    WidgetsBinding.instance.addObserver(this);
    appThemeMode.addListener(_apply);
    appLanguage.addListener(_apply);
  }

  @override
  void dispose() {
    appThemeMode.removeListener(_apply);
    appLanguage.removeListener(_apply);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() => _apply();

  @override
  void didChangeLocales(List<Locale>? locales) => _apply();

  /// Cambia la paleta o el idioma y repinta TODO el árbol sin perder estado: hay widgets `const` y
  /// CustomPainters que leen `Palette` y no se reconstruirían solos.
  void _apply() {
    final light = _wantLight();
    final lang = resolveLanguage(appLanguage.value);
    final es = lang == AppLanguage.es;
    final ko = lang == AppLanguage.ko;
    if ((light == Palette.light && es == spanish && ko == korean) || !mounted) {
      return;
    }
    Palette.light = light;
    spanish = es;
    korean = ko;
    setState(() {});
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
    void paint(RenderObject r) {
      r.markNeedsPaint();
      r.visitChildren(paint);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final root = WidgetsBinding.instance.rootElement?.renderObject;
      if (root != null) paint(root);
    });
  }

  @override
  Widget build(BuildContext context) {
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Palette.light
            ? Brightness.dark
            : Brightness.light,
        systemNavigationBarColor: Palette.bg,
        systemNavigationBarIconBrightness: Palette.light
            ? Brightness.dark
            : Brightness.light,
      ),
    );
    return MaterialApp(
      title: 'LogosWorship',
      theme: Palette.theme(),
      locale: Locale(
        korean
            ? 'ko'
            : spanish
            ? 'es'
            : 'en',
      ),
      supportedLocales: const [Locale('es'), Locale('en'), Locale('ko')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const LibraryScreen(),
    );
  }
}

/// Modelos que busca la app en `filesDir/models/` (de momento se copian con adb).
/// Completo: 4 pistas y luego, con el modelo de 6, guitarra y piano sacados de «Otros»
/// (medido en el Xiaomi: la 2.ª pasada tarda casi lo mismo que la 1.ª).
/// (Ya no hay «Máxima»: a ciegas no se distinguía de Normal; un ajustes.json viejo pasa a Normal.)
enum Quality {
  // En pantalla, de la más rápida a la más completa.
  fast('htdemucs_int8_matmul.ort'),
  normal('htdemucs_fp16w.ort'),
  complete('htdemucs_fp16w.ort', refineFile: 'htdemucs_6s_fp16w.ort');

  const Quality(this.file, {this.refineFile});
  final String file;

  /// Modelo de la 2.ª pasada (6 pistas), o null.
  final String? refineFile;

  List<String> get files => [file, ?refineFile];

  String get label => switch (this) {
    fast => tr('Rápida', 'Fast', '빠름'),
    normal => tr('Normal', 'Normal', '보통'),
    complete => tr('Completo', 'Full', '전체'),
  };
  String get hint => switch (this) {
    fast => tr(
      'Un poco más rápida, casi igual',
      'A bit faster, almost the same',
      '조금 더 빠르고, 품질은 거의 같아요',
    ),
    normal => tr(
      'Voz, batería, bajo y otros',
      'Vocals, drums, bass and other',
      '보컬, 드럼, 베이스, 그 외 악기',
    ),
    complete => tr(
      'También guitarra y piano · tarda casi el doble',
      'Guitar and piano too · takes almost twice as long',
      '기타와 피아노까지 · 시간이 거의 두 배',
    ),
  };
}

/// Lo que la app sabe del teléfono y de los modelos instalados.
class DeviceInfo {
  DeviceInfo({
    required this.filesDir,
    required this.cores,
    required this.totalRamMb,
  });
  final String filesDir;
  final int cores, totalRamMb;

  Set<Quality> get available => {
    for (final q in Quality.values)
      if (q.files.every((f) => File('$filesDir/models/$f').existsSync())) q,
  };

  /// 2 sesiones en paralelo (4 hilos cada una) ganan un 15–26 % en el 8 Elite,
  /// pero cada una ocupa ~650 MB: solo con 6 GB de RAM o más y 8 núcleos.
  int get workers => cores >= 8 && totalRamMb >= 5500 ? 2 : 1;

  int get threads => workers == 2
      ? math.min(4, cores ~/ 2)
      : math.max(2, math.min(6, cores - 2)); // medido: más de 6 no ayuda

  /// Hilos para un análisis suelto (pulsos): una sola sesión.
  int get analysisThreads => math.max(2, math.min(6, cores - 2));
}

/// Canción ya separada: carpeta con las 4 pistas (y, con Completo, guitarra y piano).
class Song {
  Song(this.dir) : name = dir.path.split('/').last;
  final Directory dir;
  final String name;

  /// Tipo MR/AR: el guardado en song.json o, si no hay, la sugerencia del nombre
  /// (y de si la voz está silenciada en la mezcla guardada).
  late final TrackKind _savedKind = TrackKindStore.load(
    dir.path,
    name: name,
    vocalsMuted: TrackKindStore.vocalsMutedInMix(dir.path),
  );
  TrackKind? _kindOverride;

  /// Tipo actual (incluye un cambio hecho en esta pantalla).
  TrackKind get kind => _kindOverride ?? _savedKind;

  /// AR/MR 짝(song.json의 pair id). 짝이 없으면 null.
  late final String? pairId = SongPairStore.pairIdOf(dir.path);

  /// 짝으로 연결된 다른 곡의 이름 (목록을 훑은 뒤 [_scanSongs]가 채운다).
  String? pairedWith;

  bool setKind(TrackKind kind) {
    final ok = TrackKindStore.save(dir.path, kind);
    if (ok) _kindOverride = kind;
    return ok;
  }

  /// Cuándo se separó: la fecha de drums.wav, que no cambia al abrir la canción. (La de la
  /// carpeta sí cambia cada vez que se guarda acordes, pulsos o letra, y reordenaba la lista.)
  late final DateTime modified = _separatedAt();

  DateTime _separatedAt() {
    try {
      final first = isMultitrack ? Stem.trackName(0) : 'drums';
      return File('${dir.path}/$first.wav').statSync().modified;
    } on FileSystemException {
      return dir.statSync().modified;
    }
  }

  /// Secuencia importada (track01, track02…), no separada por la app.
  bool get isMultitrack =>
      File('${dir.path}/${Stem.trackName(0)}.wav').existsSync();

  /// Ya tiene guitarra y piano (Completo).
  bool get hasSixStems =>
      ['guitar', 'piano'].every((s) => File('${dir.path}/$s.wav').existsSync());

  /// Duración a partir del tamaño del WAV (PCM16 estéreo a 44,1 kHz, cabecera de 44 bytes).
  Duration? get duration {
    var bytes = 0; // la pista más larga
    for (var i = 0; i < maxTracks; i++) {
      final f = File(
        '${dir.path}/${isMultitrack ? Stem.trackName(i) : 'vocals'}.wav',
      );
      if (!f.existsSync()) break;
      bytes = math.max(bytes, f.lengthSync());
      if (!isMultitrack) break;
    }
    if (bytes == 0) return null;
    final frames = (bytes - 44) ~/ 4;
    return Duration(milliseconds: frames * 1000 ~/ StemPlayer.sampleRate);
  }
}

const _stemFiles = ['vocals', 'drums', 'bass', 'other'];

Future<void> _convert(String src, String dst) =>
    Isolate.run(() => toStemWav(src, dst));

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, @visibleForTesting this.debugBusy = false});

  /// Solo para pruebas de widgets: simula que hay un trabajo en curso (sin motor nativo).
  final bool debugBusy;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  static const _platform = MethodChannel('open_stems/platform');

  DeviceInfo? _info;
  Set<Quality> _available = {};
  Quality _quality = Quality.normal;
  List<Song> _songs = [];
  String _query = '';

  String? _songName;
  String? _outDir;
  SeparationJob? _job;
  Quality _jobQuality =
      Quality.normal; // la del trabajo en curso (para su tarjeta)
  JobState? _state;
  final _clock = Stopwatch();

  // Notificación de progreso (servicio en primer plano) y salida con dos «atrás».
  final _bg = BackgroundJobController();
  final _backExit = DoubleBackExit();

  bool get _running => _state?.running ?? false;

  bool get _busy => widget.debugBusy || _running || _importing;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  @override
  void dispose() {
    _backExit.reset();
    _job?.dispose();
    _bg.dispose();
    super.dispose();
  }

  File get _marker => File('${_info!.filesDir}/separando.txt');

  /// Si la app murió en mitad de una separación (p. ej. el sistema la cerró por falta de
  /// memoria), queda la marca: se limpian los restos y se explica qué probar.
  void _checkInterrupted() {
    try {
      final m = _marker;
      if (!m.existsSync()) return;
      final parts = m.readAsStringSync().split('\n');
      m.deleteSync();
      if (parts.length < 2) return;
      final dir = Directory(parts[1]);
      if (parts[0] == 'refinar') {
        // Restos de la 2.ª pasada; la canción sigue con sus 4 pistas.
        for (final f in ['guitar', 'piano', 'other.tmp']) {
          final file = File('${dir.path}/$f.wav');
          if (file.existsSync()) file.deleteSync();
        }
      } else if (dir.existsSync() &&
          isSongFolder(dir.path, _info!.filesDir) &&
          !_stemFiles.every((s) => File('${dir.path}/$s.wav').existsSync())) {
        dir.deleteSync(recursive: true); // separación a medias: no sirve
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(
              tr(
                'La última separación no terminó',
                'The last separation didn\'t finish',
                '지난 트랙 분리가 끝나지 않았어요',
              ),
            ),
            content: Text(
              tr(
                'La app se cerró mientras separaba, quizá por falta de memoria. '
                    'Prueba con una canción más corta, la calidad «Rápida» o cierra '
                    'otras apps antes de empezar.',
                'The app closed while separating, maybe because it ran out of memory. Try a shorter song, the “Fast” quality, or close other apps before starting.',
                '트랙을 나누다가 앱이 꺼졌어요. 메모리가 부족했을 수 있어요. 더 짧은 곡이나 「빠름」 품질로 해 보거나, 다른 앱을 닫고 다시 시작해 보세요.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('Entendido', 'Got it', '알겠어요')),
              ),
            ],
          ),
        );
      });
    } on FileSystemException {
      // Si no se puede leer la marca, no se molesta al usuario.
    }
  }

  Future<void> _loadInfo() async {
    final raw = (await _platform.invokeMapMethod<String, Object?>('info'))!;
    final info = DeviceInfo(
      filesDir: raw['filesDir']! as String,
      cores: raw['cores']! as int,
      totalRamMb: (raw['totalRam']! as int) ~/ (1 << 20),
    );
    final available = info.available;
    var quality = Settings.load(info.filesDir).quality;
    if (!available.contains(quality) && available.isNotEmpty) {
      quality = available.contains(Quality.normal)
          ? Quality.normal
          : available.first;
    }
    setState(() {
      _info = info;
      _available = available;
      _quality = quality;
    });
    _checkInterrupted();
    _scanSongs();
  }

  /// Canciones ya separadas: carpetas de stems/ con las 4 pistas, la más reciente primero.
  void _scanSongs() {
    final root = Directory('${_info!.filesDir}/stems');
    if (!root.existsSync()) return;
    final songs = root
        .listSync()
        .whereType<Directory>()
        .where(
          (d) =>
              File('${d.path}/${Stem.trackName(0)}.wav').existsSync() ||
              _stemFiles.every((s) => File('${d.path}/$s.wav').existsSync()),
        )
        .map(Song.new)
        .toList();
    // 짝(pair id)이 같은 두 곡을 서로 표시한다(상대가 없으면 단일 곡).
    final byPair = <String, List<Song>>{};
    for (final s in songs) {
      final id = s.pairId;
      if (id != null) (byPair[id] ??= []).add(s);
    }
    for (final group in byPair.values) {
      for (final s in group) {
        final others = group
            .where((o) => o.dir.path != s.dir.path)
            .map((o) => o.name)
            .toList();
        s.pairedWith = others.isEmpty ? null : others.first;
      }
    }
    songs.sort((a, b) => b.modified.compareTo(a.modified));
    setState(() => _songs = songs);
  }

  Future<void> _openPlayer(String dir) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MixerScreen(
          title: dir.split('/').last,
          stemsDir: dir,
          modelsDir: '${_info!.filesDir}/models',
          threads: _info!.analysisThreads,
        ),
      ),
    );
    // En el mezclador se pudo cambiar el tipo MR/AR: se refresca la insignia.
    if (mounted) _scanSongs();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SettingsScreen(info: _info!)),
    );
    // Puede haber cambiado la calidad por defecto o los modelos instalados.
    _loadInfo();
  }

  Future<void> _openModels() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => ModelsScreen(info: _info!)));
    _loadInfo();
  }

  void _message(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  bool _importing = false;

  /// Confirma que los audios de una carpeta son las pistas de una sola canción.
  Future<bool> _confirmTracks(
    List<({String label, String file})> tracks,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            tr(
              '¿Abrir ${tracks.length} pistas como una canción?',
              'Open ${tracks.length} tracks as one song?',
              '${tracks.length}개 트랙을 한 곡으로 열까요?',
            ),
          ),
          content: SingleChildScrollView(
            child: Text(tracks.map((t) => t.label).join('\n')),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Cancelar', 'Cancel', '취소')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Abrir', 'Open', '열기')),
            ),
          ],
        ),
      ) ??
      false;

  /// Abre una canción que ya está separada, o una secuencia multipista: copia sus pistas a la app.
  Future<void> _openFolder() async {
    final info = _info!;
    final temp = Directory('${info.filesDir}/importando');
    var started = false;
    setState(() => _importing = true);
    try {
      final picked = await _platform.invokeMapMethod<String, Object?>(
        'pickFolder',
      );
      if (picked == null || !mounted) return;
      final files = (picked['files']! as Map).cast<String, String>();
      final folder = picked['name']! as String;
      final songs = songsInFolder(folder, files.keys);
      final tracks = tracksInFolder(files.keys);
      var multi = songs.isEmpty;
      if (multi && (tracks.length < 2 || tracks.length > maxTracks)) {
        _message(
          tr(
            'Elige una carpeta con las pistas de una sola canción (de 2 a $maxTracks audios)',
            'Pick a folder with the tracks of a single song (2 to $maxTracks audio files)',
            '한 곡의 트랙만 들어 있는 폴더를 고르세요 (2~$maxTracks개 오디오 파일)',
          ),
        );
        return;
      }
      // Una canción separada con audios de más (clic, guía…): decide el usuario.
      if (songs.length == 1 &&
          tracks.length > songs.values.first.length &&
          tracks.length <= maxTracks) {
        final all = await showDialog<bool>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(
              tr('¿Qué pistas abro?', 'Which tracks?', '어떤 트랙을 열까요?'),
            ),
            children: [
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  tr(
                    'Las ${songs.values.first.length} separadas',
                    'The ${songs.values.first.length} stems',
                    '나눈 트랙 ${songs.values.first.length}개',
                  ),
                ),
              ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  tr(
                    'Los ${tracks.length} audios de la carpeta',
                    'All ${tracks.length} audio files',
                    '폴더의 오디오 ${tracks.length}개',
                  ),
                ),
              ),
            ],
          ),
        );
        if (all == null || !mounted) return;
        multi = all;
      } else if (multi && !await _confirmTracks(tracks)) {
        return;
      }
      if (!mounted) return;
      final title = multi
          ? folder
          : songs.length == 1
          ? songs.keys.first
          : await showDialog<String>(
              context: context,
              builder: (context) => SimpleDialog(
                title: Text(tr('¿Qué canción?', 'Which song?', '어떤 곡을 열까요?')),
                children: [
                  for (final t in songs.keys)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, t),
                      child: Text(t),
                    ),
                ],
              ),
            );
      if (title == null || !mounted) return;
      if (temp.existsSync()) temp.deleteSync(recursive: true);
      temp.createSync(recursive: true);
      final wanted = <String, String>{
        if (multi)
          for (var i = 0; i < tracks.length; i++)
            Stem.trackName(i): tracks[i].file
        else
          for (final e in songs[title]!.entries) e.key.name: e.value,
      };
      // Los datos solo valen si la carpeta es de una única canción. Se copian antes de
      // preguntar el tipo MR/AR: así la sugerencia puede mirar si la voz está silenciada.
      if (multi || songs.length == 1) {
        for (final f
            in multi ? const {'mix.json', 'sections.json'} : songDataFiles) {
          if (!files.containsKey(f)) continue;
          await _platform.invokeMethod<void>('copyFromUri', {
            'uri': files[f],
            'path': '${temp.path}/$f',
          });
        }
      }
      if (!mounted) return;
      // El usuario elige MR o AR (con la sugerencia ya marcada) antes de empezar.
      final guess = guessTrackKind(
        title,
        vocalsMuted: TrackKindStore.vocalsMutedInMix(temp.path),
      );
      final kind = await showTrackKindSheet(
        context,
        name: title,
        initial: guess.kind == TrackKind.ar ? TrackKind.ar : TrackKind.mr,
        guess: guess,
        confirmLabel: tr('Abrir esta canción', 'Open this song', '이 곡 열기'),
      );
      if (kind == null || !mounted) return;
      started = true;
      await _bg.startTask(
        title: title,
        text: tr(
          'Preparando las pistas… 0 de ${wanted.length}',
          'Preparing the tracks… 0 of ${wanted.length}',
          '트랙 준비 중… 0/${wanted.length}',
        ),
        percent: 0,
      );
      var done = 0;
      for (final e in wanted.entries) {
        _message(
          tr(
            'Preparando las pistas… ${done + 1} de ${wanted.length}',
            'Preparing the tracks… ${done + 1} of ${wanted.length}',
            '트랙 준비 중… ${done + 1}/${wanted.length}',
          ),
        );
        final free = await _platform.invokeMethod<int>('freeSpace') ?? 0;
        if (free < 300 * 1000 * 1000) {
          throw StateError(
            tr(
              'No queda espacio en el teléfono',
              'The phone is out of space',
              '휴대폰에 남은 공간이 없어요',
            ),
          );
        }
        final source = '${temp.path}/origen.${e.value.split('.').last}';
        await _platform.invokeMethod<void>('copyFromUri', {
          'uri': files[e.value],
          'path': source,
        });
        await _convert(source, '${temp.path}/${e.key}.wav');
        done++;
        _bg.updateTask(
          text: tr(
            'Preparando las pistas… $done de ${wanted.length}',
            'Preparing the tracks… $done of ${wanted.length}',
            '트랙 준비 중… $done/${wanted.length}',
          ),
          percent: done * 100 ~/ wanted.length,
        );
      }
      if (multi) {
        File('${temp.path}/tracks.json')
            .writeAsStringSync(jsonEncode([for (final t in tracks) t.label]));
      }
      // El tipo elegido manda sobre cualquier song.json que trajera la carpeta.
      TrackKindStore.save(temp.path, kind);
      StemPlayer.open(temp.path).dispose(); // formato que no vale: StateError
      final root = '${info.filesDir}/stems';
      Directory(root).createSync(recursive: true);
      final base = songFolderName(title);
      var dir = '$root/$base';
      for (var n = 2; Directory(dir).existsSync(); n++) {
        dir = '$root/$base ($n)';
      }
      temp.renameSync(dir);
      _bg.finishTask(
        text: tr(
          'Lista · ${wanted.length} pistas',
          'Ready · ${wanted.length} tracks',
          '완료 · 트랙 ${wanted.length}개',
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      _scanSongs();
      _openPlayer(dir);
    } on PlatformException catch (e) {
      if (started) _bg.failTask(text: _openError(e.message));
      if (mounted) _message(_openError(e.message));
    } on FileSystemException catch (e) {
      if (started) _bg.failTask(text: _openError(e.message));
      if (mounted) _message(_openError(e.message));
    } on StateError catch (e) {
      if (started) _bg.failTask(text: _openError(e.message));
      if (mounted) _message(_openError(e.message));
    } finally {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
      if (mounted) setState(() => _importing = false);
    }
  }

  String _openError(String? why) => tr(
    'No se pudo abrir la canción: $why',
    'Couldn\'t open the song: $why',
    '곡을 열지 못했어요: $why',
  );

  Future<void> _separateSheet() async {
    final picked = await showModalBottomSheet<Quality>(
      context: context,
      isScrollControlled: true,
      builder: (context) =>
          _SeparateSheet(available: _available, initial: _quality),
    );
    if (picked == null || !mounted) return;
    // La última calidad elegida queda como la de siempre.
    (Settings.load(_info!.filesDir)..quality = picked).save(_info!.filesDir);
    setState(() => _quality = picked);
    await _pickAndSeparate();
  }

  /// Avisa si queda poco espacio: una canción de 10 min ocupa ~450 MB (~650 MB con guitarra
  /// y piano). Devuelve false si el usuario prefiere no seguir.
  Future<bool> _enoughSpace() async {
    final int? free;
    try {
      free = await _platform.invokeMethod<int>('freeSpace');
    } on PlatformException {
      return true;
    }
    if (free == null || free > 1000 * (1 << 20) || !mounted) return true;
    final left = free ~/ (1 << 20);
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          tr('Queda poco espacio', 'Running low on space', '공간이 얼마 남지 않았어요'),
        ),
        content: Text(
          tr(
            'Quedan $left MB libres. Una canción de 10 min ocupa '
                'unos 450 MB (650 MB con guitarra y piano) y la separación puede '
                'fallar a medias.',
            '$left MB free. A 10-minute song takes about 450 MB (650 MB with guitar and piano) and the separation may fail halfway.',
            '남은 공간이 $left MB예요. 10분 곡은 약 450 MB(기타·피아노 포함 650 MB)를 쓰고, 트랙을 나누다가 중간에 실패할 수 있어요.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar', 'Cancel', '취소')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Seguir', 'Continue', '계속')),
          ),
        ],
      ),
    );
    return go ?? false;
  }

  /// En teléfonos con poca RAM avisa antes de separar. Devuelve false si se cancela.
  Future<bool> _enoughRam() async {
    final mb = _info!.totalRamMb;
    if (mb >= 5000 || !mounted) return true;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          tr('Teléfono con poca memoria', 'Low-memory phone', '메모리가 부족한 휴대폰'),
        ),
        content: Text(
          tr(
            'Tiene ${(mb / 1024).toStringAsFixed(1).replaceAll('.', tr(',', '.', '.'))} GB de '
                'RAM. La separación puede tardar mucho o cerrarse a medias: mejor '
                'con canciones de 10 min o menos y sin otras apps abiertas.',
            'It has ${(mb / 1024).toStringAsFixed(1).replaceAll('.', tr(',', '.', '.'))} GB of RAM. Separation may take very long or close halfway: better use songs of 10 min or less, with no other apps open.',
            'RAM이 ${(mb / 1024).toStringAsFixed(1).replaceAll('.', tr(',', '.', '.'))} GB뿐이에요. 트랙을 나누는 데 오래 걸리거나 중간에 꺼질 수 있어요. 10분 이하 곡으로, 다른 앱은 닫고 쓰는 게 좋아요.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar', 'Cancel', '취소')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Seguir', 'Continue', '계속')),
          ),
        ],
      ),
    );
    return go ?? false;
  }

  Future<void> _pickAndSeparate() async {
    final info = _info!;
    if (!await _enoughRam()) return;
    if (!await _enoughSpace()) return;
    final Map<String, Object?>? picked;
    try {
      picked = await _platform.invokeMapMethod<String, Object?>('pickAudio');
    } on PlatformException catch (e) {
      _message(
        e.message ??
            tr(
              'No se pudo abrir el archivo',
              'Couldn\'t open the file',
              '파일을 열지 못했어요',
            ),
      );
      return;
    }
    if (picked == null) return;
    final name = picked['name']! as String;
    final base = name.contains('.')
        ? name.substring(0, name.lastIndexOf('.'))
        : name;
    if (!mounted) return;
    // El archivo lo trae el usuario: con el nombre se sugiere MR o AR y él lo confirma
    // (o lo cambia) en un toque antes de empezar.
    final guess = guessTrackKind(base);
    final kind = await showTrackKindSheet(
      context,
      name: name,
      initial: guess.kind == TrackKind.ar ? TrackKind.ar : TrackKind.mr,
      guess: guess,
      confirmLabel: tr(
        'Separar esta canción',
        'Separate this song',
        '이 파일로 반주 만들기',
      ),
    );
    if (kind == null || !mounted) return;
    final outDir = '${info.filesDir}/stems/${songFolderName(base)}';
    Directory(outDir).createSync(recursive: true);
    // Si se corta a medias, al volver a empezar se sobrescribe con la nueva elección.
    TrackKindStore.save(outDir, kind);

    _job?.dispose();
    final job = SeparationJob.start(
      modelPath: '${info.filesDir}/models/${_quality.file}',
      refineModelPath: _quality.refineFile == null
          ? null
          : '${info.filesDir}/models/${_quality.refineFile}',
      audioPath: picked['path']! as String,
      outDir: outDir,
      threads: info.threads,
      workers: info.workers,
    );
    _watchJob(job, base, outDir, _quality);
  }

  void _watchJob(SeparationJob job, String name, String outDir, Quality q) {
    _clock
      ..reset()
      ..start();
    try {
      _marker.writeAsStringSync(
        '${job.state.refineOnly ? 'refinar' : 'separar'}\n$outDir',
      );
    } on FileSystemException {
      // Sin marca solo se pierde el aviso de «se cerró»; la separación sigue.
    }
    setState(() {
      _songName = name;
      _outDir = outDir;
      _job = job;
      _jobQuality = q;
      _state = job.state;
    });
    // Notificación de progreso (servicio en primer plano): sigue con la pantalla
    // apagada o en otra app, y trae botón «Cancelar».
    _bg.trackSeparation(
      states: job.states,
      initial: job.state,
      song: name,
      onCancel: () => job.cancel(),
    );
    job.states.listen((s) {
      if (!s.running) {
        _clock.stop();
        try {
          if (_marker.existsSync()) _marker.deleteSync();
        } on FileSystemException {
          // Una marca vieja solo daría un aviso de más.
        }
      }
      if (mounted) setState(() => _state = s);
      if (mounted && s.phase == JobPhase.done) _scanSongs();
    });
  }

  /// «Pasar a Completo»: guitarra y piano para una canción que ya tiene 4 pistas.
  Future<void> _makeComplete(Song song) async {
    final info = _info!;
    if (!await _enoughRam() || !mounted || _running) return;
    _job?.dispose();
    final job = SeparationJob.refine(
      refineModelPath: '${info.filesDir}/models/${Quality.complete.refineFile}',
      outDir: song.dir.path,
      threads: info.threads,
      workers: info.workers,
    );
    _watchJob(job, song.name, song.dir.path, Quality.complete);
  }

  Future<void> _songActions(Song song) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                song.name,
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.visible,
              ),
            ),
            if (!song.isMultitrack &&
                !song.hasSixStems &&
                _available.contains(Quality.complete))
              ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: Text(
                  tr('Pasar a Completo', 'Upgrade to Full', '전체 트랙으로 나누기'),
                ),
                subtitle: Text(
                  _running
                      ? tr(
                          'Espera a que acabe la separación en curso',
                          'Wait for the current separation to finish',
                          '진행 중인 트랙 분리가 끝날 때까지 기다려 주세요',
                        )
                      : tr(
                          'Saca guitarra y piano de «Otros» · 6 pistas',
                          'Pulls guitar and piano out of “Other” · 6 stems',
                          '「그 외 악기」에서 기타·피아노 분리 · 6트랙',
                        ),
                ),
                enabled: !_running,
                onTap: () => Navigator.pop(context, 'complete'),
              ),
            ListTile(
              key: const ValueKey('song-kind-action'),
              leading: TrackKindBadge(kind: song.kind),
              title: Text(tr('Tipo de pista', 'Track type', '유형 바꾸기 (MR/AR)')),
              subtitle: Text(song.kind.label),
              onTap: () => Navigator.pop(context, 'kind'),
            ),
            ListTile(
              key: const ValueKey('song-pair-action'),
              leading: Icon(
                song.pairedWith != null
                    ? Icons.link_rounded
                    : Icons.link_off_rounded,
              ),
              title: Text(
                tr(
                  'Emparejar AR/MR (versión pareja)',
                  'Pair AR/MR (paired version)',
                  '짝 버전 연결 (AR/MR)',
                ),
              ),
              subtitle: Text(
                song.pairedWith != null
                    ? tr(
                        'Con «${song.pairedWith}» · cambiar o quitar',
                        'With “${song.pairedWith}” · change or unlink',
                        '「${song.pairedWith}」과(와) 연결됨 · 바꾸기·해제',
                      )
                    : tr(
                        'Junta la original (AR) y el acompañamiento (MR) de esta canción',
                        'Join this song’s original (AR) and backing (MR)',
                        '원곡(AR)과 반주(MR)를 한 곡처럼 묶어요',
                      ),
              ),
              onTap: () => Navigator.pop(context, 'pair'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: Palette.danger),
              title: Text(
                tr('Borrar canción', 'Delete song', '반주 삭제'),
                style: TextStyle(color: Palette.danger),
              ),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'delete') await _confirmDelete(song);
    if (action == 'complete' && !_running) await _makeComplete(song);
    if (action == 'kind') await _changeKind(song);
    if (action == 'pair') await _linkPairSheet(song);
  }

  /// «짝 버전 연결 (AR/MR)»: 다른 곡을 골라 AR/MR 짝으로 묶거나, 이미 묶였으면 푼다.
  Future<void> _linkPairSheet(Song song) async {
    final paired = song.pairedWith != null;
    final candidates = _songs
        .where((s) => s.dir.path != song.dir.path && s.name != song.pairedWith)
        .toList();
    final choice = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final t = Theme.of(context).textTheme;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                  child: Text(
                    tr(
                      'Emparejar ${song.name}',
                      'Pair ${song.name}',
                      '「${song.name}」 짝 연결',
                    ),
                    style: t.titleMedium,
                    maxLines: 2,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    paired
                        ? tr(
                            'Ya emparejada con «${song.pairedWith}». Elige otra o quítala.',
                            'Already paired with “${song.pairedWith}”. Pick another or unlink.',
                            '「${song.pairedWith}」과(와) 연결돼 있어요. 다른 곡을 고르거나 해제하세요.',
                          )
                        : tr(
                            'Elige la otra versión (original AR o acompañamiento MR).',
                            'Pick the other version (original AR or backing MR).',
                            '다른 버전(원곡 AR 또는 반주 MR)을 골라 주세요.',
                          ),
                    style: t.bodySmall?.copyWith(color: Palette.muted),
                  ),
                ),
                if (paired)
                  ListTile(
                    key: const ValueKey('pair-unlink'),
                    leading: Icon(
                      Icons.link_off_rounded,
                      color: Palette.danger,
                    ),
                    title: Text(
                      tr('Quitar la pareja', 'Unlink', '짝 연결 해제'),
                      style: TextStyle(color: Palette.danger),
                    ),
                    onTap: () => Navigator.pop(context, 'unlink'),
                  ),
                if (candidates.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                    child: Text(
                      tr(
                        'No hay otra canción para emparejar.',
                        'There is no other song to pair with.',
                        '연결할 다른 곡이 없어요.',
                      ),
                      style: TextStyle(color: Palette.muted),
                    ),
                  ),
                for (final other in candidates)
                  ListTile(
                    key: ValueKey('pair-pick-${other.name}'),
                    leading: TrackKindBadge(kind: other.kind),
                    title: Text(
                      other.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(context, other),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    final root = '${_info!.filesDir}/stems';
    if (choice is Song) {
      if (!SongPairStore.link(song.dir.path, choice.dir.path)) {
        _message(
          tr(
            'No se pudo emparejar las canciones',
            'Couldn\'t pair the songs',
            '짝으로 연결하지 못했어요',
          ),
        );
        return;
      }
      // 짝은 AR과 MR: 두 곡이 같은 유형이거나 모르면 서로 반대로 맞춘다.
      var ka = song.kind;
      if (ka == TrackKind.unknown) ka = guessTrackKind(song.name).kind;
      if (ka == TrackKind.unknown) ka = TrackKind.mr;
      var kb = choice.kind;
      if (kb == TrackKind.unknown) kb = guessTrackKind(choice.name).kind;
      if (kb == TrackKind.unknown || kb == ka) {
        kb = ka == TrackKind.ar ? TrackKind.mr : TrackKind.ar;
      }
      song.setKind(ka);
      choice.setKind(kb);
      _scanSongs();
      _message(
        tr(
          'Emparejadas: ${song.name} y ${choice.name}',
          'Paired: ${song.name} and ${choice.name}',
          '짝으로 연결했어요: ${song.name} ↔ ${choice.name}',
        ),
      );
      return;
    }
    if (choice == 'unlink') {
      final ok = SongPairStore.unlink(song.dir.path, stemsRoot: root);
      _scanSongs();
      _message(
        ok
            ? tr('Pareja quitada', 'Unlinked', '짝 연결을 해제했어요')
            : tr(
                'No se pudo quitar la pareja',
                'Couldn\'t unlink',
                '짝 연결을 해제하지 못했어요',
              ),
      );
    }
  }

  /// Cambia el tipo MR/AR de una canción ya guardada y lo deja en song.json.
  Future<void> _changeKind(Song song) async {
    final guess = guessTrackKind(
      song.name,
      vocalsMuted: TrackKindStore.vocalsMutedInMix(song.dir.path),
    );
    final kind = await showTrackKindSheet(
      context,
      name: song.name,
      initial: song.kind == TrackKind.ar ? TrackKind.ar : TrackKind.mr,
      guess: guess,
      confirmLabel: tr('Guardar', 'Save', '저장'),
    );
    if (kind == null || !mounted) return;
    song.setKind(kind);
    setState(() {});
  }

  Future<void> _confirmDelete(Song song) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          tr('¿Borrar la canción?', 'Delete this song?', '이 반주를 삭제할까요?'),
        ),
        content: Text(
          tr(
            'Se borrarán las pistas de «${song.name}». El archivo original no se toca.',
            'The stems of “${song.name}” will be deleted. The original file is not touched.',
            '「${song.name}」의 트랙을 삭제해요. 원본 파일은 건드리지 않아요.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar', 'Cancel', '취소')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Palette.danger),
            child: Text(tr('Borrar', 'Delete', '삭제')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      song.dir.deleteSync(recursive: true);
    } on FileSystemException catch (e) {
      _message(
        tr(
          'No se pudo borrar: ${e.message}',
          'Couldn\'t delete: ${e.message}',
          '삭제하지 못했어요: ${e.message}',
        ),
      );
    }
    if (_outDir == song.dir.path && !_running) {
      setState(() => _state = null);
    }
    _scanSongs();
  }

  /// «Atrás» de Android en la pantalla raíz: el primer toque solo avisa; el segundo,
  /// dentro de 2 s, sale de la app ([doubleBackWindow]).
  void _handleBack() {
    final busy = _busy;
    final exit = _backExit.press(
      onArmed: () {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: doubleBackWindow,
              content: Text(
                backExitHint(busy: busy),
                key: const ValueKey('back-exit-hint'),
              ),
            ),
          );
      },
      onDisarm: () {
        if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
      },
    );
    if (exit) _exitApp();
  }

  /// Sale de la app. Si hay una separación en curso se cancela y se limpia lo que quedó
  /// a medias (lo mismo que hace [_checkInterrupted] si la app se cerró sola).
  Future<void> _exitApp() async {
    _backExit.reset();
    if (_running) {
      final job = _job;
      final dir = _outDir;
      final refineOnly = job?.state.refineOnly ?? false;
      job?.cancel();
      try {
        if (_marker.existsSync()) _marker.deleteSync();
        if (!refineOnly && dir != null) {
          final d = Directory(dir);
          if (d.existsSync() && isSongFolder(dir, _info!.filesDir)) {
            d.deleteSync(recursive: true);
          }
        }
      } on FileSystemException {
        // Sin poder limpiar ahora, la marca lo deja para la próxima vez.
        try {
          _marker.writeAsStringSync(
            '${refineOnly ? 'refinar' : 'separar'}\n$dir',
          );
        } on Object {
          // La carpeta incompleta no aparece en la lista.
        }
      }
      await _bg.dismiss();
    } else if (_importing) {
      final temp = Directory('${_info!.filesDir}/importando');
      try {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      } on FileSystemException {
        // Se limpia en la próxima importación.
      }
    }
    await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final text = Theme.of(context).textTheme;
    final canSeparate =
        info != null && _available.isNotEmpty && !_running && !_importing;
    return PopScope(
      // La raíz nunca se cierra con un solo «atrás»: hace falta dos veces en 2 s.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        floatingActionButton: canSeparate
            ? FloatingActionButton.extended(
                onPressed: _separateSheet,
                backgroundColor: Palette.text,
                foregroundColor: Palette.onFill,
                icon: const Icon(Icons.add_rounded),
                label: Text(
                  tr('Separar canción', 'Separate a song', '반주 트랙 만들기'),
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              )
            : null,
        body: SafeArea(
          child: info == null
              ? const Center(child: CircularProgressIndicator())
              : CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                      sliver: SliverToBoxAdapter(
                        child: Row(
                          children: [
                            Expanded(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  tr('Canciones', 'Songs', '반주 라이브러리'),
                                  style: text.headlineMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: tr(
                                'Abrir canción ya separada',
                                'Open a separated song',
                                '나눠 둔 트랙 폴더 열기',
                              ),
                              onPressed: _importing ? null : _openFolder,
                              icon: const Icon(Icons.folder_open_rounded),
                            ),
                            IconButton(
                              tooltip: tr('Ajustes', 'Settings', '설정'),
                              onPressed: _openSettings,
                              icon: const Icon(Icons.settings_outlined),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                    if (_available.isEmpty)
                      SliverToBoxAdapter(
                        child: _MissingModel(onDownload: _openModels),
                      ),
                    if (_state != null)
                      SliverToBoxAdapter(
                        child: _JobCard(
                          song: _songName!,
                          quality: _jobQuality,
                          state: _state!,
                          elapsed: _clock.elapsed,
                          onCancel: _running ? () => _job?.cancel() : null,
                          onOpen: () => _openPlayer(_outDir!),
                          onDismiss: () => setState(() => _state = null),
                        ),
                      ),
                    ..._sectionSlivers(text),
                    const SliverToBoxAdapter(child: SizedBox(height: 96)),
                  ],
                ),
        ),
      ),
    );
  }

  List<Widget> _sectionSlivers(TextTheme text) {
    if (_songs.isEmpty) {
      return [
        if (_available.isNotEmpty && _state == null)
          SliverToBoxAdapter(
            child: _EmptyState(
              icon: Icons.graphic_eq_rounded,
              title: tr(
                'Aún no hay canciones',
                'No songs yet',
                '아직 준비한 반주가 없어요',
              ),
              body: tr(
                'Elige un archivo (mejor de hasta 10 min; máximo 20) y se separa en voz, batería, bajo y otros, todo en el teléfono.',
                'Pick a file (ideally up to 10 min; 20 max) and it\'s split into vocals, drums, bass and other, all on your phone.',
                '음원 파일을 고르면 보컬·드럼·베이스·그 외 트랙으로 나뉘어요. 모두 휴대폰 안에서 처리돼요(10분 이내 권장, 최대 20분).',
              ),
            ),
          ),
      ];
    }
    final q = _query.trim().toLowerCase();
    final shown = q.isEmpty
        ? _songs
        : _songs.where((s) => s.name.toLowerCase().contains(q)).toList();
    return [
      if (_songs.length > 4)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          sliver: SliverToBoxAdapter(
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: tr('Buscar canción', 'Search songs', '반주 검색'),
                hintStyle: TextStyle(color: Palette.muted),
                prefixIcon: Icon(Icons.search, color: Palette.muted),
                filled: true,
                fillColor: Palette.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
      if (shown.isEmpty)
        SliverToBoxAdapter(
          child: _EmptyState(
            icon: Icons.search_off_rounded,
            title: tr(
              'Nada con «${_query.trim()}»',
              'Nothing matches “${_query.trim()}”',
              '「${_query.trim()}」 검색 결과가 없어요',
            ),
            body: tr(
              'Prueba con otra palabra del nombre del archivo.',
              'Try another word from the file name.',
              '파일 이름의 다른 단어로 찾아보세요.',
            ),
          ),
        ),
      SliverList.builder(
        itemCount: shown.length,
        itemBuilder: (context, i) => _SongTile(
          song: shown[i],
          enabled: !(_running && shown[i].dir.path == _outDir),
          onTap: () => _openPlayer(shown[i].dir.path),
          onMore: () => _songActions(shown[i]),
        ),
      ),
    ];
  }
}

/// Onda de sonido con los colores de las pistas: «esto es audio» en cada fila.
class _StemMark extends StatelessWidget {
  const _StemMark();

  // Alto de cada barra (sobre 28 px de alto útil) y la pista que le da color.
  static const _bars = [
    (0.30, Stem.vocals),
    (0.70, Stem.vocals),
    (1.00, Stem.drums),
    (0.55, Stem.drums),
    (0.85, Stem.bass),
    (0.35, Stem.other),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: Palette.raised,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final (h, s) in _bars)
            Container(
              width: 3.2,
              height: 28 * h,
              decoration: BoxDecoration(
                color: Palette.stem[s],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    );
  }
}

class _SongTile extends StatelessWidget {
  const _SongTile({
    required this.song,
    required this.enabled,
    required this.onTap,
    required this.onMore,
  });
  final Song song;
  final bool enabled;
  final VoidCallback onTap, onMore;

  static List<String> get _months => tr(
    'ene feb mar abr may jun jul ago sep oct nov dic',
    'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec',
    '1월 2월 3월 4월 5월 6월 7월 8월 9월 10월 11월 12월',
  ).split(' ');

  @override
  Widget build(BuildContext context) {
    final d = song.duration;
    final m = song.modified;
    final meta = [
      if (d != null) fmtTime(d),
      korean ? '${m.month}월 ${m.day}일' : '${m.day} ${_months[m.month - 1]}',
      if (song.pairedWith != null) 'AR+MR',
    ].join(' · ');
    return ListTile(
      enabled: enabled,
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      minVerticalPadding: 8,
      leading: const ExcludeSemantics(child: _StemMark()),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: TrackKindBadge(
              key: ValueKey('song-kind-${song.name}'),
              kind: song.kind,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              song.name,
              maxLines: 2,
              overflow: TextOverflow.visible,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
      subtitle: Text(
        meta,
        style: TextStyle(color: Palette.muted, fontFeatures: Palette.tabular),
      ),
      trailing: IconButton(
        tooltip: tr(
          'Más opciones de ${song.name}',
          'More options for ${song.name}',
          '${song.name} 더 보기',
        ),
        onPressed: enabled ? onMore : null,
        icon: const Icon(Icons.more_vert),
      ),
      onTap: onTap,
      onLongPress: enabled ? onMore : null,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.body,
  });
  final IconData icon;
  final String title, body;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 24),
      child: Column(
        children: [
          Icon(icon, size: 40, color: Palette.muted),
          const SizedBox(height: 16),
          Text(title, style: t.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            body,
            textAlign: TextAlign.center,
            style: t.bodyMedium?.copyWith(color: Palette.muted),
          ),
        ],
      ),
    );
  }
}

/// Hoja «Separar canción»: elegir calidad y luego el archivo.
class _SeparateSheet extends StatefulWidget {
  const _SeparateSheet({required this.available, required this.initial});
  final Set<Quality> available;
  final Quality initial;

  @override
  State<_SeparateSheet> createState() => _SeparateSheetState();
}

class _SeparateSheetState extends State<_SeparateSheet> {
  late Quality _q = widget.initial;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                tr('Separar canción', 'Separate a song', '반주 트랙 만들기'),
                style: t.titleLarge,
              ),
            ),
            const SizedBox(height: 20),
            SegmentedButton<Quality>(
              showSelectedIcon: false,
              segments: [
                for (final q in Quality.values)
                  ButtonSegment(
                    value: q,
                    label: Text(q.label),
                    enabled: widget.available.contains(q),
                  ),
              ],
              selected: {_q},
              onSelectionChanged: (v) => setState(() => _q = v.first),
            ),
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: Text(
                _q.hint,
                textAlign: TextAlign.center,
                style: t.bodyMedium?.copyWith(color: Palette.muted),
              ),
            ),
            for (final file in {
              for (final q in Quality.values)
                if (!widget.available.contains(q)) ...q.files,
            }.where((f) => !widget.available.any((q) => q.files.contains(f))))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  tr(
                    'Falta el modelo $file',
                    'Missing model $file',
                    '모델 $file 없음',
                  ),
                  textAlign: TextAlign.center,
                  style: t.bodySmall?.copyWith(color: Palette.muted),
                ),
              ),
            const SizedBox(height: 16),
            Text(
              tr(
                'Mejor con canciones de hasta 10 min (mp3, wav, flac…); el máximo '
                    'es 20 min. Cuanto más larga, más tarda y más memoria usa.',
                'Best with songs up to 10 min (mp3, wav, flac…); the maximum is 20 min. The longer the song, the more time and memory it needs.',
                '10분 이내 곡(mp3, wav, flac…)이 좋아요. 최대 20분이며, 길수록 시간과 메모리를 더 써요.',
              ),
              textAlign: TextAlign.center,
              style: t.bodySmall?.copyWith(color: Palette.muted),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, _q),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              icon: const Icon(Icons.folder_open_rounded),
              label: Text(tr('Elegir archivo', 'Choose file', '파일 고르기')),
            ),
          ],
        ),
      ),
    );
  }
}

class _MissingModel extends StatelessWidget {
  const _MissingModel({required this.onDownload});
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'Falta descargar el modelo',
              'Model not downloaded yet',
              '아직 모델을 내려받지 않았어요',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              'LogosWorship separa las pistas dentro del teléfono con un modelo de unos '
                  '90 MB. Se descarga una vez y se comprueba antes de usarlo.',
              'LogosWorship separates the stems on your phone with a model of about 90 MB. It\'s downloaded once and verified before use.',
              '로고스 워십은 약 90 MB 모델로 휴대폰 안에서 트랙을 나눠요. 모델은 한 번만 내려받고 쓰기 전에 검증해요.',
            ),
            style: TextStyle(color: Palette.muted),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onDownload,
            icon: const Icon(Icons.download_rounded),
            label: Text(tr('Descargar modelos', 'Download models', '모델 다운로드')),
          ),
        ],
      ),
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.song,
    required this.quality,
    required this.state,
    required this.elapsed,
    this.onCancel,
    required this.onOpen,
    required this.onDismiss,
  });
  final String song;
  final Quality quality;
  final JobState state;
  final Duration elapsed;
  final VoidCallback? onCancel;
  final VoidCallback onOpen, onDismiss;

  String get _phaseText => switch (state.phase) {
    JobPhase.loadingModel => tr(
      'Cargando el modelo…',
      'Loading the model…',
      '모델을 불러오는 중…',
    ),
    JobPhase.decoding => tr(
      'Leyendo la canción…',
      'Reading the song…',
      '곡을 읽는 중…',
    ),
    JobPhase.separating =>
      '${state.twoPasses ? tr('Voz, batería y bajo', 'Vocals, drums and bass', '보컬, 드럼, 베이스') : tr('Separando', 'Separating', '트랙 나누는 중')}… $_percent$_left',
    JobPhase.refining => tr(
      'Guitarra y piano… $_percent$_left',
      'Guitar and piano… $_percent$_left',
      '기타·피아노 분리 중… $_percent$_left',
    ),
    JobPhase.done => tr(
      'Lista en ${fmtTime(elapsed)}',
      'Done in ${fmtTime(elapsed)}',
      '${fmtTime(elapsed)} 만에 완료',
    ),
    JobPhase.cancelled =>
      state.refineOnly
          ? tr(
              'Cancelada · sigue con 4 pistas',
              'Cancelled · keeping 4 stems',
              '취소됨 · 4트랙 유지',
            )
          : tr('Cancelada', 'Cancelled', '취소됨'),
    JobPhase.failed =>
      state.refineOnly
          ? tr(
              'No se pudieron sacar guitarra y piano',
              'Couldn\'t extract guitar and piano',
              '기타와 피아노를 분리하지 못했어요',
            )
          : tr('No se pudo separar', 'Couldn\'t separate', '트랙을 나누지 못했어요'),
  };

  String get _percent => '${(state.overall * 100).floor()} %';

  /// Tiempo que queda, a partir de lo que va tardando (desde el 5 % para que no baile).
  String get _left {
    final o = state.overall;
    if (o < 0.05 || o >= 1) return '';
    final left = elapsed.inMilliseconds * (1 - o) / o / 60000;
    return left < 1
        ? tr(
            ' · queda menos de 1 min',
            ' · less than 1 min left',
            ' · 1분 미만 남음',
          )
        : tr(
            ' · quedan ~${left.ceil()} min',
            ' · about ${left.ceil()} min left',
            ' · 약 ${left.ceil()}분 남음',
          );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final secs = state.audioSeconds;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(song, style: t.titleMedium, maxLines: 2),
          ),
          Text(
            [
              quality.label,
              if (secs != null)
                fmtTime(Duration(milliseconds: (secs * 1000).round())),
            ].join(' · '),
            style: t.bodySmall?.copyWith(
              color: Palette.muted,
              fontFeatures: Palette.tabular,
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _phaseText,
              style: t.bodyLarge?.copyWith(fontFeatures: Palette.tabular),
            ),
          ),
          if (state.running) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  minHeight: 6,
                  value:
                      state.phase == JobPhase.separating ||
                          state.phase == JobPhase.refining
                      ? state.overall
                      : null,
                ),
              ),
            ),
          ],
          if (state.phase == JobPhase.failed && state.error != null)
            Text(state.error!, style: TextStyle(color: Palette.danger)),
          if (state.note != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: Text(
                state.note!,
                style: t.bodyMedium?.copyWith(color: Palette.muted),
              ),
            ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (state.running)
                TextButton(
                  onPressed: onCancel,
                  // En la 2.ª pasada, cancelar conserva las 4 pistas ya hechas.
                  child: Text(
                    state.phase == JobPhase.refining
                        ? tr(
                            'Quedarme con 4 pistas',
                            'Keep 4 stems',
                            '4트랙으로 유지',
                          )
                        : tr('Cancelar', 'Cancel', '취소'),
                  ),
                )
              else
                TextButton(
                  onPressed: onDismiss,
                  child: Text(tr('Cerrar', 'Close', '닫기')),
                ),
              if (state.phase == JobPhase.done) ...[
                const SizedBox(width: 4),
                FilledButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(tr('Abrir', 'Open', '열기')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
