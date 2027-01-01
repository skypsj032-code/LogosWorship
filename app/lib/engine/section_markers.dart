// 곡 폴더의 sections.json — 재생 중 1회 탭으로 찍은 섹션 마커(인·절·프리·후렴·브릿지·아웃).
//
// 어디가 프리코러스이고 브릿지인지는 소리만으로 알 수 없어서 사람이 한 번 찍는다.
// 박자 타임라인(BeatGrid)이 있으면 누른 시각을 가장 가까운 마디 첫 박(마디가 없고 박만
// 있으면 가장 가까운 박)에 맞추고, 박자가 없으면 누른 시각 그대로 둔다.
// 앱을 다시 열어도 남도록 곡 폴더에 평문 JSON(schemaVersion 1)으로 저장한다.
import '../i18n.dart';
import 'beats.dart';

import 'dart:convert';
import 'dart:io';

/// 섹션 종류 — SONG_FORMAT.md 2.4의 `type` 값과 같다.
enum SectionType {
  intro('intro'),
  verse('verse'),
  preChorus('pre_chorus'),
  chorus('chorus'),
  bridge('bridge'),
  outro('outro');

  const SectionType(this.id);

  /// sections.json에 적히는 값.
  final String id;

  /// 버튼과 목록에 보여 주는 기본 이름 (인·절·프리·후렴·브릿지·아웃).
  String get label => switch (this) {
    intro => tr('Intro', 'Intro', '인'),
    verse => tr('Verso', 'Verse', '절'),
    preChorus => tr('Pre', 'Pre', '프리'),
    chorus => tr('Coro', 'Chorus', '후렴'),
    bridge => tr('Puente', 'Bridge', '브릿지'),
    outro => tr('Outro', 'Outro', '아웃'),
  };

  /// 모르는 값이면 null.
  static SectionType? byId(Object? id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return null;
  }
}

/// 섹션 하나. [startBar]·[endBar]는 1부터 시작하는 마디 번호이고 양끝을 포함한다.
class SectionMarker {
  const SectionMarker({
    required this.type,
    required this.label,
    required this.startSec,
    required this.snapped,
    this.startBar,
    this.endBar,
    this.id = '',
  });

  final SectionType type;

  /// 목록과 버튼에 보여 주는 이름. 기본은 [SectionType.label]이고 사용자가 바꿀 수 있다.
  final String label;

  /// 시작 시각(초). 박자에 맞췄으면 그 마디(또는 박)의 시각이다.
  final double startSec;

  /// 시작 마디(1부터, 양끝 포함). 마디 첫 박에 맞췄을 때만 있다.
  final int? startBar;

  /// 끝 마디(1부터, 양끝 포함). 다음 마커의 [startBar] − 1, 마지막 마커는 곡의 마지막 마디.
  final int? endBar;

  /// 박자 타임라인에 맞췄는가. 거짓이면 누른 시각 그대로다.
  final bool snapped;

  /// 파일 안에서 겹치지 않는 id (`verse`, `verse-2` …). 정리할 때마다 다시 붙는다.
  final String id;

  SectionMarker copyWith({String? label, int? endBar, String? id}) =>
      SectionMarker(
        type: type,
        label: label ?? this.label,
        startSec: startSec,
        startBar: startBar,
        endBar: endBar ?? this.endBar,
        snapped: snapped,
        id: id ?? this.id,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.id,
    'label': label,
    if (startBar != null) 'startBar': startBar,
    if (endBar != null) 'endBar': endBar,
    'startSec': double.parse(startSec.toStringAsFixed(3)),
    'snapped': snapped,
  };

  /// 손상된 항목이면 null(그 마커만 버린다).
  static SectionMarker? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final type = SectionType.byId(raw['type']);
    if (type == null) return null;
    final sec = raw['startSec'];
    final bar = raw['startBar'];
    final startBar =
        bar is num && bar.isFinite && bar == bar.round() && bar >= 1
        ? bar.toInt()
        : null;
    // 시각이 없는 항목은 startBar만 적힌 파일(명세서 예시 형식)일 때만 받는다: 시각은
    // 박자 타임라인이 준비되면 [withGrid]가 채운다.
    if ((sec is! num || !sec.isFinite) && startBar == null) return null;
    final startSec = sec is num && sec.isFinite ? _ms(sec.toDouble()) : 0.0;
    final last = raw['endBar'];
    var endBar = last is num && last.isFinite && last == last.round()
        ? last.toInt()
        : null;
    if (startBar != null && (endBar == null || endBar < startBar)) {
      endBar = startBar;
    }
    if (startBar == null) endBar = null;
    final name = raw['label'];
    final id = raw['id'];
    return SectionMarker(
      type: type,
      label: name is String && name.trim().isNotEmpty
          ? name.trim()
          : type.label,
      startSec: startSec,
      startBar: startBar,
      endBar: endBar,
      snapped: startBar != null || raw['snapped'] == true,
      id: id is String ? id : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SectionMarker &&
      other.type == type &&
      other.label == label &&
      other.startSec == startSec &&
      other.startBar == startBar &&
      other.endBar == endBar &&
      other.snapped == snapped &&
      other.id == id;

  @override
  int get hashCode =>
      Object.hash(type, label, startSec, startBar, endBar, snapped, id);

  @override
  String toString() =>
      'SectionMarker($id, $label, ${startSec}s, bar $startBar–$endBar, '
      'snapped: $snapped)';
}

/// 탭한 시각 [sec]을 박자 타임라인에 맞춘 결과.
class SnappedTime {
  const SnappedTime(this.sec, this.bar, this.snapped);

  final double sec;

  /// 마디 첫 박에 맞췄을 때 그 마디(1부터). 박에 맞췄거나 스냅이 없으면 null.
  final int? bar;

  final bool snapped;
}

/// 시각을 밀리초까지만 남긴다: 메모리의 값과 sections.json에 적히는 값이 같게.
double _ms(double sec) => (sec * 1000).roundToDouble() / 1000;

/// [grid]가 있으면 가장 가까운 마디 첫 박(다운비트)에 맞춘다. 마디는 없고 박만 있으면
/// 가장 가까운 박에, 박자 자체가 없으면 누른 시각 그대로 둔다.
///
/// 두 마디(박)에서 똑같이 멀면 앞의 것에 맞춘다.
SnappedTime snapToGrid(double sec, BeatGrid? grid) {
  if (grid == null) return SnappedTime(_ms(sec), null, false);
  final bars = grid.bars;
  if (bars.isNotEmpty) {
    var best = 0;
    var dist = (bars[0].start - sec).abs();
    for (var i = 1; i < bars.length; i++) {
      final d = (bars[i].start - sec).abs();
      if (d < dist) {
        best = i;
        dist = d;
      }
    }
    return SnappedTime(_ms(bars[best].start), best + 1, true);
  }
  if (grid.beats.isNotEmpty) {
    final i = grid.nearestBeat(sec);
    if (i >= 0) return SnappedTime(_ms(grid.beats[i]), null, true);
  }
  return SnappedTime(_ms(sec), null, false);
}

/// [SectionBook.add]의 결과. [added]가 거짓이면 같은 자리에 같은 섹션이 이미 있어 그대로 둔 것.
class SectionAddResult {
  const SectionAddResult({
    required this.book,
    required this.marker,
    required this.added,
  });

  final SectionBook book;
  final SectionMarker marker;
  final bool added;
}

/// 한 곡의 섹션 마커들. 불변이라 바꿀 때마다 새 책을 돌려준다.
class SectionBook {
  factory SectionBook({
    List<SectionMarker> markers = const [],
    double bpm = 0,
    int beatsPerBar = 0,
    String source = sourceTime,
    int? totalBars,
  }) => SectionBook._make(
    markers,
    bpm: bpm,
    beatsPerBar: beatsPerBar,
    source: source,
    totalBars: totalBars,
  );

  SectionBook._make(
    List<SectionMarker> markers, {
    required double bpm,
    required int beatsPerBar,
    required String source,
    required int? totalBars,
  }) : this._(
         markers: _layout(markers, totalBars),
         bpm: bpm,
         beatsPerBar: beatsPerBar,
         source: source,
         totalBars: totalBars,
       );

  const SectionBook._({
    required this.markers,
    required this.bpm,
    required this.beatsPerBar,
    required this.source,
    required this.totalBars,
  });

  /// 곡 폴더에 두는 파일 이름.
  static const fileName = 'sections.json';

  /// 지금 형식의 번호. 달라지면 읽지 않는다.
  static const schemaVersion = 1;

  /// 박자 타임라인(검출)에 맞춰 놓은 마커가 있을 때.
  static const sourceBeats = 'beats';

  /// 박자가 없어 누른 시각 그대로 놓았을 때.
  static const sourceTime = 'time';

  /// 파일 이름([fileName])에 적히는 마커들: startSec 순, id와 endBar를 붙인 것.
  final List<SectionMarker> markers;

  /// 박자 검출의 BPM (모를 때 0).
  final double bpm;

  /// 한 마디의 박 수 (모를 때 0).
  final int beatsPerBar;

  /// `beats`(박자 타임라인) 또는 `time`(시각 그대로).
  final String source;

  /// 곡의 마지막 마디 번호(모를 때 null).
  final int? totalBars;

  bool get isEmpty => markers.isEmpty;

  /// 지금 재생 중인 마커의 차례(-1이면 아직 첫 마커 전).
  int playingIndex(double sec) {
    var found = -1;
    for (var i = 0; i < markers.length; i++) {
      if (markers[i].startSec <= sec) found = i;
    }
    return found;
  }

  /// 탭한 시각 [sec]에 섹션 [type]의 마커를 하나 놓은 새 책.
  ///
  /// [grid]가 있으면 가장 가까운 마디 첫 박(없으면 박)에 맞추고, 없으면 [sec] 그대로 둔다.
  /// 같은 종류의 마커가 이미 같은 자리에 있으면 아무것도 바꾸지 않는다(두 번 눌러도 하나).
  /// 다른 자리면(같은 절이 여러 번, 후렴이 두 번 등) 새로 하나 더 놓는다.
  SectionAddResult add(
    SectionType type,
    double sec, {
    BeatGrid? grid,
    String? label,
  }) {
    final snap = snapToGrid(sec, grid);
    // 박자가 하나도 없는 타임라인은 없는 것과 같다.
    final g = grid == null || (grid.bars.isEmpty && grid.beats.isEmpty)
        ? null
        : grid;
    for (final m in markers) {
      if (m.type != type) continue;
      final same = snap.bar != null
          ? m.startBar == snap.bar
          : m.startBar == null && (m.startSec - snap.sec).abs() < 0.05;
      if (same) return SectionAddResult(book: this, marker: m, added: false);
    }
    final text = label?.trim();
    final fresh = SectionMarker(
      type: type,
      label: text == null || text.isEmpty ? type.label : text,
      startSec: snap.sec,
      startBar: snap.bar,
      snapped: snap.snapped,
    );
    final next = SectionBook._make(
      [...markers, fresh],
      bpm: g?.bpm ?? bpm,
      beatsPerBar: g != null && g.meter > 0 ? g.meter : beatsPerBar,
      source: g != null ? sourceBeats : source,
      totalBars: g != null && g.bars.isNotEmpty ? g.bars.length : totalBars,
    );
    final placed = next.markers.firstWhere(
      (m) => m.type == type && m.startSec == snap.sec && m.startBar == snap.bar,
    );
    return SectionAddResult(book: next, marker: placed, added: true);
  }

  /// [marker]를 지운 새 책(뒤 마커들의 endBar도 다시 계산한다).
  SectionBook remove(SectionMarker marker) {
    final i = markers.indexOf(marker);
    if (i < 0) return this;
    return SectionBook._make(
      [...markers]..removeAt(i),
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      source: source,
      totalBars: totalBars,
    );
  }

  /// [marker]의 이름을 [label]로 바꾼 새 책. 비운 이름은 종류의 기본 이름으로 돌아간다.
  SectionBook rename(SectionMarker marker, String label) {
    final i = markers.indexOf(marker);
    if (i < 0) return this;
    final text = label.trim();
    final next = text.isEmpty ? marker.type.label : text;
    if (next == marker.label) return this;
    final list = [...markers];
    list[i] = marker.copyWith(label: next);
    return SectionBook._make(
      list,
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      source: source,
      totalBars: totalBars,
    );
  }

  /// 박자 타임라인이 준비되면 마디 번호가 있는 마커의 시각을 그 마디 첫 박으로 다시 맞춘다
  /// (박자를 다시 검출해 마디 시각이 달라졌을 때). 박자가 없으면 이 책을 그대로 둔다.
  SectionBook withGrid(BeatGrid? grid) {
    if (grid == null || grid.bars.isEmpty) return this;
    final bars = grid.bars;
    final list = <SectionMarker>[
      for (final m in markers)
        if (m.startBar != null &&
            m.startBar! >= 1 &&
            m.startBar! <= bars.length &&
            (bars[m.startBar! - 1].start - m.startSec).abs() >= 0.0005)
          SectionMarker(
            type: m.type,
            label: m.label,
            startSec: _ms(bars[m.startBar! - 1].start),
            startBar: m.startBar,
            endBar: m.endBar,
            snapped: true,
            id: m.id,
          )
        else
          m,
    ];
    return SectionBook._make(
      list,
      bpm: grid.bpm,
      beatsPerBar: grid.meter > 0 ? grid.meter : beatsPerBar,
      source: sourceBeats,
      totalBars: bars.length,
    );
  }

  /// 파일에 적을 JSON 문자열(들여쓰기 2칸).
  String toJson() =>
      '${const JsonEncoder.withIndent('  ').convert({
        'schemaVersion': schemaVersion,
        'bpm': double.parse(bpm.toStringAsFixed(2)),
        'beatsPerBar': beatsPerBar,
        'source': source,
        if (totalBars != null) 'totalBars': totalBars,
        'sections': [for (final m in markers) m.toJson()],
      })}\n';

  /// JSON 문자열을 읽는다. 최상위가 객체가 아니거나 형식 번호가 다르면 [FormatException],
  /// 망가진 항목은 그 항목만 버린다. 순서가 뒤섞여 있어도 startSec 순으로 다시 세운다.
  static SectionBook parse(String json) {
    final root = jsonDecode(json);
    if (root is! Map) {
      throw const FormatException('sections.json: no es un objeto');
    }
    final version = root['schemaVersion'];
    if (version is! int || version != schemaVersion) {
      throw FormatException('sections.json: versión no soportada ($version)');
    }
    final list = <SectionMarker>[];
    final raw = root['sections'];
    if (raw is List) {
      for (final e in raw) {
        final m = SectionMarker.fromJson(e);
        if (m != null) list.add(m);
      }
    }
    double number(Object? v, double fallback) =>
        v is num && v.isFinite ? v.toDouble() : fallback;
    final total = root['totalBars'];
    final source = root['source'];
    return SectionBook._make(
      list,
      bpm: number(root['bpm'], 0),
      beatsPerBar: number(root['beatsPerBar'], 0).toInt(),
      source: source is String && source.isNotEmpty ? source : sourceTime,
      totalBars: total is num && total.isFinite && total >= 1
          ? total.toInt()
          : null,
    );
  }

  static File _file(String stemsDir) => File('$stemsDir/$fileName');

  /// 곡 폴더의 sections.json. 없거나 망가졌으면 빈 책.
  static Future<SectionBook> load(String stemsDir) async {
    try {
      return parse(await _file(stemsDir).readAsString());
    } on FileSystemException {
      return SectionBook();
    } on FormatException {
      return SectionBook();
    } on TypeError {
      return SectionBook();
    }
  }

  /// 곡 폴더에 쓴다. 임시 파일에 다 쓴 뒤 이름을 바꿔 반쯤 쓰인 파일이 남지 않는다.
  /// 마커가 하나도 없으면 파일을 지운다.
  Future<void> save(String stemsDir) async {
    final f = _file(stemsDir);
    if (markers.isEmpty) {
      if (f.existsSync()) await f.delete();
      return;
    }
    // 두 번 연달아 저장해도 임시 파일이 서로 부딪히지 않게 이름을 따로 만든다.
    final tmp = File(
      '${f.path}.${DateTime.now().microsecondsSinceEpoch}-${_seq++}.tmp',
    );
    try {
      await tmp.writeAsString(toJson(), flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      if (tmp.existsSync()) await tmp.delete();
      rethrow;
    }
  }

  static int _seq = 0;

  /// startSec 순으로 정렬하고, id(`chorus`, `chorus-2` …)와 endBar(다음 마커의 startBar − 1,
  /// 마지막 마커는 [totalBars])를 다시 붙인다.
  static List<SectionMarker> _layout(
    List<SectionMarker> source,
    int? totalBars,
  ) {
    final sorted = [...source]
      ..sort((a, b) {
        final c = a.startSec.compareTo(b.startSec);
        if (c != 0) return c;
        final t = a.type.index.compareTo(b.type.index);
        if (t != 0) return t;
        final l = a.label.compareTo(b.label);
        if (l != 0) return l;
        return (a.startBar ?? 0).compareTo(b.startBar ?? 0);
      });
    final count = <SectionType, int>{};
    final out = <SectionMarker>[];
    for (var i = 0; i < sorted.length; i++) {
      final m = sorted[i];
      final n = (count[m.type] ?? 0) + 1;
      count[m.type] = n;
      final id = n == 1 ? m.type.id : '${m.type.id}-$n';
      final sb = m.startBar;
      int? end;
      if (sb != null) {
        // 다음 마커가 같은 마디에 있으면 이 마커는 그 마디 하나로 끝난다.
        int? next;
        for (var k = i + 1; k < sorted.length; k++) {
          final ns = sorted[k].startBar;
          if (ns != null) {
            next = ns;
            break;
          }
        }
        if (next != null) {
          end = next - 1 < sb ? sb : next - 1;
        } else if (totalBars != null && totalBars >= sb) {
          end = totalBars;
        } else {
          end = sb;
        }
      }
      out.add(m.copyWith(id: id, endBar: end));
    }
    return List.unmodifiable(out);
  }
}

/// 섹션 마커 편집 상태(순수 로직): 지금 책, 되돌리기 기록, 저장 파일을 읽었는지.
///
/// 화면(_MixerScreenState)이 하나 들고 있고, 파일 저장은 화면이 맡는다.
/// sections.json을 아직 읽지 못한 동안에는 편집을 막는다: 빈 책에 대고 찍은 마커가
/// 나중에 읽어 온 책으로 덮이거나, 대기 중인 저장이 파일의 기존 마커를 지우지 않도록.
class SectionNotebook {
  SectionNotebook({this.historyMax = 20});

  /// 되돌리기 기록을 몇 개까지 남기는가.
  final int historyMax;

  SectionBook _book = SectionBook();
  final _history = <SectionBook>[];
  bool _loaded = false;

  /// 지금 책.
  SectionBook get book => _book;

  /// 저장해 둔 sections.json을 읽어 왔는가. 거짓이면 편집은 아무것도 하지 않는다.
  bool get loaded => _loaded;

  /// 되돌릴 기록이 있는가.
  bool get canUndo => _history.isNotEmpty;

  /// 저장해 둔 책 [saved]를 읽어 왔다. 박자가 이미 준비돼 있으면 [grid]에 맞춘다.
  void load(SectionBook saved, BeatGrid? grid) {
    _book = grid == null ? saved : saved.withGrid(grid);
    _loaded = true;
  }

  /// 박자 타임라인이 새로 정해졌다(처음 검출, «Marca el 1» 보정, 표시 지우기).
  ///
  /// 지금 책뿐 아니라 되돌리기 기록도 새 타임라인에 맞춘다. 기록을 옛 타임라인에 둔 채
  /// 되돌리면, 남은 마커가 낡은 시각으로 되살아나고 마디 정보도 옛 그리드의 것이 된다.
  void setGrid(BeatGrid grid) {
    if (!_loaded) return;
    _book = _book.withGrid(grid);
    for (var i = 0; i < _history.length; i++) {
      _history[i] = _history[i].withGrid(grid);
    }
  }

  /// 시각 [sec]에 [type] 마커를 하나 놓는다.
  ///
  /// 아직 읽는 중이면 null(아무것도 하지 않는다). 같은 자리에 같은 섹션이 이미 있으면
  /// [SectionAddResult.added]가 거짓인 결과를 그대로 돌려준다.
  SectionAddResult? add(SectionType type, double sec, {BeatGrid? grid}) {
    if (!_loaded) return null;
    final res = _book.add(type, sec, grid: grid);
    if (!res.added) return res;
    _push(_book);
    _book = res.book;
    return res;
  }

  /// [m]을 지운다. 아직 읽는 중이거나 책에 없는 마커면 거짓.
  bool remove(SectionMarker m) {
    if (!_loaded) return false;
    final next = _book.remove(m);
    if (identical(next, _book)) return false;
    _push(_book);
    _book = next;
    return true;
  }

  /// [m]의 이름을 [label]로 바꾼다. 아직 읽는 중이거나 이름이 그대로면 거짓.
  bool rename(SectionMarker m, String label) {
    if (!_loaded) return false;
    final next = _book.rename(m, label);
    if (identical(next, _book)) return false;
    _push(_book);
    _book = next;
    return true;
  }

  /// 되돌리기. 되돌릴 기록이 없거나 아직 읽는 중이면 거짓.
  bool undo() {
    if (!_loaded || _history.isEmpty) return false;
    _book = _history.removeLast();
    return true;
  }

  void _push(SectionBook before) {
    _history.add(before);
    if (_history.length > historyMax) _history.removeAt(0);
  }
}
