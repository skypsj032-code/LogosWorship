import 'i18n.dart';

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'engine/background_service.dart';
import 'engine/beats.dart';
import 'engine/chord_shapes.dart';
import 'engine/chords.dart';
import 'engine/export.dart';
import 'engine/lyrics.dart';
import 'engine/section_markers.dart';
import 'engine/section_queue.dart';
import 'engine/service_lock.dart';
import 'engine/song_mix.dart';
import 'engine/song_pair.dart';
import 'engine/stem_player.dart';
import 'engine/track_kind.dart';
import 'engine/worship_pad.dart';
import 'engine/worship_pad_bridge.dart';
import 'stage_mode_screen.dart';
import 'ui/chord_diagram.dart';
import 'ui/lyrics_sync_editor.dart';
import 'ui/palette.dart';
import 'ui/section_marker_bar.dart';
import 'ui/service_lock_button.dart';
import 'ui/theme.dart';
import 'ui/track_kind_badge.dart';
import 'ui/worship_pad_bar.dart';
import 'worship_presets.dart';

/// Reproductor en 5 pestañas: Mezcla (focos por pista), Letra, Acordes, Diagramas y En vivo.
/// El transporte (forma de onda, −5 / reproducir / +5, velocidad, tono, bucle) queda fijo abajo.
class MixerScreen extends StatefulWidget {
  const MixerScreen({
    super.key,
    required this.title,
    required this.stemsDir,
    required this.modelsDir,
    required this.threads,
    this.player,
    this.playerFactory,
    this.initialBook,
    this.initialGrid,
  });
  final String title;
  final String stemsDir;
  final String modelsDir; // para el modelo de pulsos
  final int threads;

  /// 테스트용: 네이티브 라이브러리 없이 이미 열어 둔 재생자를 넣는다. 평소에는 null.
  @visibleForTesting
  final StemPlayer? player;

  /// 테스트용: 짝 곡으로 전환할 때 폴더별 재생자를 만드는 공장. 평소에는 null(네이티브).
  @visibleForTesting
  final StemPlayer Function(String dir)? playerFactory;

  /// 테스트용: beats.json·sections.json 파일을 읽는 대신 처음부터 들고 있을 마커·박자.
  @visibleForTesting
  final SectionBook? initialBook;
  @visibleForTesting
  final BeatGrid? initialGrid;

  @override
  State<MixerScreen> createState() => _MixerScreenState();
}

final _icons = {
  Stem.vocals: Icons.mic_rounded,
  Stem.drums: Icons.album_rounded,
  Stem.bass: Icons.graphic_eq_rounded,
  Stem.other: Icons.layers_rounded,
  Stem.guitar: Icons.music_note_rounded,
  Stem.piano: Icons.piano_rounded,
};

IconData _iconOf(Stem s) =>
    _icons[s] ?? (s.isCue ? Icons.timer_outlined : Icons.music_note_rounded);

enum _StemState { playing, muted, soloed, silencedBySolo }

/// Volumen 0–200 % ↔ altura del foco 0–1: el 100 % queda a 3/4 (el foco casi lleno por defecto).
/// Flechita que devuelve un volumen a su valor de partida; apagada si ya está en él.
Widget _resetButton(
  String name,
  double value,
  ValueChanged<double> onReset, {
  double start = 1,
}) {
  final pct = (start * 100).round();
  return IconButton(
    tooltip: tr(
      '$name: volver a $pct %',
      '$name: back to $pct %',
      '$name: $pct %로 되돌리기',
    ),
    constraints: const BoxConstraints.tightFor(
      width: Sizes.minTouchTarget,
      height: Sizes.minTouchTarget,
    ),
    padding: EdgeInsets.zero,
    iconSize: 22,
    icon: const Icon(Icons.refresh),
    onPressed: value == start ? null : () => onReset(start),
  );
}

double _toFrac(double v) => v <= 1 ? 0.75 * v : 0.75 + 0.25 * (v - 1);
double _fromFrac(double f) {
  final c = f.clamp(0.0, 1.0);
  return c <= 0.75 ? c / 0.75 : 1 + (c - 0.75) / 0.25;
}

class _MixerScreenState extends State<MixerScreen> {
  // 곡 폴더·제목은 AR/MR 짝 전환으로 바뀔 수 있다(처음에는 위젯이 준 값).
  late String _dir = widget.stemsDir;
  late String _title = widget.title;
  // 짝 전환·재로딩 세대: 늦게 도착한 이전 곡의 비동기 결과를 버린다.
  int _loadGen = 0;
  // 짝 곡(AR ↔ MR) 폴더와 그 유형. 없으면 null.
  String? _pairDir;
  TrackKind? _pairKind;
  StemPlayer? _player;
  String? _error;
  Timer? _tick;
  late final AppLifecycleListener _life;

  final _volume = <Stem, double>{};
  final _muted = <Stem>{};
  final _solo = <Stem>{};
  final _meter = <Stem, double>{};
  Float32List?
  _mixWave; // pico de las 4 pistas por bloque, para la barra de posición

  Duration _pos = Duration.zero;
  bool _playing = false;
  double? _dragFrac; // mientras se arrastra la barra de posición (0..1)
  Duration? _loopA, _loopB;
  int _tempoPct = 100; // velocidad en % (pasos de 5)
  int _pitch = 0; // semitonos
  Stem? _adjusting; // pista cuyo volumen se está deslizando
  double _dragHeight =
      0.75; // altura del foco sin redondear durante el deslizamiento

  // Directo: la salida dividida vale para toda la sesión; el volumen de cada lado (1 = el de Mezcla),
  // como el resto de la mezcla, es de cada canción.
  static bool _split = false;
  final _left = <Stem, double>{}, _right = <Stem, double>{};
  static const _platform = MethodChannel('open_stems/platform');

  ChordChart? _rawChords; // tal como los da Chordino
  ChordChart? _chords; // lo que se muestra, según [_chordLevel]
  // Elegido una vez, vale para todas las canciones de la sesión.
  static ChordLevel _chordLevel = ChordLevel.triads;
  static Instrument _instrument =
      Instrument.guitar; // por sesión, como el nivel
  final _variant = <String, int>{}; // «guitar|Am» → posición elegida
  String? _chordsError;
  final _chordsProgress = ValueNotifier<double>(0);
  BeatGrid? _beats;
  String? _beatsError;
  // 1회 탭 섹션 마커(sections.json): 곡마다 한 벌. 되돌리기 기록과 로딩 여부도 여기 담긴다.
  // (AR/MR 짝 전환 때 새 곡의 책으로 바꾼다.)
  SectionNotebook _sections = SectionNotebook();
  Future<void> _sectionSaving = Future<void>.value();
  // Metrónomo: elegido una vez, vale para todas las canciones de la sesión.
  static bool _clickOn = false;
  static double _clickVol = 1.0;
  static bool _visualOn =
      false; // metrónomo visual (franja que se enciende en cada pulso)
  List<List<BeatSlot>>?
  _barChords; // pulsos de cada compás con su acorde, según [_chordLevel]
  final _chordScroll = ScrollController();
  int _shownRow = -2; // última fila de la cuadrícula llevada arriba
  final _taps = <double>[]; // «Marca el 1»: toques en segundos de la canción
  String? _tapMsg;
  // 12키 워십 패드: 곡 사이·멘트 구간을 채운다. 소리는 C++ 패드 엔진(pad_engine, Mixer의
  // 독립 버스)이 맡고, 여기서는 조작 상태(키·음색·정지 시 동작·진행)를 들고 그 변경을
  // _padBridge(StemPlayer.pad)로 넘긴다. 패드 심볼이 없는 OFF 빌드에서는 브리지가 no-op.
  WorshipPadState _pad = const WorshipPadState();
  WorshipPadBridge? _padBridge;
  // 3단계 — 마디 경계 섹션 점프·섹션 루프 예약과 NOW/NEXT 계산(순수 모델).
  final _queue = SectionQueue();
  // 예약 점프를 다음 마디 첫 박에 맞춰 실행하려고 남은 시간만큼만 재는 한 번짜리 타이머.
  Timer? _boundary;
  Duration? _boundaryDelay;
  // 서비스 락: 예배 중 실수로 곡을 나가거나 마커를 고치지 않게 막는다.
  final _lock = ServiceLock();
  // Stage Mode 화면에 흘려보내는 최신 상태.
  late final ValueNotifier<StageModeState> _stage = ValueNotifier(
    StageModeState(
      title: _title,
      snapshot: _queue.snapshot(posSec: 0, playing: false, durationSec: 0),
      pad: _pad,
      locked: _lock.locked,
    ),
  );
  bool _meterHelp =
      false; // «¿Para qué sirve?» abierto en el panel del metrónomo

  // Tipo MR/AR de la canción: se lee de song.json (o se sugiere) y se cambia tocando
  // la insignia de la cabecera.
  TrackKind _kind = TrackKind.unknown;

  // Notificación del mezclador: análisis en curso (con progreso) o reproducción cuando
  // la app queda oculta (servicio en primer plano, tipo mediaPlayback).
  late final BackgroundSession _bg = BackgroundSession();
  bool _appVisible = true;
  bool _disposed = false;
  bool _beatsBusy = false; // calculando beats.json
  bool _chordsBusy = false; // calculando chords.json
  final _beatsProgress = ValueNotifier<double>(0);

  // Letra: se saca a petición (tarda ~1 min) y queda guardada en lyrics.json.
  Lyrics? _lyrics;
  bool _lyricsBusy = false;
  String? _lyricsError;
  final _lyricsProgress = ValueNotifier<double>(0);
  List<GlobalKey> _lineKeys = const [];
  int _shownLine = -2; // última línea llevada a la vista
  // «섹션 태그» 편집 모드: 줄을 누르면 절·후렴… 태그 시트가 열린다.
  bool _lyricsTagMode = false;
  // 되돌리기 기록 (구간 자동 추천 적용·태그 변경·가사 불러오기 등).
  final _lyricsUndo = <Lyrics>[];
  // 수동 싱크 편집기에 넘기는 지금 재생 위치(33 ms 틱마다 갱신).
  final _posNotifier = ValueNotifier<Duration>(Duration.zero);
  // Acordes colocados sobre la letra; se recalculan si cambia la letra o el nivel.
  (Lyrics, ChordChart, List<List<PlacedChord>>)? _placed;

  @override
  void initState() {
    super.initState();
    try {
      _player =
          widget.player ??
          (widget.playerFactory?.call(_dir) ?? StemPlayer.open(_dir));
      _padBridge = _player!.pad..applyAll(_pad);
      for (final s in _player!.stems) {
        _volume[s] = 1;
        _meter[s] = 0;
        if (s.isCue) _right[s] = 0; // clic y guía: nunca al público
      }
      _restoreMix();
      _kind = TrackKindStore.load(
        _dir,
        name: _title,
        vocalsMuted: _muted.contains(Stem.vocals),
      );
      _loadPairInfo();
      _beatsProgress.addListener(_onBgTick);
      _chordsProgress.addListener(_onBgTick);
      _lyricsProgress.addListener(_onBgTick);
      _bg.onPause = _pause;
      _player!.setSplit(_split);
      if (_split) _keepScreenOn(true);
      _loadWaveform(_player!, _loadGen);
      // 박자는 단일 MR·멀티트랙 모두에서 섹션 마커 스냅에 쓴다.
      final seedGrid = widget.initialGrid;
      final seedBook = widget.initialBook;
      if (seedGrid != null) {
        // 테스트용: 파일을 읽지 않고 바로 마커·박자를 들고 시작한다.
        _beats = seedGrid;
        if (!_player!.multitrack) {
          _player!.setClicks(seedGrid.beats, seedGrid.downbeats);
          _player!.setClickVolume(_clickOn ? _clickVol : 0);
        }
        _sections.load(seedBook ?? SectionBook(), seedGrid);
        _queue.setBook(_sections.book, grid: seedGrid);
      } else if (seedBook != null) {
        _sections.load(seedBook, null);
        _queue.setBook(_sections.book);
        _loadBeats();
      } else {
        _loadBeats();
        _loadSections();
      }
      _syncStage();
      if (!_player!.multitrack) _analyze();
    } on StateError catch (e) {
      _error = e.message;
    }
    // Al salir de la app (Inicio, otra app, pantalla apagada) la reproducción sigue: el
    // servicio en primer plano mantiene el proceso vivo y muestra la notificación con
    // «Pausa». Al volver la app, la notificación se quita (la música no para).
    _life = AppLifecycleListener(
      onShow: () {
        _appVisible = true;
        _syncBackground();
      },
      onHide: () {
        _appVisible = false;
        _saveMix();
        _syncBackground();
      },
    );
    _tick = Timer.periodic(const Duration(milliseconds: 33), (_) => _update());
  }

  /// Un tick de progreso de análisis/letra: refresca la notificación.
  void _onBgTick() => _syncBackground();

  /// La notificación que corresponde ahora: letra (si se está sacando con Whisper),
  /// pulsos/acordes que falten calcular, o la reproducción si la app está oculta.
  BgNotification? _desiredBackground() {
    String pct(double v) => '${(v.clamp(0.0, 1.0) * 100).floor()} %';
    int percent(double v) => (v.clamp(0.0, 1.0) * 100).floor();
    final title = _title;
    if (_lyricsBusy) {
      final p = percent(_lyricsProgress.value);
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.running,
        title: title,
        text: tr(
          'Transcribiendo la letra… ${pct(_lyricsProgress.value)}',
          'Transcribing lyrics… ${pct(_lyricsProgress.value)}',
          '가사 받아쓰는 중… ${pct(_lyricsProgress.value)}',
        ),
        percent: p,
      );
    }
    if (_beatsBusy || _chordsBusy) {
      final v = _beatsBusy && _chordsBusy
          ? (_beatsProgress.value + _chordsProgress.value) / 2
          : _beatsBusy
          ? _beatsProgress.value
          : _chordsProgress.value;
      final what = _beatsBusy && _chordsBusy
          ? tr('Pulsos y acordes', 'Beats and chords', '박자·코드 분석')
          : _beatsBusy
          ? tr('Detectando los pulsos', 'Finding the beat', '박자 분석')
          : tr('Detectando los acordes', 'Finding the chords', '코드 분석');
      return BgNotification(
        mode: BgMode.progress,
        status: BgStatus.running,
        title: title,
        text: '$what… ${pct(v)}',
        percent: percent(v),
      );
    }
    if (!_appVisible && _playing) {
      final type = _kind == TrackKind.unknown ? '' : ' · ${_kind.badge}';
      return BgNotification(
        mode: BgMode.playback,
        status: BgStatus.running,
        title: title,
        text: '${tr('Reproduciendo', 'Playing', '재생 중')}$type',
        pauseLabel: tr('Pausa', 'Pause', '일시정지'),
      );
    }
    return null;
  }

  void _syncBackground() {
    if (_disposed) return;
    unawaited(_bg.sync(_desiredBackground()));
  }

  /// 짝 곡(AR ↔ MR) 정보를 다시 읽는다.
  void _loadPairInfo() {
    final root = File(_dir).parent.path;
    final partner = SongPairStore.partnerOf(root, _dir);
    _pairDir = partner;
    _pairKind = partner == null
        ? null
        : TrackKindStore.load(
            partner,
            name: partner.split('/').last,
            vocalsMuted: TrackKindStore.vocalsMutedInMix(partner),
          );
  }

  /// 곡의 파형 봉우리(위치 막대). 세대 [gen]이 다르면(짝 전환 뒤) 버린다.
  void _loadWaveform(StemPlayer p, int gen) {
    p.waveforms().then((w) {
      if (!mounted || gen != _loadGen) return;
      final n = w.values.first.length;
      // El clic y la guía aplanarían la onda: no cuentan.
      final music = [
        for (final e in w.entries)
          if (!e.key.isCue) e.value,
      ];
      final mix = Float32List(n);
      var top = 0.0;
      for (var i = 0; i < n; i++) {
        var m = 0.0;
        for (final l in music) {
          if (l[i] > m) m = l[i];
        }
        mix[i] = m;
        if (m > top) top = m;
      }
      if (top > 0) {
        for (var i = 0; i < n; i++) {
          mix[i] /= top;
        }
      }
      setState(() => _mixWave = mix);
    }, onError: (_) {});
  }

  /// 짝 폴더에 공유 파일(섹션·가사)을 미러링한다. 짝이 없으면 아무 것도 안 한다.
  void _mirrorShared(String file) {
    final partner = _pairDir;
    if (partner == null) return;
    SongPairStore.mirrorSharedFile(_dir, partner, file);
  }

  /// Acordes, letra y pulsos de una canción separada.
  void _analyze() {
    final gen = _loadGen;
    // Solo si falta chords.json hay algo que calcular (y que anunciar).
    _chordsBusy = !File('$_dir/chords.json').existsSync();
    if (_chordsBusy) _syncBackground();
    ChordChart.load(_dir, progress: _chordsProgress).then(
      (c) {
        if (!mounted || gen != _loadGen) return;
        _chordsBusy = false;
        _syncBackground();
        setState(() {
          _rawChords = c;
          _chords = c.simplified(_chordLevel);
          _barChords = null;
        });
      },
      onError: (Object e) {
        if (!mounted || gen != _loadGen) return;
        _chordsBusy = false;
        _syncBackground();
        setState(() => _chordsError = e is StateError ? e.message : '$e');
      },
    );
    Lyrics.cached(_dir).then((l) {
      if (mounted && gen == _loadGen && l != null) _setLyrics(l);
    });
  }

  /// 곡의 박자 타임라인(beats.json). 없으면 엔진이 한 번 검출한다 — 스템 이름이 없는
  /// 단일 MR(track01.wav)·멀티트랙도 엔진이 MR 트랙을 합쳐 검출한다.
  void _loadBeats() {
    final gen = _loadGen;
    _beatsBusy = !File('$_dir/beats.json').existsSync();
    if (_beatsBusy) _syncBackground();
    BeatGrid.load(
      _dir,
      modelPath: '${widget.modelsDir}/$beatModelFile',
      threads: widget.threads,
      progress: _beatsProgress,
    ).then(
      (b) {
        if (!mounted || gen != _loadGen) return;
        _beatsBusy = false;
        _syncBackground();
        _useGrid(b);
      },
      onError: (Object e) {
        if (!mounted || gen != _loadGen) return;
        _beatsBusy = false;
        _syncBackground();
        setState(() => _beatsError = e is StateError ? e.message : '$e');
      },
    );
  }

  /// 저장해 둔 섹션 마커(sections.json).
  void _loadSections() {
    final gen = _loadGen;
    SectionBook.load(_dir).then((b) {
      if (!mounted || gen != _loadGen) return;
      // 박자가 먼저 준비돼 있으면 그 마디 시각에 맞춘다. 읽기 전 편집은 막혀 있으므로
      // 여기서 읽어 온 책이 곧 지금 상태다.
      setState(() {
        _sections.load(b, _beats);
        _queue.setBook(_sections.book, grid: _beats);
      });
      _syncStage();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    _boundary?.cancel();
    _boundary = null;
    // 다른 곡으로 바뀌거나 화면을 닫을 때: 대기 중인 예약·루프를 모두 푼다.
    _queue.reset();
    _stage.dispose();
    _life.dispose();
    _bg.dispose();
    _chordScroll.dispose();
    _beatsProgress.removeListener(_onBgTick);
    _beatsProgress.dispose();
    _chordsProgress.removeListener(_onBgTick);
    _chordsProgress.dispose();
    _lyricsProgress.removeListener(_onBgTick);
    _lyricsProgress.dispose();
    _posNotifier.dispose();
    _saveMix();
    if (_split) _keepScreenOn(false);
    _padBridge = null; // 브리지는 재생자의 포인터를 쓴다: 닫기 전에 놓는다
    _player?.dispose();
    super.dispose();
  }

  void _update() {
    final p = _player;
    if (p == null || !mounted) return;
    var pos = p.position;
    final playing = p.playing;
    // 예약 점프·섹션 루프를 진행한다: 필요하면 기존 엔진 API로 seek·setLoop를 부른다.
    pos = _runQueue(p, pos, playing);
    var meters = false;
    for (final s in p.stems) {
      // Medidor con caída suave; el motor da el pico desde la última lectura.
      final v = math.max(p.level(s), _meter[s]! * 0.9);
      final shown = v < 0.002 ? 0.0 : v;
      meters |= shown != _meter[s];
      _meter[s] = shown;
    }
    // 패드: 곡이 멈추면 설정(유지/페이드아웃)대로 움직이고, 재생이 시작되면 다시 올린다.
    // 같은 변화를 엔진에도 알린다(엔진은 Mixer에서도 스스로 받는다 — 겹쳐도 무해).
    var pad = _pad;
    if (playing != _playing) {
      pad = playing ? pad.onPlay() : pad.onStop();
      final bridge = _padBridge;
      if (bridge != null) {
        if (playing) {
          bridge.transportPlay();
        } else {
          bridge.transportStop();
        }
      }
    }
    pad = pad.advance(0.033);
    final durSec = p.duration.inMicroseconds / 1e6;
    final snap = _queue.snapshot(
      posSec: pos.inMicroseconds / 1e6,
      playing: playing,
      durationSec: durSec,
    );
    _scheduleBoundary(snap, playing);
    // Solo se redibuja si algo cambió (en pausa no gasta batería).
    if (pos != _pos) _posNotifier.value = pos;
    if (pos != _pos || playing != _playing || meters || pad != _pad) {
      final playChanged = playing != _playing;
      setState(() {
        _pos = pos;
        _playing = playing;
        _pad = pad;
      });
      // Si empieza o para la música cambia lo que debe mostrar la notificación.
      if (playChanged) _syncBackground();
    }
    _stage.value = _stageState(snap, posSec: pos.inMicroseconds / 1e6);
  }

  /// Stage Mode로 흘려보내는 지금 상태(가사·위치·짝 포함).
  StageModeState _stageState(SectionSnapshot snap, {double posSec = 0}) =>
      StageModeState(
        title: _title,
        snapshot: snap,
        pad: _pad,
        locked: _lock.locked,
        tempoPct: _tempoPct,
        kind: _kind,
        lyrics: _lyrics,
        posSec: posSec,
        pairKind: _pairDir == null ? null : _pairKind,
      );

  /// 큐에 위치를 알리고 돌려받은 일(예약 점프·루프 설정/해제)을 기존 엔진 API로 실행한다.
  /// 점프로 이동했으면 이동한 뒤의 위치를 돌려준다.
  Duration _runQueue(StemPlayer p, Duration pos, bool playing) {
    final durSec = p.duration.inMicroseconds / 1e6;
    var cur = pos;
    // 한 번에 두 단계까지: 점프 뒤 그 자리에서 루프 정리 같은 일이 바로 따라올 수 있다.
    for (var i = 0; i < 2; i++) {
      final actions = _queue.tick(
        posSec: cur.inMicroseconds / 1e6,
        playing: playing,
        durationSec: durSec,
      );
      if (actions.isEmpty) break;
      var moved = false;
      for (final a in actions) {
        if (_applySectionAction(p, a)) moved = true;
      }
      if (!moved) break;
      cur = p.position;
    }
    return cur;
  }

  /// [SectionAction] 하나를 실행한다. 위치가 바뀌었으면 true.
  bool _applySectionAction(StemPlayer p, SectionAction a) {
    switch (a.kind) {
      case SectionActionKind.jump:
        final to = a.seekToSec;
        if (to == null) return false;
        HapticFeedback.selectionClick();
        // 점프가 실행될 때 A-B 반복이 남아 있으면 함께 푼다(엔진 루프 하나를 같이 쓴다).
        if (_loopA != null || _loopB != null) {
          _loopA = _loopB = null;
          p.clearLoop();
        }
        p.seek(_secToDuration(to, p.duration));
        return true;
      case SectionActionKind.setLoop:
        final start = a.loopStartSec, end = a.loopEndSec;
        if (start == null || end == null) return false;
        // 섹션 루프는 A-B 반복과 같은 엔진 루프를 쓰므로 A-B 표시를 내린다.
        if (_loopA != null || _loopB != null) _loopA = _loopB = null;
        p.setLoop(
          _secToDuration(start, p.duration),
          _secToDuration(end, p.duration),
        );
        final to = a.seekToSec;
        if (to != null) {
          p.seek(_secToDuration(to, p.duration));
          return true;
        }
        return false;
      case SectionActionKind.clearLoop:
        p.clearLoop();
        return false;
    }
  }

  static Duration _secToDuration(double sec, Duration total) {
    final d = Duration(microseconds: (sec * 1e6).round());
    if (d < Duration.zero) return Duration.zero;
    return d > total ? total : d;
  }

  /// 예약 점프가 있으면 다음 마디 경계에 맞춰 한 번짜리 타이머를 건다(33 ms 틱보다 정확히).
  /// 남은 시간이 바뀌면(틱이 돌 때마다) 타이머를 다시 잡는다.
  void _scheduleBoundary(SectionSnapshot snap, bool playing) {
    final to = snap.toBoundarySec;
    if (!playing || !snap.hasPending || to == null) {
      _boundary?.cancel();
      _boundary = null;
      _boundaryDelay = null;
      return;
    }
    final rate = _tempoPct / 100;
    final ms = (to / rate * 1000).ceil() + 4;
    final due = Duration(milliseconds: math.max(0, ms));
    if (_boundary != null && _boundaryDelay == due) return;
    _boundary?.cancel();
    _boundaryDelay = due;
    _boundary = Timer(due, () {
      _boundary = null;
      _boundaryDelay = null;
      _update();
    });
  }

  /// Stage Mode 화면의 최신 상태를 맞춘다.
  void _syncStage() {
    final p = _player;
    if (p == null) return;
    final pos = p.position;
    final posSec = pos.inMicroseconds / 1e6;
    _stage.value = _stageState(
      _queue.snapshot(
        posSec: posSec,
        playing: p.playing,
        durationSec: p.duration.inMicroseconds / 1e6,
      ),
      posSec: posSec,
    );
  }

  /// 서비스 락 안내 문구(스낵바·A-B 반복 메시지에 함께 쓴다).
  String get _lockedNoticeText => tr(
    'Bloqueo de servicio: mantén pulsado el candado 2 s para desbloquear',
    'Service lock: hold the lock 2 s to unlock',
    '서비스 락 중이에요 — 자물쇠를 2초 길게 눌러 해제하세요',
  );

  void _noticeLocked() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(_lockedNoticeText)));
  }

  /// 스낵바 한 줄(앞의 것을 치우고).
  void _message(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  bool _allow(ServiceAction a) {
    if (_lock.allows(a)) return true;
    _noticeLocked();
    return false;
  }

  void _lockService() {
    HapticFeedback.mediumImpact();
    setState(() => _lock.lock());
    _syncStage();
  }

  void _unlockService() {
    if (!mounted) return;
    setState(() => _lock.unlock());
    _syncStage();
  }

  /// 믹서 화면의 자물쇠: 길게 누르면 확인 대화상자 뒤에 푼다.
  Future<void> _confirmUnlock() async {
    final ok = await confirmServiceUnlock(context);
    if (!ok || !mounted) return;
    _unlockService();
  }

  /// 섹션 타일: 다음 마디 첫 박에 실행되도록 예약한다(같은 타일을 다시 누르면 취소).
  void _stageJump(int index) {
    if (!_allow(ServiceAction.jumpSection)) return;
    HapticFeedback.selectionClick();
    final armed = _queue.armJump(index);
    // A-B 반복이 걸려 있으면 그 끝에서 되돌아가 마디 경계에 닿지 못한다: 점프를 걸면 A-B는 푼다.
    if (armed && (_loopA != null || _loopB != null)) {
      setState(() => _loopA = _loopB = null);
      _player?.clearLoop();
    }
    _update();
  }

  /// 현재 섹션 반복 토글.
  void _stageToggleLoop() {
    if (!_allow(ServiceAction.loopSection)) return;
    HapticFeedback.selectionClick();
    _update(); // 지금 위치로 현재 섹션을 먼저 확정한다
    final on = _queue.toggleLoop();
    // 섹션 반복을 켜면 A-B 반복 표시는 내린다(같은 엔진 루프를 쓴다).
    if (on && (_loopA != null || _loopB != null)) {
      setState(() => _loopA = _loopB = null);
    }
    _update();
  }

  /// Stage Mode 화면을 연다. 화면이 열려 있는 동안에도 이 화면의 33 ms 틱이 계속 돌아
  /// 예약 점프·루프를 실행하고 _stage로 상태를 흘려보낸다.
  void _openStageMode() {
    _syncStage();
    _keepScreenOn(true);
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => StageModeScreen(
              state: _stage,
              onJump: _stageJump,
              onToggleLoop: _stageToggleLoop,
              onPlayPause: _togglePlay,
              onPadEnabled: (v) {
                HapticFeedback.selectionClick();
                _setPad((s) => s.setEnabled(v));
              },
              onPadKey: (k) {
                HapticFeedback.selectionClick();
                _setPad((s) => s.setKey(k));
              },
              onPadKeep: (v) => _setPad((s) => s.withKeepOnStop(v)),
              onLock: _lockService,
              onUnlock: _unlockService,
              onSwitchPair: _pairDir == null ? null : _swapPair,
            ),
          ),
        )
        .whenComplete(() {
          if (!mounted) return;
          _keepScreenOn(_split); // 무대 모드에서 나오면 원래 화면 유지 설정으로
          _update();
        });
  }

  void _restoreMix() {
    final m = SongMix.load(_dir, _player!.stems);
    _volume.addAll(m.volume);
    _left.addAll(m.left);
    _right.addAll(m.right);
    _muted.addAll(m.muted);
    _solo.addAll(m.solo);
    _tempoPct = m.tempoPct;
    _pitch = m.pitch;
    _applyGains();
    _player!.setTempo(_tempoPct / 100);
    _player!.setPitch(_pitch);
  }

  void _saveMix() {
    if (_player == null) return; // no llegó a abrirse: no pisar lo guardado
    SongMix()
      ..volume.addAll(_volume)
      ..left.addAll(_left)
      ..right.addAll(_right)
      ..muted.addAll(_muted)
      ..solo.addAll(_solo)
      ..tempoPct = _tempoPct
      ..pitch = _pitch
      ..save(_dir);
  }

  _StemState _state(Stem s) {
    if (_solo.isNotEmpty) {
      return _solo.contains(s) ? _StemState.soloed : _StemState.silencedBySolo;
    }
    return _muted.contains(s) ? _StemState.muted : _StemState.playing;
  }

  /// Pistas en pantalla: 4, o 6 con guitarra y piano; con 6 van en 2 filas de 3.
  List<List<Stem>> get _stemRows {
    final all = Palette.ordered(_player?.stems ?? Stem.values.take(4).toList());
    return all.length > 4 ? [all.sublist(0, 3), all.sublist(3)] : [all];
  }

  bool _audible(Stem s) {
    final st = _state(s);
    return st == _StemState.playing || st == _StemState.soloed;
  }

  void _applyGains() {
    final p = _player;
    if (p == null) return;
    for (final s in p.stems) {
      final g = _audible(s) ? _volume[s]! : 0.0;
      p.setGain(s, g);
      p.setSplitGain(s, g * (_left[s] ?? 1), g * (_right[s] ?? 1));
    }
  }

  void _toggleMute(Stem s) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_solo.isNotEmpty) {
        // Con algún solo activo, tocar una pista la añade o la quita del solo.
        _solo.contains(s) ? _solo.remove(s) : _solo.add(s);
      } else {
        _muted.contains(s) ? _muted.remove(s) : _muted.add(s);
      }
      _applyGains();
    });
  }

  void _toggleSolo(Stem s) {
    HapticFeedback.selectionClick();
    setState(() {
      _solo.contains(s) ? _solo.remove(s) : _solo.add(s);
      _applyGains();
    });
  }

  void _setVolume(Stem s, double v) {
    setState(() {
      _volume[s] = (v * 20).round().clamp(0, 40) / 20; // pasos de 5 %
      _applyGains();
    });
  }

  String _presetLabel(WorshipPreset p) => switch (p) {
    WorshipPreset.fullBand => tr('Banda completa', 'Full band', '풀밴드'),
    WorshipPreset.medium => tr('Medio', 'Medium', '미디엄'),
    WorshipPreset.keysGuitar => tr(
      'Teclado + guitarra',
      'Keys + guitar',
      '건반+기타',
    ),
    WorshipPreset.keysOnly => tr('Solo teclado', 'Keys only', '건반만'),
  };

  String _presetAbout(WorshipPreset p) => switch (p) {
    WorshipPreset.fullBand => tr(
      'Todo el acompañamiento a su volumen normal; la voz, apagada',
      'All backing tracks at their normal volume; vocals off',
      '모든 반주 트랙을 기본 볼륨으로 켜고 보컬은 꺼요',
    ),
    WorshipPreset.medium => tr(
      'Un poco más suave: batería y guitarra más bajas',
      'A bit softer: drums and guitar turned down',
      '드럼과 기타를 낮춘 중간 세기의 반주',
    ),
    WorshipPreset.keysGuitar => tr(
      'Sin batería ni bajo: teclado, guitarra y demás acompañamiento',
      'No drums or bass: keys, guitar and other backing',
      '드럼·베이스는 끄고 건반·기타·그 외 반주만',
    ),
    WorshipPreset.keysOnly => tr(
      'Solo teclado: sin batería, bajo ni guitarra',
      'Keys only: no drums, bass or guitar',
      '건반만 잔잔하게: 드럼·베이스·기타는 꺼요',
    ),
  };

  /// Por qué una tarjeta del preset está apagada.
  String _presetOff(WorshipPreset p) => p == WorshipPreset.keysOnly
      ? tr(
          'Esta canción no tiene pista de teclado',
          'This song has no keys track',
          '이 곡에는 건반 트랙이 없어요',
        )
      : tr(
          'No hay pistas de acompañamiento que este ajuste pueda usar',
          'No backing tracks this preset can use',
          '이 프리셋으로 켤 수 있는 반주 트랙이 없어요',
        );

  /// Aplica un preset de una vez: cada pista de acompañamiento se enciende con su volumen y
  /// la voz se apaga (según el preset). El clic y la guía nunca se tocan.
  void _applyPreset(WorshipPreset preset) {
    final stems = _player?.stems;
    if (stems == null) return;
    final plan = buildPresetPlan(preset, stems);
    if (plan == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      // 솔로를 풀되 클릭·가이드의 실제 들림 상태는 그대로 지키고, 반주 트랙은 계획대로.
      applyPresetPlan(plan, muted: _muted, solo: _solo, volume: _volume);
      _applyGains();
    });
  }

  /// Un toque para cambiar la formación del acompañamiento (MR).
  /// Cuatro presets en tarjeta M3 (surfaceContainerLow), en cuadrícula 2×2 de chips
  /// de 48 dp: el elegido se rellena con primaryContainer y marca de verificación.
  Widget _presetBar() {
    final stems = _player?.stems ?? const <Stem>[];
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final small = t.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
      fontFeatures: Palette.tabular,
    );
    final plans = {
      for (final p in WorshipPreset.values) p: buildPresetPlan(p, stems),
    };
    final active = [
      for (final p in WorshipPreset.values)
        if (plans[p] != null &&
            isPresetActive(
              plans[p]!,
              muted: _muted,
              volume: _volume,
              solo: _solo,
            ))
          p,
    ];
    final caption = active.isEmpty
        ? tr(
            'Cambia la formación del acompañamiento con un toque',
            'Switch the backing arrangement with one tap',
            '한 번 눌러 반주 구성을 바꿔요',
          )
        : _presetAbout(active.first);
    final presets = WorshipPreset.values;
    Widget chip(WorshipPreset p) {
      final enabled = plans[p] != null;
      final selected = active.contains(p);
      final label = _presetLabel(p);
      return Expanded(
        child: Tooltip(
          message: plans[p] == null ? _presetOff(p) : _presetAbout(p),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: Sizes.minTouchTarget,
              minHeight: Sizes.minTouchTarget,
            ),
            child: ChoiceChip(
              key: ValueKey('preset-${p.name}'),
              visualDensity: VisualDensity.standard,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              showCheckmark: true,
              checkmarkColor: cs.onPrimaryContainer,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              labelPadding: const EdgeInsets.symmetric(horizontal: 2),
              side: BorderSide(
                color: selected ? cs.primary : cs.outlineVariant,
              ),
              backgroundColor: cs.surfaceContainerHigh,
              disabledColor: cs.surfaceContainer,
              selectedColor: cs.primaryContainer,
              labelStyle: TextStyle(
                fontSize: 14,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: !enabled
                    ? cs.onSurface.withValues(alpha: 0.38)
                    : selected
                    ? cs.onPrimaryContainer
                    : cs.onSurface,
              ),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1),
              ),
              selected: selected,
              onSelected: enabled ? (_) => _applyPreset(p) : null,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Material(
        key: const ValueKey('preset-card'),
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.lg),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Spacing.md,
            12,
            Spacing.sm + Spacing.xs,
            12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.tune_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: Spacing.sm),
                  Text(
                    tr('Acompañamiento', 'Backing', '반주 구성'),
                    style: t.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: cs.onSurface,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Spacing.sm),
              for (var i = 0; i < presets.length; i += 2) ...[
                if (i > 0) const SizedBox(height: Spacing.sm),
                Row(
                  children: [
                    chip(presets[i]),
                    if (i + 1 < presets.length) ...[
                      const SizedBox(width: Spacing.sm),
                      chip(presets[i + 1]),
                    ] else
                      const Spacer(),
                  ],
                ),
              ],
              const SizedBox(height: Spacing.sm),
              Padding(
                padding: const EdgeInsets.only(right: Spacing.xs),
                child: Text(
                  caption,
                  style: small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 패드 상태를 바꾼다. 바뀐 것이 없으면 다시 그리지 않는다.
  /// 바뀐 설정은 그대로 네이티브 브리지로 넘긴다(켜기/끄기·키·Tone/Motion/Volume·Keep Pad·페이드).
  void _setPad(WorshipPadState Function(WorshipPadState) change) {
    final next = change(_pad);
    if (next == _pad) return;
    final bridge = _padBridge;
    if (bridge != null) pushPadChanges(bridge, _pad, next);
    setState(() => _pad = next);
    _syncStage();
  }

  /// 12키 워십 패드 바 — 라이브 탭에서 곡 사이·멘트 구간을 채운다.
  Widget _padBar() => WorshipPadBar(
    state: _pad,
    onEnabled: (v) {
      HapticFeedback.selectionClick();
      _setPad((s) => s.setEnabled(v));
    },
    onKey: (k) {
      HapticFeedback.selectionClick();
      _setPad((s) => s.setKey(k));
    },
    onTone: (v) => _setPad((s) => s.withTone(v)),
    onMotion: (v) => _setPad((s) => s.withMotion(v)),
    onVolume: (v) => _setPad((s) => s.withVolume(v)),
    onKeep: (v) => _setPad((s) => s.withKeepOnStop(v)),
  );

  // Si la pantalla se apaga, la app se oculta y la canción se pausa: en directo no puede pasar.
  void _keepScreenOn(bool on) =>
      _platform.invokeMethod<void>('keepScreenOn', {'on': on}).ignore();

  void _setSplit(bool on) {
    HapticFeedback.selectionClick();
    setState(() => _split = on);
    _player!.setSplit(on);
    _keepScreenOn(on);
  }

  void _setSide(Map<Stem, double> side, Stem s, double v) {
    setState(() {
      side[s] = (v * 20).round() / 20; // pasos de 5 %
      _applyGains();
    });
  }

  void _togglePlay() {
    final p = _player!;
    if (p.playing) {
      p.pause();
    } else {
      final err = p.play();
      if (err != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err)));
      }
    }
    _update();
  }

  void _pause() {
    if (_player?.playing ?? false) _player!.pause();
  }

  void _skip(int seconds) {
    final p = _player!;
    final t = p.position + Duration(seconds: seconds);
    p.seek(
      t < Duration.zero ? Duration.zero : (t > p.duration ? p.duration : t),
    );
  }

  /// Devuelve un mensaje si no se pudo.
  String? _setA() {
    if (!_lock.allows(ServiceAction.manualSeek)) return _lockedNoticeText;
    // A-B 반복을 잡으면 섹션 반복·대기 중인 점프 예약은 풀린다(같은 엔진 루프를 쓴다).
    _queue.clearLoop();
    _queue.clearPending();
    _drainQueue();
    setState(() {
      _loopA = _player!.position;
      if (_loopB != null && _loopB! <= _loopA!) _loopB = null;
    });
    _player!.setLoop(_loopA, _loopB);
    return null;
  }

  String? _setB() {
    if (!_lock.allows(ServiceAction.manualSeek)) return _lockedNoticeText;
    final now = _player!.position;
    if (_loopA == null || now <= _loopA! + const Duration(milliseconds: 200)) {
      return tr(
        'Pon antes el inicio (A)',
        'Set the start (A) first',
        '먼저 시작 지점(A)을 잡아 주세요',
      );
    }
    _queue.clearLoop();
    _queue.clearPending();
    _drainQueue();
    setState(() => _loopB = now);
    _player!
      ..setLoop(_loopA, _loopB)
      ..seek(_loopA!);
    return null;
  }

  void _clearLoop() {
    setState(() => _loopA = _loopB = null);
    _player!.clearLoop();
  }

  /// 큐가 돌려준 일(루프 해제 등)을 지금 바로 엔진에 반영한다.
  void _drainQueue() {
    final p = _player;
    if (p == null) return;
    _runQueue(p, p.position, p.playing);
  }

  void _setTempo(int pct) {
    final min = (StemPlayer.minTempo * 100).round();
    final max = (StemPlayer.maxTempo * 100).round();
    setState(() => _tempoPct = pct.clamp(min, max));
    _player!.setTempo(_tempoPct / 100);
  }

  void _setPitch(int st) {
    setState(
      () => _pitch = st.clamp(-StemPlayer.maxPitch, StemPlayer.maxPitch),
    );
    _player!.setPitch(_pitch);
  }

  void _setClick({bool? on, double? volume, bool? visual}) {
    setState(() {
      _clickOn = on ?? _clickOn;
      _visualOn = visual ?? _visualOn;
      _clickVol = (volume ?? _clickVol).clamp(0.1, 2.0);
    });
    _player?.setClickVolume(_clickOn ? _clickVol : 0);
  }

  /// Pone la cuadrícula de pulsos: clic, metrónomo visual y cuadros de acordes.
  void _useGrid(BeatGrid b) {
    // El clic solo vale para canciones separadas (las de 4/6 pistas con metrónomo).
    if (!(_player?.multitrack ?? false)) {
      _player?.setClicks(b.beats, b.downbeats);
      _player?.setClickVolume(_clickOn ? _clickVol : 0);
    }
    setState(() {
      _beats = b;
      _barChords = null;
      _shownRow = -2;
      // 마디로 찍어 둔 마커와 되돌리기 기록을 새 타임라인에 맞춘다.
      _sections.setGrid(b);
      _queue.setBook(_sections.book, grid: b);
    });
    _syncStage();
  }

  /// 섹션 마커 바: 박자 상태 안내와 함께 지금 책을 보여 준다.
  Widget _sectionBar() {
    final b = _beats;
    final String status;
    if (!_sections.loaded) {
      status = tr(
        'Cargando las marcas guardadas…',
        'Loading saved marks…',
        '저장된 마커 불러오는 중…',
      );
    } else if (b != null && (b.bars.isNotEmpty || b.beats.isNotEmpty)) {
      status = b.bars.isNotEmpty
          ? tr(
              'Toca y se pega al primer tiempo del compás más cercano',
              'Taps snap to the nearest bar downbeat',
              '누르면 가장 가까운 마디 첫 박에 붙어요',
            )
          : tr(
              'Toca y se pega al pulso más cercano',
              'Taps snap to the nearest beat',
              '누르면 가장 가까운 박에 붙어요',
            );
    } else if (b != null) {
      status = _sectionNoGrid;
    } else if (_beatsError != null) {
      status = _sectionNoGrid;
    } else {
      status = tr('Calculando los pulsos…', 'Finding the beat…', '박자 계산 중…');
    }
    return SectionMarkerBar(
      book: _sections.book,
      enabled: _sections.loaded && _lock.allows(ServiceAction.addMarker),
      position: _pos,
      status: status,
      onAdd: _addSection,
      onSeek: _seekSection,
      onDelete: _deleteSection,
      onRename: _renameSection,
      onUndo: _sections.canUndo ? _undoSection : null,
    );
  }

  String get _sectionNoGrid => tr(
    'Sin pulsos: se marca la hora exacta en que tocas',
    'No beat grid: marks the exact time you tap',
    '박자 없음 · 누른 시각 그대로 찍어요',
  );

  /// 재생 중 버튼 한 번: 지금 위치에 섹션 마커를 찍어 sections.json에 저장한다.
  /// 박자가 있으면 가까운 마디 첫 박(없으면 박)으로 스냅된 결과가 돌아온다.
  void _addSection(SectionType type) {
    final p = _player;
    if (p == null) return;
    if (!_allow(ServiceAction.addMarker)) return;
    final res = _sections.add(
      type,
      p.position.inMicroseconds / 1e6,
      grid: _beats,
    );
    if (res == null) return; // 아직 sections.json을 읽는 중
    if (!res.added) {
      // 같은 자리에 같은 섹션이 이미 있다(두 번 눌림).
      HapticFeedback.selectionClick();
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _queue.setBook(_sections.book, grid: _beats));
    _saveSections();
    _syncStage();
  }

  void _undoSection() {
    if (!_allow(ServiceAction.undoMarker)) return;
    if (!_sections.undo()) return;
    HapticFeedback.selectionClick();
    setState(() => _queue.setBook(_sections.book, grid: _beats));
    _saveSections();
    _syncStage();
  }

  void _deleteSection(SectionMarker m) {
    if (!_allow(ServiceAction.deleteMarker)) return;
    if (!_sections.remove(m)) return;
    HapticFeedback.selectionClick();
    setState(() => _queue.setBook(_sections.book, grid: _beats));
    _saveSections();
    _syncStage();
  }

  void _renameSection(SectionMarker m, String label) {
    if (!_allow(ServiceAction.renameMarker)) return;
    if (!_sections.rename(m, label)) return;
    setState(() => _queue.setBook(_sections.book, grid: _beats));
    _saveSections();
    _syncStage();
  }

  /// 마커를 누르면 그 시작 시각으로 바로 이동한다.
  void _seekSection(SectionMarker m) {
    final p = _player;
    if (p == null) return;
    if (!_allow(ServiceAction.manualSeek)) return;
    HapticFeedback.selectionClick();
    final t = Duration(microseconds: (m.startSec * 1e6).round());
    p.seek(
      t < Duration.zero ? Duration.zero : (t > p.duration ? p.duration : t),
    );
    _update();
  }

  void _saveSections() {
    // 저장은 차례차례: 빠르게 두 번 찍어도 나중 상태가 먼저 쓰인 것을 덮지 않는다.
    final dir = _dir;
    final partner = _pairDir;
    final book = _sections.book;
    _sectionSaving = _sectionSaving
        .then((_) async {
          await book.save(dir);
          // AR/MR 짝이 있으면 같은 섹션 마커를 짝 폴더에도 반영한다.
          if (partner != null) {
            SongPairStore.mirrorSharedFile(dir, partner, SectionBook.fileName);
          }
        })
        .catchError((Object e) {
          if (mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    tr(
                      'No se pudieron guardar las marcas de sección: $e',
                      'Couldn\'t save the section marks: $e',
                      '섹션 마커를 저장하지 못했어요: $e',
                    ),
                  ),
                ),
              );
          }
        });
  }

  /// «Marca el 1»: un toque en el primer pulso de un compás. Con 3 que cuadren se pone el
  /// compás desde el primero hasta la marca siguiente; más toques lo afinan.
  void _tapOne(VoidCallback refresh) {
    final grid = _beats, p = _player;
    if (grid == null || p == null) return;
    final sec = p.position.inMicroseconds / 1e6;
    // Más de 6 s sin tocar (o se saltó atrás): se empieza de nuevo.
    if (_taps.isNotEmpty && (sec < _taps.last || sec - _taps.last > 6)) {
      _taps.clear();
    }
    _taps.add(sec);
    HapticFeedback.lightImpact();
    if (_taps.length < 3) {
      _tapMsg = tr(
        '${_taps.length} de 3… sigue tocando en cada 1',
        '${_taps.length} of 3… keep tapping on every 1',
        '3번 중 ${_taps.length}번… 1박마다 계속 탭하세요',
      );
    } else {
      final mark = grid.markFromTaps(_taps);
      if (mark == null) {
        _taps.clear();
        _tapMsg = tr(
          'Los toques no cuadran; vuelve a empezar en un 1',
          'The taps don\'t line up; start again on a 1',
          '박자가 맞지 않아요. 1박부터 다시 시작해 주세요',
        );
      } else {
        final marks = grid.placeMark(mark, _taps.last);
        _useGrid(grid.withMarks(marks));
        _saveMarks(marks);
        _tapMsg = tr(
          '${mark.beats} pulsos por compás desde '
              '${_fmt(Duration(microseconds: (mark.at * 1e6).round()))}',
          '${mark.beats} beats per bar from ${_fmt(Duration(microseconds: (mark.at * 1e6).round()))}',
          '${_fmt(Duration(microseconds: (mark.at * 1e6).round()))}부터 한 마디에 ${mark.beats}박',
        );
      }
    }
    refresh();
  }

  void _saveMarks(List<MeterMark> marks) {
    BeatGrid.saveMarks(_dir, marks).catchError((Object e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                tr(
                  'No se pudieron guardar las marcas: $e',
                  'Couldn\'t save the marks: $e',
                  '표시를 저장하지 못했어요: $e',
                ),
              ),
            ),
          );
      }
    });
  }

  void _clearMarks(VoidCallback refresh) {
    final grid = _beats;
    if (grid == null) return;
    _taps.clear();
    _tapMsg = tr(
      'Compases como los calculó la app',
      'Bars as the app calculated them',
      '앱이 계산한 기본 마디',
    );
    _useGrid(grid.withMarks(const []));
    _saveMarks(const []);
    refresh();
  }

  /// Pulsos por minuto que se oyen (siguen a la velocidad).
  int get _heardBpm => ((_beats?.bpm ?? 0) * _tempoPct / 100).round();

  static String _fmt(Duration d) => fmtTime(d);

  /// Tonalidad (siguiendo al Tono) y pulsos por minuto oídos, cuando ya se conocen.
  String get _songFacts {
    final key = _chords?.key;
    return [
      if (key != null) transposeChord(key.label, _pitch),
      if (_beats != null) '$_heardBpm BPM',
      if (_split) tr('Salida dividida', 'Split output', '분할 출력'),
    ].join(' · ');
  }

  String get _pitchText =>
      _pitch == 0 ? '0' : (_pitch > 0 ? '+$_pitch' : '−${-_pitch}');

  /// Hoja «¿MR o AR?» de la cabecera: guarda la elección en song.json y la pasa a
  /// Stage Mode. La sugerencia del nombre solo marca la opción inicial.
  Future<void> _changeKind() async {
    final guess = guessTrackKind(
      _title,
      vocalsMuted: _muted.contains(Stem.vocals),
    );
    final picked = await showTrackKindSheet(
      context,
      name: _title,
      initial: _kind == TrackKind.ar ? TrackKind.ar : TrackKind.mr,
      guess: guess,
      confirmLabel: tr('Guardar', 'Save', '저장'),
    );
    if (picked == null || !mounted) return;
    TrackKindStore.save(_dir, picked);
    setState(() => _kind = picked);
    _syncStage();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Tipo guardado: ${picked.label}',
              'Saved as ${picked.label}',
              '${picked.label}(으)로 표시했어요',
            ),
          ),
        ),
      );
  }

  /// AR/MR 짝 막대: 짝이 있을 때만 보이고, 버튼 한 번으로 짝 곡으로 전환한다.
  Widget _pairBar() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final name = _pairDir!.split('/').last;
    final pk = _pairKind;
    final badge = pk == null || pk == TrackKind.unknown ? '?' : pk.badge;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        key: const ValueKey('pair-card'),
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.lg),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.link_rounded, size: 20, color: cs.primary),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(
                        'Versión emparejada AR ↔ MR',
                        'Paired AR ↔ MR version',
                        'AR ↔ MR 짝 연결됨',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: cs.onSurface,
                      ),
                    ),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Spacing.sm),
              FilledButton.tonalIcon(
                key: const ValueKey('pair-switch'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(
                    Sizes.minTouchTarget,
                    Sizes.minTouchTarget,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: _swapPair,
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: Text(
                  tr('Cambiar a $badge', 'Switch to $badge', '$badge로 전환'),
                  maxLines: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 짝 곡(AR ↔ MR)으로 전환: 지금 곡을 멈추고 저장한 뒤, 짝의 플레이어를 열어
  /// 섹션·가사를 이어 쓰고 위치를 유지한다(재생 중이었으면 이어서 재생).
  /// 서비스 락 중에는 곡을 바꾸지 못한다.
  Future<void> _swapPair() async {
    final target = _pairDir;
    final old = _player;
    if (target == null || old == null) return;
    if (!_allow(ServiceAction.exitSong)) return;
    HapticFeedback.mediumImpact();
    final pos = old.position;
    final wasPlaying = old.playing;
    _saveMix();
    // 섹션·가사(공유 메타)를 지금 곡 기준으로 짝에 맞춘다.
    SongPairStore.copySharedMeta(_dir, target, overwrite: true);
    final oldDir = _dir;
    final gen = ++_loadGen;
    _boundary?.cancel();
    _boundary = null;
    _boundaryDelay = null;
    _queue.reset();
    _drainQueue();
    old.pause();
    _padBridge = null; // 브리지는 옛 플레이어 포인터를 쓴다: 닫기 전에 놓는다
    unawaited(old.dispose());

    StemPlayer? next;
    String? failure;
    try {
      next = widget.playerFactory?.call(target) ?? StemPlayer.open(target);
    } on StateError catch (e) {
      failure = e.message;
    } on Object catch (e) {
      failure = '$e';
    }
    if (next == null) {
      // 전환 실패: 원래 곡을 다시 연다.
      try {
        final back =
            widget.playerFactory?.call(oldDir) ?? StemPlayer.open(oldDir);
        _player = back;
        _padBridge = back.pad..applyAll(_pad);
        back.setSplit(_split);
        if (wasPlaying) back.play();
      } on Object catch (e) {
        _player = null;
        _error = '$failure · $e';
      }
      if (mounted) {
        setState(() {});
        _message(
          tr(
            'No se pudo cambiar a la versión emparejada: $failure',
            'Couldn\'t switch to the paired version: $failure',
            '짝 버전으로 전환하지 못했어요: $failure',
          ),
        );
      }
      return;
    }
    final p = next;
    final name = target.split('/').last;
    setState(() {
      _dir = target;
      _title = name;
      _player = p;
      _padBridge = p.pad..applyAll(_pad);
      _volume.clear();
      _muted.clear();
      _solo.clear();
      _left.clear();
      _right.clear();
      _meter.clear();
      for (final s in p.stems) {
        _volume[s] = 1;
        _meter[s] = 0;
        if (s.isCue) _right[s] = 0;
      }
      _restoreMix();
      _kind = TrackKindStore.load(
        _dir,
        name: _title,
        vocalsMuted: _muted.contains(Stem.vocals),
      );
      _loadPairInfo();
      // 곡별로 다시 읽을 것들.
      _rawChords = null;
      _chords = null;
      _chordsError = null;
      _chordsBusy = false;
      _barChords = null;
      _shownRow = -2;
      _beats = null;
      _beatsError = null;
      _beatsBusy = false;
      _sections = SectionNotebook();
      _lyrics = null;
      _lyricsError = null;
      _lineKeys = const [];
      _shownLine = -2;
      _placed = null;
      _lyricsTagMode = false;
      _lyricsUndo.clear();
      _loopA = _loopB = null;
      _dragFrac = null;
      _mixWave = null;
      _taps.clear();
      _tapMsg = null;
      _pos = Duration.zero;
      _playing = false;
    });
    p.setSplit(_split);
    if (_split) _keepScreenOn(true);
    _loadWaveform(p, gen);
    _loadBeats();
    _loadSections();
    if (!p.multitrack) _analyze();
    // 위치 이어 가기(엔진 안전 우선: 곡 길이 안으로 자른다).
    final dur = p.duration;
    p.seek(pos > dur ? dur : (pos < Duration.zero ? Duration.zero : pos));
    if (wasPlaying) {
      final err = p.play();
      if (err != null && mounted) _message(err);
    }
    _update();
    if (mounted) {
      _message(
        tr(
          'Versión cambiada: $_title',
          'Switched to $_title',
          '$_title(으)로 전환했어요',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _player;
    final t = Theme.of(context).textTheme;
    return DefaultTabController(
      length: (_player?.multitrack ?? false) ? 2 : 5,
      child: PopScope(
        // 서비스 락 중에는 시스템 뒤로가기로 곡을 나가지 못한다.
        canPop: !_lock.locked,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _lock.locked) _noticeLocked();
        },
        child: Scaffold(
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                  child: Row(
                    children: [
                      BackButton(
                        onPressed: () {
                          if (!_allow(ServiceAction.exitSong)) return;
                          Navigator.of(context).maybePop();
                        },
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Flexible(
                                  child: Semantics(
                                    header: true,
                                    child: Text(
                                      _title,
                                      style: t.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                      maxLines: 2,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                // 한 번 탭해서 MR ↔ AR 변경 (48 dp 터치 영역).
                                TrackKindBadge(
                                  key: const ValueKey('mixer-kind-badge'),
                                  kind: _kind,
                                  onTap: _changeKind,
                                ),
                              ],
                            ),
                            if (_songFacts.isNotEmpty)
                              Text(
                                _songFacts,
                                style: t.bodySmall?.copyWith(
                                  color: Palette.muted,
                                  fontFeatures: Palette.tabular,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (p != null)
                        ValueListenableBuilder(
                          valueListenable: Export.busy,
                          builder: (context, busy, _) => IconButton(
                            tooltip: busy
                                ? tr('Exportando', 'Exporting', '내보내는 중')
                                : tr('Exportar', 'Export', '내보내기'),
                            onPressed: busy
                                ? null
                                : () => _sheet(context, _exportSheet),
                            icon: busy
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.file_download_outlined),
                          ),
                        ),
                      if (p != null && !p.multitrack)
                        IconButton(
                          tooltip: tr(
                            'Opciones de letra y acordes',
                            'Lyrics and chord options',
                            '가사·코드 옵션',
                          ),
                          onPressed: () => _sheet(context, _optionsSheet),
                          icon: const Icon(Icons.tune_rounded),
                        ),
                    ],
                  ),
                ),
                if (p == null)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      tr(
                        'No se pudieron abrir las pistas: ${_error ?? ''}',
                        'Couldn\'t open the stems: ${_error ?? ''}',
                        '트랙을 열지 못했어요: ${_error ?? ''}',
                      ),
                      style: TextStyle(color: Palette.danger),
                    ),
                  )
                else ...[
                  if (_pairDir != null) _pairBar(),
                  if (_visualOn && _beats != null && !p.multitrack)
                    _visualBeat(),
                  _Tabs(multitrack: p.multitrack),
                  Expanded(
                    // En «En vivo» (la última) el dedo mueve volúmenes: no cambia de pestaña.
                    child: Builder(
                      builder: (context) {
                        final tabs = DefaultTabController.of(context);
                        return ListenableBuilder(
                          listenable: tabs,
                          builder: (context, _) => TabBarView(
                            physics: tabs.index == tabs.length - 1
                                ? const NeverScrollableScrollPhysics()
                                : null,
                            children: [
                              if (p.multitrack) _trackList() else _mixTab(),
                              if (!p.multitrack) ...[
                                _lyricsTab(),
                                _chordsTab(),
                                _diagramsTab(),
                              ],
                              _liveTab(),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  _transport(context, p),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Mezcla de una secuencia: una fila por pista con solo, silencio y volumen.
  Widget _trackList() {
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Palette.muted, fontFeatures: Palette.tabular);
    Widget toggle(
      Stem s,
      String letter,
      String name,
      bool on,
      VoidCallback f,
    ) => Padding(
      padding: const EdgeInsets.only(left: 8),
      child: IconButton.filledTonal(
        tooltip: '$name ${s.label}',
        isSelected: on,
        style: IconButton.styleFrom(
          backgroundColor: on ? Palette.of(s) : Palette.raised,
          foregroundColor: on ? Palette.onFill : Palette.text,
          fixedSize: const Size(48, 48),
        ),
        onPressed: f,
        icon: Text(letter, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      children: [
        _presetBar(),
        _sectionBar(),
        for (final s in _player!.stems) ...[
          Row(
            children: [
              Icon(_iconOf(s), size: 20, color: Palette.of(s)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.label),
                    Text('${(_volume[s]! * 100).round()} %', style: muted),
                  ],
                ),
              ),
              toggle(
                s,
                'S',
                tr('Solo', 'Solo', '솔로'),
                _solo.contains(s),
                () => _toggleSolo(s),
              ),
              toggle(
                s,
                'M',
                tr('Silenciar', 'Mute', '음소거'),
                !_audible(s),
                () => _toggleMute(s),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: s.label,
                  child: Slider(
                    max: 2,
                    value: _volume[s]!,
                    activeColor: Palette.of(s),
                    semanticFormatterCallback: (x) => '${(x * 100).round()} %',
                    onChanged: (v) => _setVolume(s, v),
                  ),
                ),
              ),
              _resetButton(s.label, _volume[s]!, (v) => _setVolume(s, v)),
            ],
          ),
        ],
      ],
    );
  }

  Widget _mixTab() {
    final rows = _stemRows;
    var order = 0;
    return Column(
      children: [
        _presetBar(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(
              children: [
                for (final (r, row) in rows.indexed) ...[
                  if (r > 0) const SizedBox(height: 8),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, s) in row.indexed) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: _StemColumn(
                              stem: s,
                              state: _state(s),
                              volume: _volume[s]!,
                              level: _meter[s]!,
                              adjusting: _adjusting == s,
                              sortKey: (order++).toDouble(),
                              onTap: () => _toggleMute(s),
                              onSolo: () => _toggleSolo(s),
                              onVolume: (v) => _setVolume(s, v),
                              onAdjusting: (on) => setState(() {
                                _adjusting = on ? s : null;
                                _dragHeight = _toFrac(_volume[s]!);
                              }),
                              onDrag: (d) {
                                _dragHeight = (_dragHeight + d).clamp(0.0, 1.0);
                                _setVolume(s, _fromFrac(_dragHeight));
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Pestaña En vivo: un deslizador por pista; con salida dividida, dos: izquierda =
  /// auriculares (con metrónomo), derecha = público (nunca con clic).
  Widget _liveTab() {
    final t = Theme.of(context).textTheme;
    final muted = t.bodySmall?.copyWith(color: Palette.muted);
    Widget slider(
      String label,
      double v,
      Color color,
      ValueChanged<double> onChanged,
    ) => Semantics(
      label: label,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          tickMarkShape: SliderTickMarkShape.noTickMark,
          activeTrackColor: color,
          thumbColor: color,
          trackHeight: 8,
        ),
        child: Slider(
          max: 2,
          divisions: 40,
          value: v,
          label: '${(v * 100).round()} %',
          semanticFormatterCallback: (x) => '${(x * 100).round()} %',
          // 48 dp de alto táctil.
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
          onChanged: onChanged,
        ),
      ),
    );
    Widget side(Stem s, Map<Stem, double> levels, String name, String short) {
      final v = levels[s] ?? 1;
      // El público de clic y guía vuelve a 0, nunca a 100.
      final start = s.isCue && identical(levels, _right) ? 0.0 : 1.0;
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            slider(
              '${s.label}, $name',
              v,
              Palette.of(s),
              (x) => _setSide(levels, s, x),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: ExcludeSemantics(
                    child: Text('$short ${(v * 100).round()} %', style: muted),
                  ),
                ),
                _resetButton(
                  '${s.label}, $name',
                  v,
                  (x) => _setSide(levels, s, x),
                  start: start,
                ),
              ],
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('stage-mode-enter'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(
                    Sizes.minTouchTarget,
                    Sizes.minTouchTarget,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: _openStageMode,
                icon: const Icon(Icons.slideshow_rounded, size: 22),
                label: Text(
                  tr('Modo escenario', 'Stage Mode', '무대 모드'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ServiceLockButton(
              key: const ValueKey('mixer-lock'),
              locked: _lock.locked,
              onLock: _lockService,
              onUnlockRequested: _confirmUnlock,
            ),
          ],
        ),
        const SizedBox(height: 6),
        _sectionBar(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Salida dividida', 'Split output', '분할 출력')),
          subtitle: Text(
            _split && _playing
                ? tr(
                    'Pausa para desactivarla',
                    'Pause to turn it off',
                    '끄려면 일시정지',
                  )
                : tr(
                    'Izquierda: tus auriculares. Derecha: público, en mono y sin clic.',
                    'Left: your headphones. Right: audience, mono and no click.',
                    '왼쪽: 내 이어폰. 오른쪽: 회중, 모노, 클릭 없음.',
                  ),
            style: muted,
          ),
          value: _split,
          // Quitarla sonando mandaría el clic al público.
          onChanged: _split && _playing ? null : _setSplit,
        ),
        if (!_player!.multitrack)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Metrónomo', 'Metronome', '메트로놈')),
            subtitle: Text(
              _beatsError ??
                  (_beats == null
                      ? tr(
                          'Calculando pulsos…',
                          'Finding the beat…',
                          '박자 계산 중…',
                        )
                      : _split
                      ? tr(
                          'Solo en tus auriculares',
                          'Headphones only',
                          '내 이어폰에서만',
                        )
                      : tr(
                          'Suena en los dos lados',
                          'Plays on both sides',
                          '양쪽 모두에서 들려요',
                        )),
              style: muted,
            ),
            value: _clickOn && _beats != null,
            onChanged: _beats == null ? null : (v) => _setClick(on: v),
          ),
        if (_clickOn && _beats != null)
          Row(
            children: [
              Expanded(
                child: Slider(
                  min: 0.1,
                  max: 2,
                  value: _clickVol,
                  label: '${(_clickVol * 100).round()} %',
                  divisions: 19,
                  onChanged: (v) => _setClick(volume: v),
                ),
              ),
              _resetButton(
                tr('Metrónomo', 'Metronome', '메트로놈'),
                _clickVol,
                (v) => _setClick(volume: v),
              ),
            ],
          ),
        const SizedBox(height: 8),
        const Divider(),
        _padBar(),
        const SizedBox(height: 8),
        for (final s in _stemRows.expand((r) => r)) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(_iconOf(s), size: 20, color: Palette.of(s)),
              const SizedBox(width: 8),
              Expanded(child: Text(s.label)),
              Text(
                !_audible(s)
                    ? tr('Silenciada en Mezcla', 'Muted in Mix', '믹스에서 음소거됨')
                    : _split
                    ? ''
                    : '${(_volume[s]! * 100).round()} %',
                style: muted?.copyWith(fontFeatures: Palette.tabular),
              ),
            ],
          ),
          if (_split)
            Row(
              children: [
                side(
                  s,
                  _left,
                  tr('auriculares', 'headphones', '이어폰'),
                  tr('Auriculares', 'Phones', '이어폰'),
                ),
                side(
                  s,
                  _right,
                  tr('público', 'audience', '회중'),
                  tr('Público', 'Audience', '회중'),
                ),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: slider(
                    s.label,
                    _volume[s]!,
                    Palette.of(s),
                    (x) => _setVolume(s, x),
                  ),
                ),
                _resetButton(s.label, _volume[s]!, (v) => _setVolume(s, v)),
              ],
            ),
        ],
      ],
    );
  }

  Widget _pills() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
    child: Column(
      children: [
        for (final row in _stemRows)
          Row(
            children: [
              for (final (i, s) in row.indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _StemPill(
                    stem: s,
                    state: _state(s),
                    onTap: () => _toggleMute(s),
                    onSolo: () => _toggleSolo(s),
                  ),
                ),
              ],
            ],
          ),
      ],
    ),
  );

  static const _cellH = 64.0, _cellGap = 8.0, _cellMinW = 76.0;
  static const _beatMinW = 40.0, _beatGap = 4.0, _barGap = 14.0;

  /// Pestaña Acordes: el que suena en grande y una cuadrícula con un cuadro por cambio de acorde
  /// (cuando haya pulsos, será un cuadro por compás). Tocar un cuadro lleva la canción ahí.
  /// Mientras no hay acordes que enseñar (calculando, error o canción sin armonía),
  /// lo que se ve en Acordes y Diagramas; null cuando ya están.
  Widget? _chordsStatus() {
    final t = Theme.of(context).textTheme;
    final chart = _chords;
    Widget? body;
    if (_chordsError != null) {
      body = _tabMessage(
        Icons.error_outline,
        tr(
          'No se pudieron reconocer los acordes',
          'Couldn\'t recognize the chords',
          '코드를 인식하지 못했어요',
        ),
        _chordsError!,
      );
    } else if (chart == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 48),
          child: ValueListenableBuilder<double>(
            valueListenable: _chordsProgress,
            builder: (context, v, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr(
                    'Escuchando la armonía…',
                    'Listening to the harmony…',
                    '화성을 듣는 중…',
                  ),
                  style: t.titleMedium,
                ),
                const SizedBox(height: 12),
                Semantics(
                  label: tr(
                    'Reconociendo acordes',
                    'Recognizing chords',
                    '코드 인식 중',
                  ),
                  value: '${(v * 100).round()} %',
                  child: LinearProgressIndicator(value: v > 0 ? v : null),
                ),
                const SizedBox(height: 8),
                Text(
                  tr(
                    'Solo la primera vez.',
                    'Only the first time.',
                    '처음 한 번만 계산해요.',
                  ),
                  textAlign: TextAlign.center,
                  style: t.bodySmall?.copyWith(color: Palette.muted),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (chart.isEmpty) {
      body = _tabMessage(
        Icons.music_off_outlined,
        tr('No se oyen acordes', 'No chords heard', '코드가 들리지 않아요'),
        tr(
          'En el bajo y los otros instrumentos no hay armonía clara.',
          'There\'s no clear harmony in the bass and other instruments.',
          '베이스와 그 외 악기에서 뚜렷한 화성이 들리지 않아요.',
        ),
      );
    }
    return body;
  }

  Widget _chordsTab() {
    return Column(
      children: [
        _pills(),
        Expanded(child: _chordsStatus() ?? _chordGrid(_chords!)),
      ],
    );
  }

  Widget _diagramsTab() {
    return Column(
      children: [
        _pills(),
        Expanded(child: _chordsStatus() ?? _diagrams(_chords!)),
      ],
    );
  }

  Widget _instrumentPicker(VoidCallback refresh) => SegmentedButton<Instrument>(
    showSelectedIcon: false,
    segments: [
      for (final i in Instrument.values)
        ButtonSegment(value: i, label: Text(i.label)),
    ],
    selected: {_instrument},
    onSelectionChanged: (v) {
      setState(() => _instrument = v.first);
      refresh();
    },
  );

  /// Posición elegida de [name] (tocar un diagrama pasa a la siguiente variante).
  ({ChordResolution? res, int index}) _shapeOf(String name) {
    final res = resolveChord(name, _instrument);
    if (res == null || !res.available) return (res: res, index: 0);
    final i = (_variant['${_instrument.name}|$name'] ?? 0) % res.shapes.length;
    return (res: res, index: i);
  }

  void _nextVariant(String name) {
    final res = resolveChord(name, _instrument);
    if (res == null || res.shapes.length < 2) return;
    final k = '${_instrument.name}|$name';
    setState(() => _variant[k] = ((_variant[k] ?? 0) + 1) % res.shapes.length);
  }

  Widget _diagrams(ChordChart chart) {
    final t = Theme.of(context).textTheme;
    final sec = _pos.inMicroseconds / 1e6;
    final ci = chart.indexAt(sec);
    var next = ci + 1;
    while (next < chart.chords.length && chart.chords[next].isNone) {
      next++;
    }
    final playing = ci >= 0 && !chart.chords[ci].isNone
        ? _chordName(chart.chords[ci])
        : null;
    final upcoming = next < chart.chords.length
        ? _chordName(chart.chords[next])
        : null;
    // En un silencio (o antes de empezar) arriba va el acorde que viene.
    final cur = playing ?? upcoming;
    final nextName = playing == null ? null : upcoming;
    // Acordes de la canción, sin repetir, en el orden en que aparecen.
    final song = <String>{
      for (final c in chart.chords)
        if (!c.isNone) _chordName(c),
    }.toList();
    final piano = _instrument.isKeyboard;

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth - 24;
        final heroW = piano ? w : w * 0.4;
        final nextW = piano ? w * 0.42 : w * 0.3;
        // Cada tarjeta lleva 8 + 8 de margen y 2 + 2 de borde.
        final smallW = piano ? (w - 12) / 2 - 20 : (w - 36) / 4 - 20;
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 16),
          children: [
            if (piano)
              // El teclado ocupa todo el ancho: el que viene va arriba, junto al nombre,
              // para que se vea sin desplazar (debajo lo tapa el transporte).
              _shapeCard(
                cur,
                width: heroW,
                hero: true,
                aside: nextName == null
                    ? null
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            tr('Después', 'Next', '다음'),
                            style: t.labelLarge?.copyWith(color: Palette.muted),
                          ),
                          _shapeCard(nextName, width: nextW, dim: true),
                        ],
                      ),
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _shapeCard(cur, width: heroW, hero: true)),
                  const SizedBox(width: 12),
                  if (nextName != null)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Después', 'Next', '다음'),
                          style: t.labelLarge?.copyWith(color: Palette.muted),
                        ),
                        const SizedBox(height: 4),
                        _shapeCard(nextName, width: nextW, dim: true),
                      ],
                    ),
                ],
              ),
            const SizedBox(height: 20),
            Text(
              tr('En esta canción', 'In this song', '이 곡에서'),
              style: t.titleSmall?.copyWith(color: Palette.muted),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final name in song)
                  _shapeCard(name, width: smallW, now: name == playing),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              piano
                  ? tr(
                      'Raya amarilla: separa las dos manos · punto amarillo: la fundamental',
                      'Yellow line: splits the two hands · yellow dot: the root',
                      '노란 선: 양손 구분 · 노란 점: 근음',
                    )
                  : _instrument == Instrument.bass
                  ? tr(
                      'La fundamental, o el bajo que pide el cifrado (C/E → E)',
                      'The root, or the bass note the chord symbol asks for (C/E → E)',
                      '근음, 또는 코드 표기가 요구하는 베이스 음 (C/E → E)',
                    )
                  : tr(
                      'X no se toca · O al aire · número = dedo · toca un diagrama para otra posición',
                      'X don\'t play · O open · number = finger · tap a diagram for another position',
                      'X = 치지 않음 · O = 개방현 · 숫자 = 손가락 · 다이어그램을 탭하면 다른 포지션',
                    ),
              style: t.bodySmall?.copyWith(color: Palette.muted),
            ),
          ],
        );
      },
    );
  }

  Widget _shapeCard(
    String? name, {
    required double width,
    bool hero = false,
    bool now = false,
    bool dim = false,
    Widget? aside,
  }) {
    final t = Theme.of(context).textTheme;
    if (name == null) {
      return SizedBox(
        height: width * 0.8,
        child: Center(
          child: Text(
            '–',
            style: t.displaySmall?.copyWith(color: Palette.faint),
          ),
        ),
      );
    }
    final (:res, :index) = _shapeOf(name);
    final entry = res != null && res.available ? res.shapes[index] : null;
    final count = res?.shapes.length ?? 0;
    final detail = [
      if (entry != null) entry.voicing.label,
      if (count > 1) '${index + 1}/$count',
      if (res != null && !res.bassMatched)
        tr('sin ese bajo', 'without that bass', '그 베이스 없이'),
    ].join(' · ');
    final nameStyle = hero
        ? t.displaySmall?.copyWith(
            color: Palette.chord,
            fontWeight: FontWeight.w700,
          )
        : t.titleMedium?.copyWith(
            color: dim ? Palette.muted : Palette.text,
            fontWeight: FontWeight.w700,
          );
    final diagram = entry == null
        ? SizedBox(
            width: width,
            height: width * 0.6,
            child: Center(
              child: Text(
                tr('Sin diagrama', 'No diagram', '다이어그램 없음'),
                style: t.bodySmall?.copyWith(color: Palette.muted),
              ),
            ),
          )
        : VoicingDiagram(
            voicing: entry.voicing,
            instrument: _instrument,
            width: width,
            rootPc: res!.chord.rootPc,
            fingers: hero || width >= 90,
          );
    // En el piano el teclado ocupa todo el ancho y lo de debajo queda bajo el
    // transporte: el detalle va arriba, con el nombre.
    final detailOnTop = hero && _instrument.isKeyboard;
    final header = [
      Text(name, style: nameStyle),
      if (hero && res != null)
        Text(
          res.qualityLabel,
          style: t.bodyMedium?.copyWith(color: Palette.muted),
        ),
      if (detailOnTop && detail.isNotEmpty)
        Text(detail, style: t.bodySmall?.copyWith(color: Palette.muted)),
    ];
    return Semantics(
      button: count > 1,
      label:
          '$name${res == null ? '' : ', ${res.qualityLabel}'}'
          '${now ? tr(', suena ahora', ', playing now', ', 지금 재생 중') : ''}'
          '${count > 1 ? tr(', posición ${index + 1} de $count', ', position ${index + 1} of $count', ', ${index + 1}/$count번째 자리') : ''}',
      onTapHint: count > 1
          ? tr('otra posición', 'another position', '다른 포지션')
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: count > 1 ? () => _nextVariant(name) : null,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          decoration: BoxDecoration(
            color: now ? Palette.raised : null,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: now ? Palette.nowCell : Colors.transparent,
              width: 2,
            ),
          ),
          child: Column(
            crossAxisAlignment: hero
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (aside == null)
                ...header
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: header,
                      ),
                    ),
                    aside,
                  ],
                ),
              const SizedBox(height: 6),
              Opacity(opacity: dim ? 0.7 : 1, child: diagram),
              if (hero && !detailOnTop && detail.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  detail,
                  style: t.bodySmall?.copyWith(color: Palette.muted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _chordLevelPicker(VoidCallback refresh) => SegmentedButton<ChordLevel>(
    showSelectedIcon: false,
    segments: [
      ButtonSegment(
        value: ChordLevel.triads,
        label: Text(tr('Sencillos', 'Simple', '기본')),
        tooltip: tr(
          'Solo mayores y menores, sin acordes de paso',
          'Only majors and minors, no passing chords',
          '메이저·마이너만, 지나가는 코드 제외',
        ),
      ),
      ButtonSegment(
        value: ChordLevel.sevenths,
        label: Text(tr('Con 7.ª', 'With 7ths', '7th 포함')),
        tooltip: tr(
          'Mayores, menores y séptimas, sin acordes de paso',
          'Majors, minors and sevenths, no passing chords',
          '메이저·마이너·세븐만, 지나가는 코드 제외',
        ),
      ),
      ButtonSegment(
        value: ChordLevel.all,
        label: Text(tr('Todos', 'All', '전체')),
        tooltip: tr(
          'Todo lo que se reconoció, también los de paso',
          'Everything that was recognized, passing chords too',
          '인식된 코드 전부, 지나가는 코드까지',
        ),
      ),
    ],
    selected: {_chordLevel},
    onSelectionChanged: (sel) {
      setState(() {
        _chordLevel = sel.first;
        final raw = _rawChords;
        if (raw != null) _chords = raw.simplified(_chordLevel);
        _barChords = null;
        _shownRow = -2;
      });
      refresh();
    },
  );

  String _chordName(ChordEvent c) =>
      c.isNone ? '–' : transposeChord(c.label, _pitch);

  Widget _chordGrid(ChordChart chart) {
    final t = Theme.of(context).textTheme;
    final sec = _pos.inMicroseconds / 1e6;
    final ci = chart.indexAt(sec);
    // Siguiente acorde con nombre (se saltan los tramos sin acorde).
    var next = ci + 1;
    while (next < chart.chords.length && chart.chords[next].isNone) {
      next++;
    }
    final playing = ci >= 0 && !chart.chords[ci].isNone
        ? chart.chords[ci]
        : null;
    final upcoming = next < chart.chords.length
        ? _chordName(chart.chords[next])
        : null;
    // En un silencio (o antes de empezar) se ve en grande el que viene.
    final curName = playing != null ? _chordName(playing) : upcoming;
    final nextName = playing != null ? upcoming : null;

    // Con pulsos, un cuadro por compás; si no, uno por cambio de acorde.
    final grid = _beats;
    final byBar = grid != null && grid.bars.isNotEmpty;
    final barChords = byBar ? (_barChords ??= grid.chordsPerBeat(chart)) : null;
    final now = byBar ? grid.barAt(sec) : ci;
    final count = byBar ? grid.bars.length : chart.chords.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
          child: Semantics(
            liveRegion: true,
            label:
                '${playing == null ? tr('Viene ${curName ?? 'nada'}', 'Next ${curName ?? 'nothing'}', '다음 ${curName ?? '없음'}') : tr('Suena $curName', 'Playing $curName', '$curName 재생 중')}'
                '${nextName == null ? '' : tr(', después $nextName', ', then $nextName', ', 다음 $nextName')}',
            excludeSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  curName ?? '–',
                  style: t.titleLarge?.copyWith(
                    color: playing == null ? Palette.muted : Palette.chord,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 14),
                if (nextName != null)
                  Flexible(
                    child: Text(
                      tr('después $nextName', 'then $nextName', '다음 $nextName'),
                      style: t.bodyMedium?.copyWith(color: Palette.muted),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: byBar
              ? _BeatDots(
                  beats: now >= 0 ? grid.bars[now].beats : 0,
                  current: grid.beatInBar(sec),
                  label: now >= 0
                      ? tr(
                          'Compás ${now + 1}',
                          'Bar ${now + 1}',
                          '${now + 1}마디',
                        )
                      : '',
                )
              : Text(
                  _beatsError != null
                      ? tr('Sin compases', 'No bars', '마디 없음')
                      : tr(
                          'Buscando los compases…',
                          'Finding the bars…',
                          '마디를 찾는 중…',
                        ),
                  style: t.bodySmall?.copyWith(color: Palette.muted),
                ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              if (byBar) {
                // Compases enteros por fila: tantos como quepan con casillas de ≥ 40 px.
                final n = grid.meter > 0 ? grid.meter : 4;
                final perRow = math.max(
                  1,
                  ((box.maxWidth - 24 + _barGap) /
                          (n * (_beatMinW + _beatGap) - _beatGap + _barGap))
                      .floor(),
                );
                _followChord(now, perRow, box.maxHeight);
                final beat = grid.beatInBar(sec);
                return GridView.builder(
                  controller: _chordScroll,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: perRow,
                    mainAxisExtent: _cellH,
                    mainAxisSpacing: _cellGap,
                    crossAxisSpacing: _barGap,
                  ),
                  itemCount: count,
                  itemBuilder: (context, i) => _BarCells(
                    bar: i,
                    slots: barChords![i],
                    beat: i == now ? beat : -1,
                    past: i < now,
                    name: _chordName,
                    onTap: (t) => _player!.seek(
                      Duration(milliseconds: (t * 1000).round()),
                    ),
                  ),
                );
              }
              final cols = math.max(
                3,
                ((box.maxWidth - 24 + _cellGap) / (_cellMinW + _cellGap))
                    .floor(),
              );
              _followChord(now, cols, box.maxHeight);
              return GridView.builder(
                controller: _chordScroll,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisExtent: _cellH,
                  mainAxisSpacing: _cellGap,
                  crossAxisSpacing: _cellGap,
                ),
                itemCount: count,
                itemBuilder: (context, i) {
                  final c = chart.chords[i];
                  final start = c.time;
                  final none = c.isNone;
                  final name = _chordName(c);
                  final time = fmtTime(
                    Duration(milliseconds: (c.time * 1000).round()),
                  );
                  return _ChordCell(
                    name: name,
                    time: time,
                    none: none,
                    state: i == now
                        ? _CellState.now
                        : (i < now ? _CellState.past : _CellState.coming),
                    onTap: () => _player!.seek(
                      Duration(milliseconds: (start * 1000).round()),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  /// Al empezar cada fila, la sube arriba del todo: debajo queda a la vista lo que viene,
  /// así nunca se llega a la última fila visible sin ver la siguiente.
  void _followChord(int now, int cols, double viewport) {
    if (now < 0) return;
    final row = now ~/ cols;
    if (row == _shownRow) return;
    _shownRow = row;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_chordScroll.hasClients) return;
      final pos = _chordScroll.position;
      final target = (row * (_cellH + _cellGap)).clamp(
        0.0,
        pos.maxScrollExtent,
      );
      if ((target - pos.pixels).abs() < 1) return;
      _chordScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  Widget _tabMessage(IconData icon, String title, String body) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 36),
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
      ),
    );
  }

  void _setLyrics(Lyrics l) => setState(() {
    _lyrics = l;
    _lineKeys = [for (final _ in l.lines) GlobalKey()];
    _shownLine = -2;
    _placed = null;
  });

  /// 사용자 가사를 바꾸고 저장한다(lyrics.json + lyrics.lrc, 짝이 있으면 미러링).
  /// [recordUndo]면 지금 가사를 되돌리기 기록에 넣는다.
  Future<void> _applyLyrics(Lyrics next, {bool recordUndo = true}) async {
    if (recordUndo && _lyrics != null) {
      _lyricsUndo.add(_lyrics!);
      if (_lyricsUndo.length > 20) _lyricsUndo.removeAt(0);
    }
    _setLyrics(next);
    _syncStage();
    final partner = _pairDir;
    final dir = _dir;
    try {
      Lyrics.saveUser(dir, next);
      if (partner != null) {
        SongPairStore.mirrorSharedFile(dir, partner, 'lyrics.json');
        SongPairStore.mirrorSharedFile(dir, partner, Lyrics.lrcFile);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                tr(
                  'No se pudo guardar la letra: $e',
                  'Couldn\'t save the lyrics: $e',
                  '가사를 저장하지 못했어요: $e',
                ),
              ),
            ),
          );
      }
    }
  }

  void _undoLyrics() {
    if (_lyricsUndo.isEmpty) return;
    final prev = _lyricsUndo.removeLast();
    HapticFeedback.selectionClick();
    unawaited(_applyLyrics(prev, recordUndo: false));
  }

  /// 선택기로 .txt / .lrc 파일을 골라 내용을 읽는다(취소하면 null).
  Future<({String name, String text})?> _pickLyricsFile() async {
    try {
      final picked = await _platform.invokeMapMethod<String, Object?>(
        'pickLyrics',
      );
      if (picked == null) return null;
      return (
        name: picked['name'] as String? ?? '',
        text: picked['text'] as String? ?? '',
      );
    } on PlatformException catch (e) {
      if (mounted) {
        _message(
          e.message ??
              tr(
                'No se pudo abrir el archivo',
                'Couldn\'t open the file',
                '파일을 열지 못했어요',
              ),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        _message(
          tr(
            'No se pudo abrir el archivo: $e',
            'Couldn\'t open the file: $e',
            '파일을 열지 못했어요: $e',
          ),
        );
      }
    }
    return null;
  }

  /// .txt / .lrc 파일을 불러와 가사로 바로 붙인다.
  Future<void> _importLyricsFile() async {
    final picked = await _pickLyricsFile();
    if (picked == null || !mounted) return;
    if (picked.text.trim().isEmpty) {
      _message(tr('El archivo está vacío', 'The file is empty', '파일이 비어 있어요'));
      return;
    }
    final parsed = Lyrics.parseAny(picked.text, length: _lyrics?.length ?? 0);
    if (parsed.lines.isEmpty) {
      _message(
        tr(
          'No se encontró letra en el archivo',
          'No lyrics found in the file',
          '파일에서 가사를 찾지 못했어요',
        ),
      );
      return;
    }
    await _applyLyrics(parsed);
    if (mounted) {
      _message(
        tr(
          'Letra cargada · ${parsed.lines.length} líneas (${picked.name})',
          'Lyrics loaded · ${parsed.lines.length} lines (${picked.name})',
          '가사를 불러왔어요 · ${parsed.lines.length}줄 (${picked.name})',
        ),
      );
    }
  }

  /// 빈 가사 화면에서 «가사 붙여넣기»: 편집기로 사용자 가사를 새로 받는다.
  Future<void> _newLyricsText() async {
    final text = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _LyricsEditor(
          initial: '',
          onImport: () async => (await _pickLyricsFile())?.text,
        ),
      ),
    );
    if (text == null || !mounted) return;
    await _submitLyricsText(text);
  }

  /// 편집기에서 받은 글을 가사로 저장한다. Whisper 가사가 있으면(헤더·.lrc가 아닌 한)
  /// 예전처럼 소리 나는 대로 박자를 맞춘다.
  Future<void> _submitLyricsText(String text, {Lyrics? original}) async {
    final base = original ?? _lyrics;
    final parsed = Lyrics.parseAny(text, length: base?.length ?? 0);
    if (parsed.lines.isEmpty) {
      _message(
        tr(
          'No hay ninguna línea de letra',
          'No lyric lines found',
          '가사 줄이 없어요',
        ),
      );
      return;
    }
    final keepHeard =
        base != null &&
        !base.isUserLyrics &&
        base.lines.isNotEmpty &&
        parsed.source != Lyrics.sourceLrc &&
        !parsed.hasSectionTags;
    try {
      if (keepHeard) {
        await Lyrics.saveManual(_dir, text);
        final edited = await Lyrics.cached(_dir);
        if (edited != null && mounted) {
          _setLyrics(edited);
          _mirrorShared('lyrics.json');
          _syncStage();
        }
        return;
      }
      await _applyLyrics(parsed);
    } catch (e) {
      if (mounted) {
        _message(
          tr('No se pudo guardar: $e', 'Couldn\'t save: $e', '저장하지 못했어요: $e'),
        );
      }
    }
  }

  /// 수동 싱크 편집기를 연다(사용자 가사 줄에 재생 위치를 하나씩 찍는다).
  Future<void> _openSyncEditor() async {
    final l = _lyrics;
    if (l == null || l.isEmpty || !l.isUserLyrics) return;
    HapticFeedback.selectionClick();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => LyricsSyncEditor(
          lyrics: l,
          position: _posNotifier,
          onChanged: (next) => _applyLyrics(next, recordUndo: false),
          onPlayPause: _togglePlay,
          onSeek: (sec) {
            final p = _player;
            if (p == null) return;
            if (!_allow(ServiceAction.manualSeek)) return;
            p.seek(_secToDuration(sec, p.duration));
            _update();
          },
          onAddSectionMarker: _addSectionMarkerFromLyric,
        ),
      ),
    );
    if (mounted) {
      _update();
      _syncStage();
    }
  }

  /// 가사 줄의 섹션 태그를 «섹션 마커»로 곡의 sections.json에 바로 찍는다.
  void _addSectionMarkerFromLyric(SectionType type, double sec) {
    if (!mounted) return;
    if (!_allow(ServiceAction.addMarker)) return;
    final res = _sections.add(type, sec, grid: _beats);
    if (res == null) return;
    HapticFeedback.mediumImpact();
    if (res.added) {
      setState(() => _queue.setBook(_sections.book, grid: _beats));
      _saveSections();
      _syncStage();
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            res.added
                ? tr(
                    'Marcado como sección de la canción',
                    'Added as a section mark',
                    '섹션 마커로 찍었어요',
                  )
                : tr(
                    'Ya hay una marca en ese lugar',
                    'There is already a mark there',
                    '그 자리에 이미 마커가 있어요',
                  ),
          ),
        ),
      );
  }

  /// 가사 한 줄의 섹션 태그(인·절·프리·후렴·브릿지·아웃)를 고른다.
  Future<void> _pickLineTag(int index) async {
    final l = _lyrics;
    if (l == null || index < 0 || index >= l.lines.length) return;
    final res = await showLyricSectionSheet(
      context,
      current: l.lines[index].section,
    );
    if (res == null || !mounted) return;
    await _applyLyrics(l.withLineSection(index, res.type));
  }

  /// «구간 자동 추천»: 반복되는 문단을 후렴(싸비)으로 추천하고 미리 보여 준다.
  /// 사용자가 «적용»을 눌러야만 태그가 붙는다(자동 덮어쓰기 없음).
  Future<void> _suggestLyricsSections() async {
    final l = _lyrics;
    if (l == null || l.isEmpty) return;
    final blocks = l.suggestSectionBlocks();
    if (blocks.isEmpty) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (_) => LyricSectionSuggestionSheet(lyrics: l, blocks: blocks),
    );
    if (ok != true || !mounted) return;
    await _applyLyrics(l.withSections(l.suggestSections(), clearOthers: true));
    if (mounted) {
      _message(
        tr(
          'Secciones marcadas como se recomendó · puedes deshacer',
          'Sections tagged as suggested · you can undo',
          '추천대로 구간 태그를 붙였어요 · 되돌리기로 취소할 수 있어요',
        ),
      );
    }
  }

  Future<void> _transcribe() async {
    setState(() {
      _lyricsBusy = true;
      _lyricsError = null;
      _lyricsProgress.value = 0;
    });
    // La transcripción tarda minutos: con notificación sigue con la pantalla apagada.
    _syncBackground();
    try {
      final l = await Lyrics.transcribe(
        _dir,
        modelPath: '${widget.modelsDir}/$lyricsModelFile',
        threads: widget.threads,
        // Puede acabar después de salir de la pantalla: el notificador ya estaría liberado.
        onProgress: (v) {
          if (mounted) _lyricsProgress.value = v;
        },
      );
      if (mounted) {
        _lyricsUndo.clear();
        _lyricsTagMode = false;
        _setLyrics(l);
        _syncStage();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _lyricsError = e is StateError ? e.message : '$e');
      }
    } finally {
      if (mounted) {
        setState(() => _lyricsBusy = false);
        _syncBackground();
      }
    }
  }

  Widget _lyricsTab() {
    final l = _lyrics;
    return Column(
      children: [
        _pills(),
        Expanded(
          child: _lyricsBusy
              ? _lyricsWorking()
              : l == null
              ? _lyricsStart()
              : l.isEmpty
              ? _lyricsEmpty()
              : _lyricsView(l),
        ),
      ],
    );
  }

  /// «가사 붙이기» 버튼 묶음: 붙여넣기 · .txt/.lrc 불러오기 (+ Whisper).
  List<Widget> _lyricsSourceButtons() => [
    FilledButton.icon(
      key: const ValueKey('lyrics-paste'),
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
      onPressed: _newLyricsText,
      icon: const Icon(Icons.content_paste_rounded),
      label: Text(tr('Pegar la letra', 'Paste lyrics', '가사 붙여넣기')),
    ),
    const SizedBox(height: 8),
    OutlinedButton.icon(
      key: const ValueKey('lyrics-import'),
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
      onPressed: _importLyricsFile,
      icon: const Icon(Icons.file_open_outlined),
      label: Text(
        tr(
          'Traer archivo (.txt · .lrc)',
          'Load a file (.txt · .lrc)',
          '파일 불러오기 (.txt · .lrc)',
        ),
      ),
    ),
  ];

  Widget _lyricsStart() {
    final t = Theme.of(context).textTheme;
    final err = _lyricsError;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
        child: Column(
          children: [
            Icon(
              err == null ? Icons.lyrics_outlined : Icons.error_outline,
              size: 40,
              color: err == null ? Palette.muted : Palette.danger,
            ),
            const SizedBox(height: 12),
            Text(
              err == null
                  ? tr('Letra de la canción', 'Song lyrics', '가사를 붙여 보세요')
                  : tr(
                      'No se pudo sacar la letra',
                      'Couldn\'t get the lyrics',
                      '가사를 뽑지 못했어요',
                    ),
              style: t.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              err ??
                  tr(
                    'Pega la letra o trae un archivo .txt / .lrc. Luego puedes marcar '
                        'la hora de cada línea mientras suena.',
                    'Paste the lyrics or bring a .txt / .lrc file. Then you can mark each line’s time while it plays.',
                    '가사를 붙여넣거나 .txt · .lrc 파일을 불러오면 가사가 붙어요. 재생하며 줄마다 시간도 찍을 수 있어요.',
                  ),
              textAlign: TextAlign.center,
              style: t.bodyMedium?.copyWith(color: Palette.muted),
            ),
            const SizedBox(height: 16),
            ..._lyricsSourceButtons(),
            const SizedBox(height: 4),
            TextButton.icon(
              key: const ValueKey('lyrics-whisper'),
              onPressed: _transcribe,
              icon: const Icon(Icons.graphic_eq_rounded, size: 18),
              label: Text(
                err == null
                    ? tr(
                        'Sacarla de la voz (IA)',
                        'Get it from the vocals (AI)',
                        'AI로 가사 뽑기 (Whisper)',
                      )
                    : tr('Reintentar', 'Retry', '다시 시도'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lyricsWorking() {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 48),
        child: ValueListenableBuilder<double>(
          valueListenable: _lyricsProgress,
          builder: (context, v, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr(
                  'Escuchando la voz…',
                  'Listening to the vocals…',
                  '보컬을 듣는 중…',
                ),
                style: t.titleMedium,
              ),
              const SizedBox(height: 12),
              Semantics(
                label: tr('Sacando la letra', 'Getting the lyrics', '가사 추출 중'),
                value: '${(v * 100).round()} %',
                child: LinearProgressIndicator(value: v > 0 ? v : null),
              ),
              const SizedBox(height: 8),
              Text(
                tr(
                  'Alrededor de un minuto; puedes seguir escuchando.',
                  'About a minute; you can keep listening.',
                  '약 1분 정도 걸려요. 그동안에도 계속 들을 수 있어요.',
                ),
                textAlign: TextAlign.center,
                style: t.bodySmall?.copyWith(color: Palette.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Whisper no oyó voz. Igual se puede pegar o traer la letra a mano.
  Widget _lyricsEmpty() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
      child: Column(
        children: [
          Icon(Icons.voice_over_off_outlined, size: 40, color: Palette.muted),
          const SizedBox(height: 12),
          Text(
            tr('No se oye letra', 'No lyrics heard', '가사가 들리지 않아요'),
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'La pista de voz está casi vacía: puede que la canción sea instrumental. '
                  'También puedes pegar la letra o traerla de un archivo.',
              'The vocal stem is almost empty: the song may be instrumental. You can also paste the lyrics or bring a file.',
              '보컬 트랙이 거의 비어 있어요. 연주곡일 수 있어요. 가사를 직접 붙여넣거나 파일로 불러와도 돼요.',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Palette.muted),
          ),
          const SizedBox(height: 16),
          ..._lyricsSourceButtons(),
          const SizedBox(height: 4),
          TextButton(
            onPressed: _transcribe,
            child: Text(tr('Volver a intentarlo', 'Try again', '다시 해 보기')),
          ),
        ],
      ),
    ),
  );

  /// Editor de la letra: el texto actual, un verso por línea. Al guardar, si la letra
  /// vino de la voz, se alinea con lo oído para que cada palabra siga a su tiempo.
  Future<void> _editLyrics(Lyrics l) async {
    final text = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _LyricsEditor(
          initial: l.lines.map((x) => x.text).join('\n'),
          onImport: () async => (await _pickLyricsFile())?.text,
        ),
      ),
    );
    if (text == null || !mounted) return;
    await _submitLyricsText(text, original: l);
  }

  Future<void> _restoreLyrics() async {
    final l = await Lyrics.restoreHeard(_dir);
    if (l != null && mounted) {
      _lyricsUndo.clear();
      _lyricsTagMode = false;
      _setLyrics(l);
      _syncStage();
    }
  }

  List<List<PlacedChord>>? _chordsOnLyrics(Lyrics l) {
    final chart = _chords;
    if (chart == null || chart.isEmpty) return null;
    if (!l.hasTiming) return null;
    final c = _placed;
    if (c != null && identical(c.$1, l) && identical(c.$2, chart)) return c.$3;
    final placed = l.placeChords(chart);
    _placed = (l, chart, placed);
    return placed;
  }

  Widget _lyricsView(Lyrics l) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final sec = _pos.inMicroseconds / 1e6;
    final timed = l.hasTiming;
    final now = timed ? l.lineAt(sec) : -1;
    final placed = _chordsOnLyrics(l);
    if (now >= 0) _followLine(now);
    final wordStyle = t.titleMedium?.copyWith(height: 1.25);
    final chordStyle = t.labelLarge?.copyWith(
      color: Palette.chord,
      fontWeight: FontWeight.w700,
    );
    Widget action(
      Key key,
      IconData icon,
      String label,
      VoidCallback onPressed,
    ) => OutlinedButton.icon(
      key: key,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(Sizes.minTouchTarget, Sizes.minTouchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              action(
                const ValueKey('lyrics-edit'),
                Icons.edit_note_rounded,
                tr('Editar · pegar', 'Edit · paste', '가사 고치기·붙여넣기'),
                () => _editLyrics(l),
              ),
              action(
                const ValueKey('lyrics-import-file'),
                Icons.file_open_outlined,
                tr('Archivo', 'File', '파일 불러오기'),
                _importLyricsFile,
              ),
              if (l.isUserLyrics)
                action(
                  const ValueKey('lyrics-sync'),
                  Icons.touch_app_outlined,
                  tr('Sincronizar', 'Manual sync', '수동 싱크'),
                  _openSyncEditor,
                ),
              action(
                const ValueKey('lyrics-suggest'),
                Icons.auto_awesome_outlined,
                tr('Sugerir secciones', 'Suggest sections', '구간 자동 추천'),
                _suggestLyricsSections,
              ),
              ChoiceChip(
                key: const ValueKey('lyrics-tag-mode'),
                label: Text(tr('Etiquetas', 'Section tags', '섹션 태그')),
                selected: _lyricsTagMode,
                onSelected: (v) => setState(() => _lyricsTagMode = v),
              ),
              IconButton(
                key: const ValueKey('lyrics-undo'),
                tooltip: tr('Deshacer', 'Undo', '되돌리기'),
                onPressed: _lyricsUndo.isEmpty ? null : _undoLyrics,
                icon: const Icon(Icons.undo_rounded),
              ),
            ],
          ),
          if (_lyricsTagMode)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Text(
                tr(
                  'Toca una línea para poner o quitar su etiqueta (인·절·프리·후렴·브릿지·아웃).',
                  'Tap a line to set or remove its tag (Intro·Verse·Pre·Chorus·Bridge·Outro).',
                  '줄을 누르면 섹션 태그(인·절·프리·후렴·브릿지·아웃)를 붙이거나 바꿀 수 있어요.',
                ),
                key: const ValueKey('lyrics-tag-hint'),
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            )
          else
            const SizedBox(height: 6),
          for (final (i, line) in l.lines.indexed)
            _lyricLine(
              key: _lineKeys[i],
              index: i,
              line: line,
              chords: placed?[i] ?? const [],
              state: !timed ? 1 : (i < now ? -1 : (i == now ? 0 : 1)),
              sec: sec,
              wordStyle: wordStyle,
              chordStyle: chordStyle,
              tagMode: _lyricsTagMode,
              onTap: _lyricsTagMode ? () => _pickLineTag(i) : null,
            ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              l.isUserLyrics
                  ? (timed
                        ? tr(
                            'Horas marcadas a mano o traídas de un .lrc.',
                            'Times set by hand or brought from a .lrc.',
                            '직접 찍었거나 .lrc에서 가져온 시간이에요.',
                          )
                        : tr(
                            'Letra sin horas. Con «Sincronizar» marcas cada línea mientras suena.',
                            'Lyrics without times. With “Manual sync” you mark each line while it plays.',
                            '시간이 없는 가사예요. 「수동 싱크」로 재생하며 줄마다 시간을 찍어 보세요.',
                          ))
                  : (l.manual
                        ? tr(
                            'Corregida a mano; los tiempos salen de la voz.',
                            'Edited by hand; timings come from the vocals.',
                            '직접 고친 가사예요. 박자는 보컬에서 뽑아요.',
                          )
                        : tr(
                            'Sacada de la voz: puede tener errores.',
                            'Taken from the vocals: may contain mistakes.',
                            '보컬에서 뽑은 가사예요. 틀린 부분이 있을 수 있어요.',
                          )),
              key: const ValueKey('lyrics-note'),
              style: t.bodySmall?.copyWith(color: Palette.muted),
            ),
          ),
          if (l.manual && !l.isUserLyrics) ...[
            const SizedBox(height: 4),
            TextButton(
              onPressed: _restoreLyrics,
              child: Text(
                tr(
                  'Volver a la de la voz',
                  'Restore the vocal version',
                  '보컬 추출본으로 되돌리기',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 가사 한 줄의 섹션 태그 칩. 편집 모드에서는 태그가 없어도 «+ 태그»가 보인다.
  Widget _lineTagChip(int index, SectionType? section, bool tagMode) {
    final cs = Theme.of(context).colorScheme;
    final label = section == null
        ? tr('+ Etiqueta', '+ Tag', '+ 태그')
        : section.label;
    return Container(
      key: ValueKey('lyric-tag-$index'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: section != null ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Radii.full),
        border: tagMode && section == null
            ? Border.all(color: cs.outlineVariant)
            : null,
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: section != null ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  /// Una línea: palabras en fila (bajan si no caben) con su acorde encima.
  /// [state]: -1 ya cantada, 0 la que suena, 1 por venir.
  Widget _lyricLine({
    required Key key,
    required int index,
    required LyricLine line,
    required List<PlacedChord> chords,
    required int state,
    required double sec,
    required TextStyle? wordStyle,
    required TextStyle? chordStyle,
    required bool tagMode,
    VoidCallback? onTap,
  }) {
    final byWord = {for (final c in chords) c.word: c.chord};
    Color colorOf(LyricWord w) => switch (state) {
      0 => w.time <= sec ? Palette.text : Palette.muted,
      -1 => Palette.faint,
      _ => Palette.muted,
    };
    final names = [for (final c in chords) _chordName(c.chord)].join(', ');
    final words = Wrap(
      spacing: 6,
      runSpacing: 2,
      children: [
        for (final (i, w) in line.words.indexed)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (chords.isNotEmpty)
                Text(
                  byWord[i] == null ? ' ' : _chordName(byWord[i]!),
                  style: chordStyle,
                ),
              Text(
                w.text,
                style: wordStyle?.copyWith(
                  color: colorOf(w),
                  fontWeight: state == 0 ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
      ],
    );
    return Semantics(
      key: key,
      button: true,
      label:
          '${line.text}${names.isEmpty ? '' : tr('. Acordes: $names', '. Chords: $names', '. 코드: $names')}',
      onTapHint: tagMode
          ? tr('poner etiqueta', 'set tag', '섹션 태그 붙이기')
          : tr('ir a esta línea', 'go to this line', '이 가사로 이동'),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap:
            onTap ??
            () => _player?.seek(
              Duration(
                milliseconds: (math.max(0, line.start - 0.3) * 1000).round(),
              ),
            ),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          decoration: BoxDecoration(
            color: state == 0 ? Palette.raised : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: line.section != null || tagMode
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: _lineTagChip(index, line.section, tagMode),
                    ),
                    words,
                  ],
                )
              : words,
        ),
      ),
    );
  }

  /// Lleva la línea que suena a la cuarta parte de arriba: debajo se ve lo que viene.
  void _followLine(int now) {
    if (now < 0 || now == _shownLine) return;
    _shownLine = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = now < _lineKeys.length ? _lineKeys[now].currentContext : null;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.25,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  Widget _transport(BuildContext context, StemPlayer p) {
    final total = p.duration.inMicroseconds;
    double frac(Duration? d) =>
        d == null || total <= 0 ? -1 : d.inMicroseconds / total;
    final cursor = _dragFrac ?? frac(_pos).clamp(0.0, 1.0);
    final shown = Duration(microseconds: (cursor * total).round());
    final tabular = Theme.of(context).textTheme.bodySmall
        ?.copyWith(fontFeatures: Palette.tabular, color: Palette.muted);
    final loopOn = _loopA != null;
    void seekTo(double f) {
      p.seek(Duration(microseconds: (f.clamp(0.0, 1.0) * total).round()));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            slider: true,
            label: tr('Posición', 'Position', '위치'),
            value: tr(
              '${_fmt(shown)} de ${_fmt(p.duration)}',
              '${_fmt(shown)} of ${_fmt(p.duration)}',
              '${_fmt(shown)} / ${_fmt(p.duration)}',
            ),
            increasedValue: _fmt(shown + const Duration(seconds: 5)),
            decreasedValue: _fmt(shown - const Duration(seconds: 5)),
            onIncrease: () => _skip(5),
            onDecrease: () => _skip(-5),
            child: LayoutBuilder(
              builder: (context, box) {
                double at(Offset o) => o.dx / box.maxWidth;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => seekTo(at(d.localPosition)),
                  onHorizontalDragStart: (d) => setState(
                    () => _dragFrac = at(d.localPosition).clamp(0, 1),
                  ),
                  onHorizontalDragUpdate: (d) => setState(
                    () => _dragFrac = at(d.localPosition).clamp(0, 1),
                  ),
                  onHorizontalDragEnd: (_) {
                    seekTo(_dragFrac ?? cursor);
                    setState(() => _dragFrac = null);
                  },
                  child: SizedBox(
                    height: 32,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _MixWavePainter(
                        wave: _mixWave,
                        cursor: cursor,
                        loopA: frac(_loopA),
                        loopB: frac(_loopB),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: Row(
              children: [
                Text(_fmt(shown), style: tabular),
                const Spacer(),
                Text('−${_fmt(p.duration - shown)}', style: tabular),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: tr('Atrás 5 segundos', 'Back 5 seconds', '5초 뒤로'),
                iconSize: 26,
                style: IconButton.styleFrom(
                  minimumSize: const Size(
                    Sizes.minTouchTarget,
                    Sizes.minTouchTarget,
                  ),
                  side: BorderSide(color: Palette.line),
                ),
                onPressed: () => _skip(-5),
                icon: const Icon(Icons.replay_5_rounded),
              ),
              const SizedBox(width: 24),
              IconButton.filled(
                iconSize: 32,
                style: IconButton.styleFrom(
                  backgroundColor: Palette.text,
                  foregroundColor: Palette.onFill,
                  minimumSize: const Size(56, 56),
                ),
                tooltip: _playing
                    ? tr('Pausa', 'Pause', '일시정지')
                    : tr('Reproducir', 'Play', '재생'),
                onPressed: _togglePlay,
                icon: Icon(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
              ),
              const SizedBox(width: 24),
              IconButton(
                tooltip: tr(
                  'Adelante 5 segundos',
                  'Forward 5 seconds',
                  '5초 앞으로',
                ),
                iconSize: 26,
                style: IconButton.styleFrom(
                  minimumSize: const Size(
                    Sizes.minTouchTarget,
                    Sizes.minTouchTarget,
                  ),
                  side: BorderSide(color: Palette.line),
                ),
                onPressed: () => _skip(5),
                icon: const Icon(Icons.forward_5_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _Tool(
                value: '$_tempoPct %',
                label: tr('Velocidad', 'Speed', '속도'),
                semantic: tr(
                  'Velocidad $_tempoPct %',
                  'Speed $_tempoPct %',
                  '속도 $_tempoPct %',
                ),
                changed: _tempoPct != 100,
                onTap: () => _sheet(context, _tempoSheet),
              ),
              const SizedBox(width: 8),
              _Tool(
                value: _pitchText,
                label: tr('Tono', 'Pitch', '키'),
                semantic: tr(
                  'Tono $_pitchText semitonos',
                  'Pitch $_pitchText semitones',
                  '키 $_pitchText 반음',
                ),
                changed: _pitch != 0,
                onTap: () => _sheet(context, _pitchSheet),
              ),
              const SizedBox(width: 8),
              _Tool(
                value: loopOn ? (_loopB == null ? 'A…' : 'A–B') : 'A–B',
                label: tr('Bucle', 'Loop', '반복'),
                semantic: loopOn
                    ? tr(
                        'Bucle de ${_fmt(_loopA!)} a ${_loopB == null ? tr('sin final', 'no end', '끝없이') : _fmt(_loopB!)}',
                        'Loop from ${_fmt(_loopA!)} to ${_loopB == null ? tr('sin final', 'no end', '끝없이') : _fmt(_loopB!)}',
                        '${_fmt(_loopA!)}부터 ${_loopB == null ? tr('sin final', 'no end', '끝없이') : _fmt(_loopB!)}까지 반복',
                      )
                    : tr(
                        'Bucle A-B, sin activar',
                        'A-B loop, off',
                        'A-B 반복, 꺼짐',
                      ),
                changed: loopOn,
                onTap: () => _sheet(context, _loopSheet),
              ),
              if (!_player!.multitrack) ...[
                const SizedBox(width: 8),
                _Tool(
                  value: _beats == null
                      ? (_beatsError == null ? '…' : '—')
                      : '$_heardBpm',
                  label: tr('Metrónomo', 'Metronome', '메트로놈'),
                  semantic: _beats == null
                      ? (_beatsError == null
                            ? tr(
                                'Metrónomo, calculando los pulsos',
                                'Metronome, calculating beats',
                                '메트로놈, 박자 계산 중',
                              )
                            : tr(
                                'Metrónomo, no disponible',
                                'Metronome, not available',
                                '메트로놈 사용 불가',
                              ))
                      : _clickOn || _visualOn
                      ? tr(
                          'Metrónomo ${_clickOn && _visualOn
                              ? tr('con sonido y visual', 'with sound and light', '소리와 불빛')
                              : _clickOn
                              ? tr('con sonido', 'with sound', '소리 켬')
                              : tr('visual', 'light only', '불빛만')}, $_heardBpm pulsos por minuto',
                          'Metronome ${_clickOn && _visualOn
                              ? tr('con sonido y visual', 'with sound and light', '소리와 불빛')
                              : _clickOn
                              ? tr('con sonido', 'with sound', '소리 켬')
                              : tr('visual', 'light only', '불빛만')}, $_heardBpm beats per minute',
                          '메트로놈 ${_clickOn && _visualOn
                              ? tr('con sonido y visual', 'with sound and light', '소리와 불빛')
                              : _clickOn
                              ? tr('con sonido', 'with sound', '소리 켬')
                              : tr('visual', 'light only', '불빛만')}, 분당 $_heardBpm박',
                        )
                      : tr('Metrónomo apagado', 'Metronome off', '메트로놈 꺼짐'),
                  changed: _beats != null && (_clickOn || _visualOn),
                  onTap: () {
                    if (_beats != null) {
                      _sheet(context, _clickSheet);
                      return;
                    }
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            _beatsError == null
                                ? tr(
                                    'Calculando los pulsos de la canción…',
                                    'Calculating the song\'s beats…',
                                    '곡의 박자를 계산하는 중…',
                                  )
                                : tr(
                                    'No se encontraron los pulsos',
                                    'No beats found',
                                    '박자를 찾지 못했어요',
                                  ),
                          ),
                        ),
                      );
                  },
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Metrónomo visual: una casilla por pulso del compás; la del pulso que suena se enciende
  /// a plena luz 0,1 s y se apaga en 0,15 s (la primera, en amarillo y con su número). Franja pequeña a
  /// propósito: un destello de pantalla entera a más de 3 por segundo es peligroso.
  Widget _visualBeat() {
    final grid = _beats!;
    final sec = _pos.inMicroseconds / 1e6;
    final i = grid.beatIndexAt(sec);
    final inBar = grid.beatInBar(sec);
    final bar = grid.barAt(sec);
    final n = bar >= 0
        ? grid.bars[bar].beats.clamp(1, 12)
        : grid.meter.clamp(1, 12);
    // Tiempo desde el pulso, en tiempo oído (la canción va más lenta o más rápida).
    final since = i >= 0 ? (sec - grid.beats[i]) / (_tempoPct / 100) : 1e9;
    // Encendida del todo 0,1 s y luego se apaga en otros 0,15 s.
    final glow = _playing ? (1 - (since - 0.1) / 0.15).clamp(0.0, 1.0) : 0.0;
    return Semantics(
      label: tr('Metrónomo visual', 'Visual metronome', '시각 메트로놈'),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              for (var k = 0; k < n; k++) ...[
                if (k > 0) const SizedBox(width: 6),
                Expanded(child: _BeatCell(k, k == inBar ? glow : 0)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Hoja inferior; [build] se redibuja con cada cambio (el estado vive en esta pantalla).
  void _sheet(BuildContext context, List<Widget> Function(VoidCallback) build) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      // Alta y con desplazamiento: si el contenido crece (p. ej. el volumen del clic al
      // encenderlo) nada queda cortado ni se sale por abajo.
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: build(() => setSheet(() {})),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _exportSheet(VoidCallback refresh) {
    final stems = _player!.stems;
    return [
      _SheetTitle(
        tr('Exportar', 'Export', '내보내기'),
        tr('Archivos WAV', 'WAV files', 'WAV 파일'),
      ),
      ListTile(
        leading: const Icon(Icons.tune_rounded),
        title: Text(tr('La mezcla', 'The mix', '믹스')),
        subtitle: Text(
          tr(
            'Como suena ahora: volumen, silencios, solo, velocidad y tono',
            'As it sounds now: volume, mutes, solo, speed and pitch',
            '지금 들리는 그대로: 볼륨, 음소거, 솔로, 속도와 키',
          ),
        ),
        onTap: () => _export(mix: true),
      ),
      ListTile(
        leading: const Icon(Icons.library_music_rounded),
        title: Text(tr('Las pistas sueltas', 'Separate stems', '트랙별로 따로')),
        subtitle: Text(
          tr(
            '${stems.length} archivos originales en la carpeta que elijas',
            '${stems.length} original files in the folder you choose',
            '선택한 폴더에 원본 파일 ${stems.length}개',
          ),
        ),
        onTap: () => _export(mix: false),
      ),
    ];
  }

  Future<void> _export({required bool mix}) async {
    final p = _player;
    if (p == null) return;
    // El aviso final se muestra aunque ya se haya salido de esta pantalla.
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context); // cierra la hoja
    final message = mix
        ? await Export.mix(
            title: _title,
            stemsDir: _dir,
            filesDir: Directory(widget.modelsDir).parent.path,
            // En el orden del motor, no en el de pantalla.
            gains: [for (final s in p.stems) _audible(s) ? _volume[s]! : 0.0],
            tempo: _tempoPct / 100,
            pitch: _pitch.toDouble(),
            frames: p.length,
          )
        : await Export.stems(title: _title, stemsDir: _dir, stems: p.stems);
    if (message == null || !messenger.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  List<Widget> _tempoSheet(VoidCallback refresh) => [
    _SheetTitle(
      tr('Velocidad', 'Speed', '속도'),
      tr('Sin cambiar el tono', 'Without changing pitch', '키는 그대로'),
    ),
    _StepRow(
      value: '$_tempoPct %',
      what: tr('velocidad', 'speed', '속도'),
      onMinus: () {
        _setTempo(_tempoPct - 5);
        refresh();
      },
      onPlus: () {
        _setTempo(_tempoPct + 5);
        refresh();
      },
    ),
    Slider(
      value: _tempoPct.toDouble(),
      min: StemPlayer.minTempo * 100,
      max: StemPlayer.maxTempo * 100,
      divisions: 20,
      label: '$_tempoPct %',
      semanticFormatterCallback: (v) => tr(
        'Velocidad ${v.round()} %',
        'Speed ${v.round()} %',
        '속도 ${v.round()} %',
      ),
      onChanged: (v) {
        _setTempo(v.round());
        refresh();
      },
    ),
    TextButton.icon(
      onPressed: _tempoPct == 100
          ? null
          : () {
              _setTempo(100);
              refresh();
            },
      icon: const Icon(Icons.restart_alt),
      label: Text(tr('Velocidad original', 'Original speed', '원래 속도')),
    ),
  ];

  List<Widget> _clickSheet(VoidCallback refresh) => [
    _SheetTitle(
      tr('Metrónomo', 'Metronome', '메트로놈'),
      tr(
        '$_heardBpm pulsos por minuto',
        '$_heardBpm beats per minute',
        '분당 $_heardBpm박',
      ),
    ),
    SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.volume_up_outlined),
      title: Text(tr('Clic', 'Click', '클릭')),
      subtitle: Text(
        tr(
          'El 1 de cada compás suena más fuerte',
          'Beat 1 of each bar sounds louder',
          '마디 첫 박을 더 크게',
        ),
      ),
      value: _clickOn,
      onChanged: (v) {
        _setClick(on: v);
        refresh();
      },
    ),
    SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.light_mode_outlined),
      title: Text(tr('Luz', 'Light', '불빛')),
      subtitle: Text(
        tr(
          'Una franja arriba parpadea en cada pulso',
          'A strip at the top flashes on every beat',
          '박마다 화면 위 띠가 깜빡여요',
        ),
      ),
      value: _visualOn,
      onChanged: (v) {
        _setClick(visual: v);
        refresh();
      },
    ),
    if (_clickOn) ...[
      Padding(
        padding: const EdgeInsets.only(left: 4, top: 4),
        child: Text(
          tr(
            'Volumen del clic: ${(_clickVol * 100).round()} %',
            'Click volume: ${(_clickVol * 100).round()} %',
            '클릭 볼륨: ${(_clickVol * 100).round()} %',
          ),
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
      Slider(
        value: _clickVol,
        min: 0.1,
        max: 2,
        divisions: 19,
        label: '${(_clickVol * 100).round()} %',
        semanticFormatterCallback: (v) => tr(
          'Volumen del clic ${(v * 100).round()} %',
          'Click volume ${(v * 100).round()} %',
          '클릭 볼륨 ${(v * 100).round()} %',
        ),
        onChanged: (v) {
          _setClick(volume: v);
          refresh();
        },
      ),
    ],
    const Divider(height: 20),
    ..._meterSection(refresh),
  ];

  List<Widget> _meterSection(VoidCallback refresh) {
    final t = Theme.of(context).textTheme;
    final grid = _beats!;
    final bar = grid.barAt(_pos.inMicroseconds / 1e6);
    final now = bar >= 0 ? grid.bars[bar].beats : grid.meter;
    return [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(tr('Compás', 'Bar', '마디'), style: t.titleMedium),
                ),
                Text(
                  '${now > 0 ? tr('Ahora: $now pulsos por compás', 'Now: $now beats per bar', '지금: 한 마디에 $now박') : tr('Sin compás', 'No bar', '마디 없음')}'
                  '${grid.marks.isEmpty ? '' : tr(' · marcado a mano', ' · marked by hand', ' · 직접 표시')}',
                  style: t.bodySmall?.copyWith(color: Palette.muted),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: () {
              _meterHelp = !_meterHelp;
              refresh();
            },
            icon: Icon(
              _meterHelp ? Icons.expand_less : Icons.help_outline,
              size: 20,
            ),
            label: Text(
              _meterHelp
                  ? tr('Cerrar', 'Close', '닫기')
                  : tr('¿Para qué sirve?', 'What is this for?', '어떻게 쓰나요?'),
            ),
          ),
        ],
      ),
      if (_meterHelp)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Palette.text.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            tr(
              'Si en alguna parte de la canción el metrónomo no va bien, '
                  'pon la canción y toca este botón en el primer tiempo de cada '
                  'compás, 3 veces o más. La app pondrá unas marcas y lo arreglará '
                  'desde ahí.',
              'If the metronome is off somewhere in the song, play it and tap this button on the first beat of each bar, 3 times or more. The app will set marks and fix it from there.',
              '곡의 어느 부분에서 메트로놈이 안 맞으면, 곡을 재생하면서 마디의 첫 박마다 이 버튼을 3번 이상 눌러 주세요. 앱이 표시를 넣어 거기부터 맞춰요.',
            ),
            style: t.bodySmall,
          ),
        ),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        height: 52,
        child: FilledButton.icon(
          onPressed: _playing ? () => _tapOne(refresh) : null,
          icon: const Icon(Icons.touch_app_outlined),
          label: Text(
            tr('Marca el 1', 'Mark the 1', '1박 표시'),
            style: TextStyle(fontSize: 18),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Semantics(
        liveRegion: true,
        child: Text(
          _playing
              ? (_tapMsg ??
                    tr(
                      'Toca en cada 1 que oigas, 3 veces o más',
                      'Tap on every 1 you hear, 3 times or more',
                      '들리는 1박마다 3번 이상 탭하세요',
                    ))
              : tr(
                  'Pon la canción para poder marcar el 1',
                  'Play the song to mark the 1',
                  '1박을 표시하려면 먼저 곡을 재생하세요',
                ),
          textAlign: TextAlign.center,
          style: t.bodySmall?.copyWith(color: Palette.muted),
        ),
      ),
      if (grid.marks.isNotEmpty)
        TextButton.icon(
          onPressed: () => _clearMarks(refresh),
          icon: const Icon(Icons.restart_alt),
          label: Text(
            grid.marks.length == 1
                ? tr('Quitar mi marca', 'Remove my mark', '내 표시 지우기')
                : tr(
                    'Quitar mis ${grid.marks.length} marcas',
                    'Remove my ${grid.marks.length} marks',
                    '내 표시 ${grid.marks.length}개 지우기',
                  ),
          ),
        ),
    ];
  }

  /// Opciones de las pestañas Letra, Acordes y Diagramas, en un solo sitio.
  List<Widget> _optionsSheet(VoidCallback refresh) {
    final t = Theme.of(context).textTheme;
    Widget label(String s) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(s, style: t.titleSmall?.copyWith(color: Palette.muted)),
    );
    return [
      _SheetTitle(tr('Opciones', 'Options', '옵션')),
      label(tr('Acordes', 'Chords', '코드')),
      SizedBox(width: double.infinity, child: _chordLevelPicker(refresh)),
      label(tr('Diagramas para', 'Diagrams for', '다이어그램')),
      SizedBox(width: double.infinity, child: _instrumentPicker(refresh)),
      if (_lyrics != null && !_lyricsBusy) ...[
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: () {
            Navigator.pop(context);
            _transcribe();
          },
          icon: const Icon(Icons.refresh_rounded),
          label: Text(
            tr('Volver a sacar la letra', 'Get the lyrics again', '가사 다시 추출'),
          ),
        ),
      ],
    ];
  }

  List<Widget> _pitchSheet(VoidCallback refresh) => [
    _SheetTitle(
      tr('Tono', 'Pitch', '키'),
      tr(
        'En semitonos, sin cambiar la velocidad',
        'In semitones, without changing speed',
        '속도는 그대로, 반음 단위로',
      ),
    ),
    _StepRow(
      value: _pitchText,
      what: tr('tono', 'pitch', '키'),
      onMinus: () {
        _setPitch(_pitch - 1);
        refresh();
      },
      onPlus: () {
        _setPitch(_pitch + 1);
        refresh();
      },
    ),
    Slider(
      value: _pitch.toDouble(),
      min: -StemPlayer.maxPitch.toDouble(),
      max: StemPlayer.maxPitch.toDouble(),
      divisions: 2 * StemPlayer.maxPitch,
      label: _pitchText,
      semanticFormatterCallback: (v) => tr(
        'Tono ${v.round()} semitonos',
        'Pitch ${v.round()} semitones',
        '키 ${v.round()} 반음',
      ),
      onChanged: (v) {
        _setPitch(v.round());
        refresh();
      },
    ),
    TextButton.icon(
      onPressed: _pitch == 0
          ? null
          : () {
              _setPitch(0);
              refresh();
            },
      icon: const Icon(Icons.restart_alt),
      label: Text(tr('Tono original', 'Original pitch', '원래 키')),
    ),
  ];

  List<Widget> _loopSheet(VoidCallback refresh) {
    void run(String? Function() f) {
      final msg = f();
      refresh();
      if (msg != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }

    final state = _loopA == null
        ? tr('Sin bucle', 'No loop', '반복 없음')
        : tr(
            'De ${_fmt(_loopA!)} a ${_loopB == null ? '…' : _fmt(_loopB!)}',
            'From ${_fmt(_loopA!)} to ${_loopB == null ? '…' : _fmt(_loopB!)}',
            '${_fmt(_loopA!)} ~ ${_loopB == null ? '…' : _fmt(_loopB!)}',
          );
    return [
      _SheetTitle(
        tr('Bucle A-B', 'A-B loop', 'A-B 반복'),
        tr(
          'Pulsa A al inicio del trozo y B al final',
          'Press A at the start of the section and B at the end',
          '구간 시작에서 A, 끝에서 B를 눌러요',
        ),
      ),
      Semantics(
        liveRegion: true,
        child: Text(state, style: Theme.of(context).textTheme.titleMedium),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: FilledButton(
              onPressed: () => run(_setA),
              child: Text(tr('A · inicio', 'A · start', 'A · 시작')),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              onPressed: () => run(_setB),
              child: Text(tr('B · final', 'B · end', 'B · 끝')),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: _loopA == null
            ? null
            : () => run(() {
                _clearLoop();
                return null;
              }),
        icon: const Icon(Icons.close),
        label: Text(tr('Quitar bucle', 'Remove loop', '반복 해제')),
      ),
    ];
  }
}

/// Selector de pestañas: una pastilla clara marca la activa.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.multitrack});
  final bool multitrack;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(Spacing.xs),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: TabBar(
        dividerHeight: 0,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: cs.primary,
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        labelColor: cs.onPrimary,
        unselectedLabelColor: cs.onSurfaceVariant,
        labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
        unselectedLabelStyle: const TextStyle(fontSize: 12),
        labelPadding: EdgeInsets.zero,
        splashBorderRadius: BorderRadius.circular(Radii.sm),
        tabs: [
          Tab(height: Sizes.minTouchTarget, text: tr('Mezcla', 'Mix', '믹스')),
          if (!multitrack) ...[
            Tab(
              height: Sizes.minTouchTarget,
              text: tr('Letra', 'Lyrics', '가사'),
            ),
            Tab(
              height: Sizes.minTouchTarget,
              text: tr('Acordes', 'Chords', '코드'),
            ),
            Tab(
              height: Sizes.minTouchTarget,
              text: tr('Diagramas', 'Diagrams', '다이어그램'),
            ),
          ],
          Tab(height: Sizes.minTouchTarget, text: tr('En vivo', 'Live', '라이브')),
        ],
      ),
    );
  }
}

/// Una pista como foco: la columna se ilumina de abajo hasta su volumen y brilla con el nivel.
class _StemColumn extends StatelessWidget {
  const _StemColumn({
    required this.stem,
    required this.state,
    required this.volume,
    required this.level,
    required this.adjusting,
    required this.sortKey,
    required this.onTap,
    required this.onSolo,
    required this.onVolume,
    required this.onAdjusting,
    required this.onDrag,
  });

  final Stem stem;
  final _StemState state;
  final double volume, level, sortKey;
  final bool adjusting;
  final VoidCallback onTap, onSolo;
  final ValueChanged<double> onVolume;
  final ValueChanged<bool> onAdjusting;
  final ValueChanged<double>
  onDrag; // cambio de altura del foco (fracción, sin redondear)

  static Map<_StemState, String> get _stateText => {
    _StemState.playing: tr('Suena', 'Playing', '재생 중'),
    _StemState.muted: tr('Silenciada', 'Muted', '음소거됨'),
    _StemState.soloed: tr('Solo', 'Solo', '솔로'),
    _StemState.silencedBySolo: tr('Callada', 'Silenced', '소리 꺼짐'),
  };

  @override
  Widget build(BuildContext context) {
    final audible = state == _StemState.playing || state == _StemState.soloed;
    final color = Palette.of(stem);
    final bold = MediaQuery.boldTextOf(context);
    final pct = (volume * 100).round();
    final stateText = _stateText[state]!;

    return Semantics(
      container: true,
      sortKey: OrdinalSortKey(sortKey),
      label: stem.label,
      value: tr(
        '$stateText, volumen $pct %',
        '$stateText, volume $pct %',
        '$stateText, 볼륨 $pct %',
      ),
      hint: state == _StemState.muted
          ? tr(
              'Toca dos veces para activar. Desliza arriba o abajo para el volumen',
              'Double tap to unmute. Swipe up or down for volume',
              '두 번 탭하면 음소거가 풀려요. 위아래로 밀어 볼륨을 조절하세요',
            )
          : tr(
              'Toca dos veces para silenciar. Desliza arriba o abajo para el volumen',
              'Double tap to mute. Swipe up or down for volume',
              '두 번 탭하면 음소거돼요. 위아래로 밀어 볼륨을 조절하세요',
            ),
      increasedValue: '${math.min(200, pct + 5)} %',
      decreasedValue: '${math.max(0, pct - 5)} %',
      onTap: onTap,
      onIncrease: () => onVolume(volume + 0.05),
      onDecrease: () => onVolume(volume - 0.05),
      customSemanticsActions: {
        CustomSemanticsAction(
          label: state == _StemState.soloed
              ? tr('Quitar solo', 'Remove solo', '솔로 해제')
              : tr('Solo', 'Solo', '솔로'),
        ): onSolo,
        CustomSemanticsAction(
          label: tr('Volumen original', 'Original volume', '원래 볼륨'),
        ): () =>
            onVolume(1),
      },
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onSolo,
          // Todo el alto de la columna = de 0 a 200 %.
          onVerticalDragStart: (_) => onAdjusting(true),
          onVerticalDragUpdate: (d) => onDrag(-d.delta.dy / box.maxHeight),
          onVerticalDragEnd: (_) => onAdjusting(false),
          onVerticalDragCancel: () => onAdjusting(false),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: CustomPaint(
              painter: _BeamPainter(
                height: _toFrac(volume),
                color: color,
                level: audible ? level : 0,
                audible: audible,
                soloed: state == _StemState.soloed,
                adjusting: adjusting,
              ),
              child: ExcludeSemantics(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 12, 6, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Icon(
                            _iconOf(stem),
                            size: 22,
                            color: audible ? color : Palette.muted,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            stem.label,
                            maxLines: 2,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: bold
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: audible ? Palette.text : Palette.muted,
                              decoration: audible
                                  ? null
                                  : TextDecoration.lineThrough,
                              decorationColor: Palette.muted,
                            ),
                          ),
                          Text(
                            audible ? '$pct %' : stateText,
                            maxLines: 2,
                            style: TextStyle(
                              fontSize: 12,
                              fontFeatures: Palette.tabular,
                              fontWeight: adjusting ? FontWeight.w700 : null,
                              color: adjusting ? Palette.text : Palette.muted,
                            ),
                          ),
                          const Spacer(),
                          _ColumnButton(
                            text: 'S',
                            on: state == _StemState.soloed,
                            onColor: color,
                            onTap: onSolo,
                          ),
                          _ColumnButton(
                            text: 'M',
                            on: state == _StemState.muted,
                            onColor: Palette.text,
                            onTap: onTap,
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: _resetButton(stem.label, volume, onVolume),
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
}

class _BeamPainter extends CustomPainter {
  _BeamPainter({
    required this.height,
    required this.color,
    required this.level,
    required this.audible,
    required this.soloed,
    required this.adjusting,
  });
  final double height, level;
  final Color color;
  final bool audible, soloed, adjusting;
  final bool light = Palette.light; // para repintar al cambiar de modo

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(r, Paint()..color = Palette.surface);
    final y = size.height * (1 - height);
    final beam = Rect.fromLTRB(0, y, size.width, size.height);
    if (audible) {
      // Brilla con el nivel: el haz se aclara un poco al sonar fuerte.
      final glow = math.min(1.0, level * 1.6);
      // En claro aclararlo lo borraría sobre blanco: allí solo gana opacidad.
      final base = light
          ? color
          : Color.lerp(color, Colors.white, glow * 0.25)!;
      canvas.drawRect(
        beam,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              base.withValues(alpha: 0.85 + 0.15 * glow),
              base.withValues(alpha: 0.22 + (light ? 0.3 : 0.1) * glow),
            ],
          ).createShader(beam),
      );
    } else {
      canvas.drawRect(
        beam,
        Paint()..color = Palette.line.withValues(alpha: 0.6),
      );
    }
    // Marca del 100 %.
    final ref = size.height * 0.25;
    canvas.drawLine(
      Offset(0, ref),
      Offset(10, ref),
      Paint()
        ..color = Palette.muted
        ..strokeWidth = 1.5,
    );
    if (audible) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()
          ..color = light ? color : Colors.white
          ..strokeWidth = adjusting ? 3.5 : 2,
      );
    }
    if (soloed) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(r.deflate(1.5), const Radius.circular(15)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_BeamPainter o) =>
      o.light != light ||
      o.height != height ||
      o.color != color ||
      o.level != level ||
      o.audible != audible ||
      o.soloed != soloed ||
      o.adjusting != adjusting;
}

class _ColumnButton extends StatelessWidget {
  const _ColumnButton({
    required this.text,
    required this.on,
    required this.onColor,
    required this.onTap,
  });
  final String text;
  final bool on;
  final Color onColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 32 dp visibles dentro de 48 dp táctiles.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Material(
          color: on ? onColor : Palette.bg.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: SizedBox(
              height: 32,
              child: Center(
                child: Text(
                  text,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: on ? Palette.onFill : Palette.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _CellState { past, now, coming }

/// Un compás de la cuadrícula de acordes: una casilla por pulso. El acorde va en el pulso
/// donde entra; las demás casillas, vacías. El pulso que suena, en amarillo.
class _BarCells extends StatelessWidget {
  const _BarCells({
    required this.bar,
    required this.slots,
    required this.beat,
    required this.past,
    required this.name,
    required this.onTap,
  });
  final int bar, beat; // beat: pulso que suena (-1 si no es este compás)
  final List<BeatSlot> slots;
  final bool past;
  final String Function(ChordEvent) name;
  final void Function(double) onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var k = 0; k < slots.length; k++) ...[
          if (k > 0) const SizedBox(width: 4),
          Expanded(child: _beatCell(k)),
        ],
      ],
    );
  }

  Widget _beatCell(int k) {
    final c = slots[k].chord;
    final label = c == null ? null : (c.isNone ? '–' : name(c));
    final isNow = k == beat;
    final Color fg = isNow
        ? Palette.onFill
        : (past || c == null || c.isNone ? Palette.faint : Palette.text);
    return Semantics(
      button: true,
      selected: isNow,
      label: tr(
        'Compás ${bar + 1}, pulso ${k + 1}'
            '${label == null ? '' : ', ${c!.isNone ? tr('sin acorde', 'no chord', '코드 없음') : label}'}'
            '${isNow ? tr(', suena ahora', ', playing now', ', 지금 재생 중') : ''}',
        'Bar ${bar + 1}, beat ${k + 1}${label == null ? '' : ', ${c!.isNone ? tr('sin acorde', 'no chord', '코드 없음') : label}'}${isNow ? tr(', suena ahora', ', playing now', ', 지금 재생 중') : ''}',
        '${bar + 1}마디 ${k + 1}박'
            '${label == null ? '' : ', ${c!.isNone ? tr('sin acorde', 'no chord', '코드 없음') : label}'}'
            '${isNow ? tr(', suena ahora', ', playing now', ', 지금 재생 중') : ''}',
      ),
      hint: tr('Toca para ir ahí', 'Tap to jump there', '탭하면 그 위치로 이동'),
      excludeSemantics: true,
      child: Material(
        color: isNow
            ? Palette.nowCell
            : (label == null ? Palette.bg : Palette.surface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: isNow ? Palette.nowCell : Palette.line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onTap(slots[k].time),
          child: Stack(
            children: [
              if (k == 0)
                Positioned(
                  left: 5,
                  top: 3,
                  child: Text(
                    '${bar + 1}',
                    style: TextStyle(
                      fontSize: 10,
                      color: isNow ? Palette.onFill : Palette.muted,
                      fontFeatures: Palette.tabular,
                    ),
                  ),
                ),
              if (label != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: label.length > 4 ? 14 : 17,
                        height: 1.05,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un cuadro de la cuadrícula de acordes: el que suena, en amarillo; los pasados, apagados.
class _ChordCell extends StatelessWidget {
  const _ChordCell({
    required this.name,
    required this.time,
    required this.none,
    required this.state,
    required this.onTap,
  });
  final String name, time;
  final bool none;
  final _CellState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isNow = state == _CellState.now;
    final fg = isNow
        ? Palette.onFill
        : (state == _CellState.past || none ? Palette.faint : Palette.text);
    return Semantics(
      button: true,
      selected: isNow,
      label: tr(
        '${none ? tr('Sin acorde', 'No chord', '코드 없음') : name}, en $time${isNow ? tr(', suena ahora', ', playing now', ', 지금 재생 중') : ''}',
        '${none ? tr('Sin acorde', 'No chord', '코드 없음') : name}, at $time${isNow ? tr(', suena ahora', ', playing now', ', 지금 재생 중') : ''}',
        '${none ? tr('Sin acorde', 'No chord', '코드 없음') : name}, $time${isNow ? tr(', suena ahora', ', playing now', ', 지금 재생 중') : ''}',
      ),
      hint: tr('Toca para ir ahí', 'Tap to jump there', '탭하면 그 위치로 이동'),
      excludeSemantics: true,
      child: Material(
        color: isNow ? Palette.nowCell : Palette.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                name,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: name.contains(' ') ? 15 : 18,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              Text(
                time,
                style: TextStyle(
                  fontSize: 11,
                  color: isNow ? Palette.onFill : Palette.muted,
                  fontFeatures: Palette.tabular,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pista en pequeño (pestañas Letra, Acordes y Diagramas): silenciar sin volver a Mezcla.
class _StemPill extends StatelessWidget {
  const _StemPill({
    required this.stem,
    required this.state,
    required this.onTap,
    required this.onSolo,
  });
  final Stem stem;
  final _StemState state;
  final VoidCallback onTap, onSolo;

  @override
  Widget build(BuildContext context) {
    final audible = state == _StemState.playing || state == _StemState.soloed;
    final color = Palette.of(stem);
    final soloed = state == _StemState.soloed;
    final label = switch (state) {
      _StemState.playing => 'suena',
      _StemState.muted => 'silenciada',
      _StemState.soloed => tr('en solo', 'soloed', '솔로 중'),
      _StemState.silencedBySolo => 'callada',
    };
    return Semantics(
      button: true,
      label: '${stem.label}, $label',
      hint: tr(
        'Toca para silenciar o activar; mantén para solo',
        'Tap to mute or unmute; hold to solo',
        '탭하면 음소거/해제, 길게 누르면 솔로',
      ),
      excludeSemantics: true,
      // 32 dp visibles dentro de 48 dp táctiles: las dos filas van juntas.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onSolo,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Material(
            color: Palette.surface,
            shape: StadiumBorder(
              side: soloed
                  ? BorderSide(color: color, width: 2)
                  : BorderSide.none,
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              onLongPress: onSolo,
              child: SizedBox(
                height: 32,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: audible ? color : Palette.line,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        stem.label,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 12,
                          color: audible ? Palette.text : Palette.muted,
                          decoration: audible
                              ? null
                              : TextDecoration.lineThrough,
                          decorationColor: Palette.muted,
                        ),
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
}

/// Barra de posición: la forma de onda de la canción entera; lo sonado en claro, el bucle en amarillo.
class _MixWavePainter extends CustomPainter {
  _MixWavePainter({
    required this.wave,
    required this.cursor,
    required this.loopA,
    required this.loopB,
  });
  final Float32List? wave;
  final double cursor, loopA, loopB;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, mid = h / 2;
    if (loopA >= 0) {
      final b = loopB >= 0 ? loopB : cursor.clamp(loopA, 1.0);
      canvas.drawRRect(
        RRect.fromLTRBR(loopA * w, 0, b * w, h, const Radius.circular(4)),
        Paint()..color = Palette.chord.withValues(alpha: 0.18),
      );
    }
    final data = wave;
    final played = Paint()..color = Palette.text;
    final rest = Paint()..color = Palette.faint;
    if (data == null || data.isEmpty) {
      canvas.drawRect(Rect.fromLTRB(0, mid - 1.5, w, mid + 1.5), rest);
      canvas.drawRect(
        Rect.fromLTRB(0, mid - 1.5, cursor * w, mid + 1.5),
        played,
      );
    } else {
      const bar = 3.0; // píxeles por barra (2 + 1 de hueco)
      final bars = math.max(1, (w / bar).floor());
      for (var i = 0; i < bars; i++) {
        final a = i * data.length ~/ bars;
        final e = math.max(a + 1, (i + 1) * data.length ~/ bars);
        var peak = 0.0;
        for (var j = a; j < e; j++) {
          if (data[j] > peak) peak = data[j];
        }
        final y = math.max(1.0, math.min(1.0, peak) * (mid - 2));
        final x = i * bar;
        canvas.drawRRect(
          RRect.fromLTRBR(
            x,
            mid - y,
            x + bar - 1,
            mid + y,
            const Radius.circular(1),
          ),
          (x + bar / 2) / w <= cursor ? played : rest,
        );
      }
    }
    final x = cursor * w;
    canvas.drawRRect(
      RRect.fromLTRBR(x - 1.5, 0, x + 1.5, h, const Radius.circular(1.5)),
      Paint()..color = Palette.chord,
    );
  }

  @override
  bool shouldRepaint(_MixWavePainter o) =>
      o.wave != wave ||
      o.cursor != cursor ||
      o.loopA != loopA ||
      o.loopB != loopB;
}

/// Herramienta del transporte: valor arriba, nombre abajo; en claro si se ha cambiado.
class _Tool extends StatelessWidget {
  const _Tool({
    required this.value,
    required this.label,
    required this.semantic,
    required this.changed,
    required this.onTap,
  });
  final String value, label, semantic;
  final bool changed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = changed ? Palette.onFill : Palette.text;
    return Expanded(
      child: Semantics(
        button: true,
        label: semantic,
        excludeSemantics: true,
        child: Material(
          color: changed ? Palette.text : Palette.surface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: Sizes.minTouchTarget,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: fg,
                        fontFeatures: Palette.tabular,
                      ),
                    ),
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 11,
                        color: changed ? Palette.onFill : Palette.muted,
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
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.title, [this.subtitle]);
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: subtitle == null ? t.titleMedium : t.titleLarge,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: t.bodyMedium?.copyWith(color: Palette.muted),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.value,
    required this.what,
    required this.onMinus,
    required this.onPlus,
  });
  final String value, what;
  final VoidCallback onMinus, onPlus;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton.outlined(
          tooltip: tr('Bajar $what', 'Decrease $what', '$what 낮추기'),
          onPressed: onMinus,
          icon: const Icon(Icons.remove),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 110),
          child: Semantics(
            liveRegion: true,
            child: Text(
              value,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        IconButton.outlined(
          tooltip: tr('Subir $what', 'Increase $what', '$what 높이기'),
          onPressed: onPlus,
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}

/// Casilla del metrónomo visual; [glow] de 0 (apagada) a 1 (recién sonado el pulso).
class _BeatCell extends StatelessWidget {
  const _BeatCell(this.index, this.glow);
  final int index;
  final double glow;

  @override
  Widget build(BuildContext context) {
    final strong = index == 0;
    final on = strong ? Palette.chord : Palette.text;
    final fill = Color.lerp(Palette.raised, on, glow)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(8),
        // En claro, el halo oscuro de los pulsos 2.º y siguientes ensucia.
        boxShadow: glow > 0 && (strong || !Palette.light)
            ? [
                BoxShadow(
                  color: on.withValues(alpha: 0.7 * glow),
                  blurRadius: 18,
                  spreadRadius: 2,
                ),
              ]
            : null,
        border: Border.all(
          color: strong ? Palette.chord.withValues(alpha: 0.6) : Palette.line,
          width: strong ? 2 : 1,
        ),
      ),
      child: Center(
        child: Text(
          '${index + 1}',
          style: TextStyle(
            fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
            fontSize: strong ? 22 : 18,
            color: glow > 0.5 ? Palette.onFill : Palette.muted,
            fontFeatures: Palette.tabular,
          ),
        ),
      ),
    );
  }
}

/// Pulsos del compás que suena: un punto por pulso, el actual encendido.
class _BeatDots extends StatelessWidget {
  const _BeatDots({
    required this.beats,
    required this.current,
    required this.label,
  });
  final int beats, current;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final n = beats.clamp(0, 8);
    return Semantics(
      label: current >= 0
          ? tr(
              '$label, pulso ${current + 1}',
              '$label, beat ${current + 1}',
              '$label, ${current + 1}박',
            )
          : label,
      excludeSemantics: true,
      child: Row(
        children: [
          for (var i = 0; i < n; i++)
            Container(
              width: i == 0 ? 14 : 10,
              height: i == 0 ? 14 : 10,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i == current ? Palette.chord : Colors.transparent,
                border: Border.all(
                  color: i == current ? Palette.chord : Palette.faint,
                  width: 2,
                ),
              ),
            ),
          if (n > 0) const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: t.bodySmall?.copyWith(
                color: Palette.muted,
                fontFeatures: Palette.tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pantalla para pegar o corregir la letra.
class _LyricsEditor extends StatefulWidget {
  const _LyricsEditor({required this.initial, this.onImport});
  final String initial;

  /// .txt / .lrc 불러오기: 고른 파일의 내용을 돌려준다(취소하면 null).
  final Future<String?> Function()? onImport;

  @override
  State<_LyricsEditor> createState() => _LyricsEditorState();
}

class _LyricsEditorState extends State<_LyricsEditor> {
  late final _ctrl = TextEditingController(text: widget.initial);
  bool _importing = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool get _empty => _ctrl.text.trim().isEmpty;

  Future<void> _importFile() async {
    final onImport = widget.onImport;
    if (onImport == null || _importing) return;
    setState(() => _importing = true);
    try {
      final text = await onImport();
      if (text != null && text.trim().isNotEmpty && mounted) {
        _ctrl.text = text;
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tr('Pegar o editar la letra', 'Paste or edit lyrics', '가사 붙여넣기·편집'),
        ),
        actions: [
          TextButton(
            onPressed: () => setState(_ctrl.clear),
            child: Text(tr('Vaciar', 'Clear', '비우기')),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ListenableBuilder(
              listenable: _ctrl,
              builder: (context, _) => FilledButton(
                onPressed: _empty
                    ? null
                    : () => Navigator.of(context).pop(_ctrl.text),
                child: Text(tr('Guardar', 'Save', '저장')),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Una línea por verso. Puedes pegar la letra entera o un .lrc. '
                      'Las cabeceras como [Coro] o [후렴] se vuelven etiqueta de sección.',
                  'One line per verse. You can paste the whole lyrics or a .lrc. '
                      'Headers like [Chorus] become section tags.',
                  '한 줄에 한 소절씩. 가사 전체나 .lrc를 붙여넣어도 돼요. '
                      '[후렴] · [절] · [브릿지] 같은 머리말은 섹션 태그로 바뀌어요.',
                ),
                style: t.bodyMedium?.copyWith(color: Palette.muted),
              ),
              if (widget.onImport != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('lyrics-editor-import'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _importing ? null : _importFile,
                  icon: const Icon(Icons.file_open_outlined, size: 18),
                  label: Text(
                    tr(
                      'Cargar de un archivo (.txt · .lrc)',
                      'Load from a file (.txt · .lrc)',
                      '파일에서 불러오기 (.txt · .lrc)',
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  maxLines: null,
                  expands: true,
                  keyboardType: TextInputType.multiline,
                  textAlignVertical: TextAlignVertical.top,
                  style: t.titleMedium?.copyWith(height: 1.4),
                  decoration: InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: tr(
                      'Pega aquí la letra',
                      'Paste the lyrics here',
                      '여기에 가사를 붙여넣으세요',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
