import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/i18n.dart';

/// 규칙적인 4/4 박자 그리드: 120 BPM(박 0.5초, 마디 2초), [bars]마디.
BeatGrid _grid({int bars = 8, double bpm = 120, int beatsPerBar = 4}) {
  final beat = 60 / bpm;
  final beats = <double>[];
  final downs = <double>[];
  for (var b = 0; b < bars * beatsPerBar; b++) {
    beats.add(b * beat);
    if (b % beatsPerBar == 0) downs.add(b * beat);
  }
  return BeatGrid(beats, downs, bpm, bars * beatsPerBar * beat);
}

/// 박만 있고 다운비트(마디)는 없는 그리드.
BeatGrid _beatsOnly({int count = 32, double bpm = 120}) {
  final beat = 60 / bpm;
  final beats = [for (var i = 0; i < count; i++) i * beat];
  return BeatGrid(beats, const [], bpm, count * beat);
}

void main() {
  setUp(() {
    spanish = false;
    korean = true;
    debugLocaleOverride = null;
  });
  tearDown(() {
    spanish = true;
    korean = false;
  });

  group('섹션 이름', () {
    test('한국어 버튼 이름은 인·절·프리·후렴·브릿지·아웃', () {
      expect(
        [for (final t in SectionType.values) t.label],
        ['인', '절', '프리', '후렴', '브릿지', '아웃'],
      );
      expect(
        [for (final t in SectionType.values) t.id],
        ['intro', 'verse', 'pre_chorus', 'chorus', 'bridge', 'outro'],
      );
    });

    test('스페인어·영어 이름도 채워져 있다', () {
      korean = false;
      spanish = true;
      final es = [for (final t in SectionType.values) t.label];
      spanish = false;
      final en = [for (final t in SectionType.values) t.label];
      expect(es, ['Intro', 'Verso', 'Pre', 'Coro', 'Puente', 'Outro']);
      expect(en, ['Intro', 'Verse', 'Pre', 'Chorus', 'Bridge', 'Outro']);
      expect(SectionType.byId('pre_chorus'), SectionType.preChorus);
      expect(SectionType.byId('nope'), isNull);
    });
  });

  group('박자 스냅', () {
    final g = _grid();

    test('가장 가까운 마디 첫 박으로 스냅한다', () {
      final a = snapToGrid(2.3, g);
      expect(a.sec, 2.0);
      expect(a.bar, 2);
      expect(a.snapped, isTrue);

      final b = snapToGrid(1.9, g);
      expect(b.sec, 2.0);
      expect(b.bar, 2);

      final c = snapToGrid(0.9, g);
      expect(c.sec, 0.0);
      expect(c.bar, 1);
    });

    test('두 마디에서 똑같이 멀면 앞 마디로 간다', () {
      // 1.0은 0초(1마디)와 2초(2마디)의 한가운데, 3.0은 2초와 4초의 한가운데.
      final a = snapToGrid(1.0, g);
      expect(a.sec, 0.0);
      expect(a.bar, 1);
      final b = snapToGrid(3.0, g);
      expect(b.sec, 2.0);
      expect(b.bar, 2);
    });

    test('곡 밖(처음 전·끝 뒤)은 첫 마디·마지막 마디로 붙는다', () {
      final a = snapToGrid(-0.4, g);
      expect(a.sec, 0.0);
      expect(a.bar, 1);
      final b = snapToGrid(15.0, g);
      expect(b.sec, 14.0);
      expect(b.bar, 8);
      final c = snapToGrid(99.0, g);
      expect(c.sec, 14.0);
      expect(c.bar, 8);
    });

    test('마디는 없고 박만 있으면 가장 가까운 박에 스냅한다', () {
      final g2 = _beatsOnly();
      expect(g2.bars, isEmpty);
      final a = snapToGrid(1.2, g2);
      expect(a.sec, 1.0);
      expect(a.bar, isNull);
      expect(a.snapped, isTrue);
      final b = snapToGrid(1.3, g2);
      expect(b.sec, 1.5);
      expect(b.bar, isNull);
      expect(b.snapped, isTrue);
    });

    test('박자가 없으면 누른 시각 그대로 둔다', () {
      final a = snapToGrid(3.21, null);
      expect(a.sec, 3.21);
      expect(a.bar, isNull);
      expect(a.snapped, isFalse);
      final empty = BeatGrid(const [], const [], 0, 0);
      final b = snapToGrid(3.21, empty);
      expect(b.sec, 3.21);
      expect(b.snapped, isFalse);
    });
  });

  group('마커 놓기', () {
    final g = _grid();

    test('탭한 시각이 마디로 스냅돼 저장된다', () {
      final res = SectionBook().add(SectionType.verse, 2.3, grid: g);
      expect(res.added, isTrue);
      final m = res.marker;
      expect(m.type, SectionType.verse);
      expect(m.label, '절');
      expect(m.startSec, 2.0);
      expect(m.startBar, 2);
      expect(m.endBar, 8); // 마지막 마커는 곡의 마지막 마디까지
      expect(m.snapped, isTrue);
      expect(m.id, 'verse');
      final book = res.book;
      expect(book.source, SectionBook.sourceBeats);
      expect(book.bpm, 120);
      expect(book.beatsPerBar, 4);
      expect(book.totalBars, 8);
      expect(book.markers, [m]);
    });

    test('뒤 마커가 들어오면 앞 마커의 endBar가 그 앞 마디까지로 줄어든다', () {
      var book = SectionBook();
      var r = book.add(SectionType.verse, 2.3, grid: g);
      book = r.book;
      expect(book.markers.single.endBar, 8);

      r = book.add(SectionType.chorus, 6.4, grid: g); // 6.0초 = 4마디
      book = r.book;
      expect(r.marker.startBar, 4);
      expect(book.markers.map((m) => m.startBar), [2, 4]);
      expect(book.markers.map((m) => m.endBar), [3, 8]);
      expect(book.markers.map((m) => m.id), ['verse', 'chorus']);
    });

    test('시간 순서와 상관없이 놓아도 startSec 순으로 정렬된다', () {
      var book = SectionBook();
      // 6마디(10초), 그다음 2마디(2초), 마지막으로 4마디(6초).
      book = book.add(SectionType.chorus, 10.2, grid: g).book;
      book = book.add(SectionType.verse, 2.2, grid: g).book;
      book = book.add(SectionType.chorus, 6.1, grid: g).book;
      expect(book.markers.map((m) => m.startBar), [2, 4, 6]);
      expect(book.markers.map((m) => m.endBar), [3, 5, 8]);
      // 같은 종류가 여럿이면 id에 번호가 붙는다.
      expect(book.markers.map((m) => m.id), ['verse', 'chorus', 'chorus-2']);
      expect(book.markers.map((m) => m.label), ['절', '후렴', '후렴']);
    });

    test('같은 종류를 같은 자리에서 두 번 누르면 하나만 남는다 (두 번 눌림)', () {
      final first = SectionBook().add(SectionType.chorus, 6.1, grid: g);
      // 같은 마디 안의 다른 시각(스냅하면 같은 마디 첫 박).
      final again = first.book.add(SectionType.chorus, 6.9, grid: g);
      expect(again.added, isFalse);
      expect(again.book, same(first.book));
      expect(again.marker, first.marker);
      expect(again.book.markers.length, 1);
    });

    test('같은 종류라도 다른 자리면 새로 하나 더 놓는다', () {
      var book = SectionBook().add(SectionType.chorus, 6.1, grid: g).book;
      final second = book.add(SectionType.chorus, 10.1, grid: g);
      expect(second.added, isTrue);
      book = second.book;
      expect(book.markers.length, 2);
      expect(book.markers.map((m) => m.startBar), [4, 6]);
      expect(book.markers.map((m) => m.id), ['chorus', 'chorus-2']);
      expect(book.markers.map((m) => m.label), ['후렴', '후렴']);
    });

    test('다른 종류는 같은 마디에 놓여도 둘 다 남는다', () {
      var book = SectionBook().add(SectionType.verse, 2.1, grid: g).book;
      final r = book.add(SectionType.preChorus, 2.6, grid: g); // 둘 다 2마디
      book = r.book;
      expect(book.markers.length, 2);
      expect(book.markers.map((m) => m.startBar), [2, 2]);
      expect(book.markers.map((m) => m.endBar), [2, 8]);
    });

    test('박자가 없으면 누른 시각 그대로, 스냅 없음으로 저장한다', () {
      final r = SectionBook().add(SectionType.bridge, 12.345);
      expect(r.added, isTrue);
      expect(r.marker.startSec, 12.345);
      expect(r.marker.startBar, isNull);
      expect(r.marker.endBar, isNull);
      expect(r.marker.snapped, isFalse);
      expect(r.book.source, SectionBook.sourceTime);
      expect(r.book.bpm, 0);
      expect(r.book.beatsPerBar, 0);
    });

    test('박자가 없을 때 같은 종류를 같은 시각에 두 번 누르면 하나만 남는다', () {
      final first = SectionBook().add(SectionType.intro, 0.0);
      final again = first.book.add(SectionType.intro, 0.01);
      expect(again.added, isFalse);
      expect(again.book.markers.length, 1);
      final later = first.book.add(SectionType.intro, 5.0);
      expect(later.added, isTrue);
      expect(later.book.markers.length, 2);
    });

    test('이름을 정해 놓고 놓을 수 있다', () {
      final r = SectionBook().add(
        SectionType.verse,
        2.1,
        grid: g,
        label: ' 2절 ',
      );
      expect(r.marker.label, '2절');
      final blank = SectionBook().add(
        SectionType.verse,
        2.1,
        grid: g,
        label: ' ',
      );
      expect(blank.marker.label, '절');
    });

    test('처음 놓는 마커는 1마디, 곡 끝에 가까운 탭은 마지막 마디', () {
      final a = SectionBook().add(SectionType.intro, 0.2, grid: g);
      expect(a.marker.startBar, 1);
      final b = SectionBook().add(SectionType.outro, 14.6, grid: g);
      expect(b.marker.startBar, 8);
      expect(b.marker.endBar, 8);
      expect(b.marker.startSec, 14.0);
    });
  });

  group('sections.json 저장과 읽기', () {
    SectionBook three() {
      final g = _grid();
      var book = SectionBook();
      book = book.add(SectionType.intro, 0.2, grid: g).book;
      book = book.add(SectionType.verse, 2.2, grid: g).book;
      book = book.add(SectionType.chorus, 6.2, grid: g).book;
      return book;
    }

    test('적힌 JSON 모양', () {
      final json = jsonDecode(three().toJson()) as Map<String, Object?>;
      expect(json['schemaVersion'], 1);
      expect(json['bpm'], 120);
      expect(json['beatsPerBar'], 4);
      expect(json['source'], 'beats');
      expect(json['totalBars'], 8);
      final sections = json['sections'] as List;
      expect(sections.length, 3);
      expect(sections[0], {
        'id': 'intro',
        'type': 'intro',
        'label': '인',
        'startBar': 1,
        'endBar': 1,
        'startSec': 0.0,
        'snapped': true,
      });
      expect((sections[1] as Map)['startSec'], 2.0);
      expect((sections[1] as Map)['endBar'], 3);
      expect((sections[2] as Map)['endBar'], 8);
    });

    test('쓰고 다시 읽으면 그대로다', () {
      final before = three();
      final after = SectionBook.parse(before.toJson());
      expect(after.markers, before.markers);
      expect(after.bpm, before.bpm);
      expect(after.beatsPerBar, before.beatsPerBar);
      expect(after.source, before.source);
      expect(after.totalBars, before.totalBars);
    });

    test('박자 없이 만든 책도 그대로 오간다', () {
      var book = SectionBook();
      book = book.add(SectionType.intro, 0.0).book;
      book = book.add(SectionType.chorus, 71.2341).book;
      final after = SectionBook.parse(book.toJson());
      expect(after.markers, book.markers);
      expect(after.source, SectionBook.sourceTime);
      expect(after.totalBars, isNull);
      expect(after.markers[1].startSec, 71.234); // 밀리초까지만 적는다
      expect(after.markers[1].snapped, isFalse);
    });

    test('섞여 있는 순서와 endBar는 읽을 때 다시 맞춘다', () {
      const raw = '''
{
  "schemaVersion": 1,
  "bpm": 72.5,
  "beatsPerBar": 4,
  "source": "beats",
  "totalBars": 36,
  "sections": [
    {"id": "x", "type": "chorus", "label": "후렴", "startBar": 17, "endBar": 99, "startSec": 53.0, "snapped": true},
    {"id": "y", "type": "intro", "label": "인", "startBar": 1, "endBar": 4, "startSec": 0.0, "snapped": true}
  ]
}
''';
      final book = SectionBook.parse(raw);
      expect(book.markers.map((m) => m.id), ['intro', 'chorus']);
      expect(book.markers.map((m) => m.endBar), [16, 36]);
      expect(book.bpm, 72.5);
      expect(book.totalBars, 36);
    });

    test('명세서 예시처럼 startBar만 적혀 있어도 읽는다', () {
      const raw = '''
{
  "schemaVersion": 1,
  "bpm": 72,
  "beatsPerBar": 4,
  "source": "beats",
  "sections": [
    { "id": "intro", "label": "전주", "type": "intro", "startBar": 1, "endBar": 4 },
    { "id": "c1", "label": "후렴", "type": "chorus", "startBar": 17, "endBar": 24 }
  ]
}
''';
      final book = SectionBook.parse(raw);
      expect(book.markers.length, 2);
      expect(book.markers[1].label, '후렴');
      expect(book.markers[1].startBar, 17);
      expect(book.markers[1].snapped, isTrue);
      expect(book.markers[1].startSec, 0.0); // 시각은 박자를 알면 withGrid가 채운다

      final g = _grid(bars: 20);
      final synced = book.withGrid(g);
      expect(synced.markers[1].startSec, g.bars[16].start);
      expect(synced.markers[1].endBar, 20);
      expect(synced.markers[0].endBar, 16);
      expect(synced.bpm, 120);
      expect(synced.totalBars, 20);
    });

    test('망가진 항목은 그 항목만 버리고 나머지는 살린다', () {
      const raw = '''
{
  "schemaVersion": 1,
  "bpm": "mucho",
  "beatsPerBar": null,
  "source": 7,
  "sections": [
    {"type": "chorus", "startSec": 10.0, "snapped": true},
    {"type": "nope", "startSec": 20.0},
    {"type": "verse"},
    {"type": "bridge", "startSec": "25"},
    "basura",
    null,
    {"type": "outro", "startSec": 30.0, "startBar": 0, "endBar": 3, "snapped": false},
    {"type": "intro", "startSec": 1.0, "snapped": "sí", "label": "  "}
  ]
}
''';
      final book = SectionBook.parse(raw);
      expect(book.markers.map((m) => m.type), [
        SectionType.intro,
        SectionType.chorus,
        SectionType.outro,
      ]);
      expect(book.bpm, 0);
      expect(book.beatsPerBar, 0);
      expect(book.source, SectionBook.sourceTime);
      // startBar 0은 없는 것으로 보고, endBar는 버린다.
      expect(book.markers[2].startBar, isNull);
      expect(book.markers[2].endBar, isNull);
      expect(book.markers[0].label, '인'); // 비어 있는 이름은 기본 이름
      expect(book.markers[1].id, 'chorus');
    });

    test('형식이 다르면 FormatException, load는 빈 책', () async {
      expect(() => SectionBook.parse('no es json'), throwsFormatException);
      expect(() => SectionBook.parse('[1,2]'), throwsFormatException);
      expect(
        () => SectionBook.parse('{"schemaVersion": 2, "sections": []}'),
        throwsFormatException,
      );
      expect(
        () => SectionBook.parse('{"sections": []}'),
        throwsFormatException,
      );

      final dir = Directory.systemTemp.createTempSync('open_stems_sections');
      addTearDown(() => dir.deleteSync(recursive: true));

      expect((await SectionBook.load(dir.path)).isEmpty, isTrue); // 파일 없음

      File('${dir.path}/sections.json').writeAsStringSync('{roto');
      expect((await SectionBook.load(dir.path)).isEmpty, isTrue); // 깨진 파일

      File('${dir.path}/sections.json')
          .writeAsStringSync('{"schemaVersion": 7, "sections": []}');
      expect((await SectionBook.load(dir.path)).isEmpty, isTrue); // 모르는 형식
    });

    test('파일로 저장하고 다시 읽는다 (임시 파일 안 남음)', () async {
      final dir = Directory.systemTemp.createTempSync('open_stems_sections');
      addTearDown(() => dir.deleteSync(recursive: true));
      final book = three();
      await book.save(dir.path);

      final f = File('${dir.path}/sections.json');
      expect(f.existsSync(), isTrue);
      expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
      expect(jsonDecode(f.readAsStringSync()), jsonDecode(book.toJson()));

      final loaded = await SectionBook.load(dir.path);
      expect(loaded.markers, book.markers);
      expect(loaded.source, book.source);
      expect(loaded.totalBars, book.totalBars);
    });

    test('연달아 저장해도 파일이 깨지지 않는다', () async {
      final dir = Directory.systemTemp.createTempSync('open_stems_sections');
      addTearDown(() => dir.deleteSync(recursive: true));
      final first = three();
      final second = first.remove(first.markers.last);
      await Future.wait([first.save(dir.path), second.save(dir.path)]);
      final loaded = await SectionBook.load(dir.path);
      expect(loaded.markers.length, anyOf(2, 3)); // 둘 중 하나가 온전히 남는다
      expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    });

    test('마커가 하나도 없으면 파일을 지운다', () async {
      final dir = Directory.systemTemp.createTempSync('open_stems_sections');
      addTearDown(() => dir.deleteSync(recursive: true));
      await three().save(dir.path);
      final f = File('${dir.path}/sections.json');
      expect(f.existsSync(), isTrue);
      await SectionBook().save(dir.path);
      expect(f.existsSync(), isFalse);
    });
  });

  group('고치기', () {
    final g = _grid();

    SectionBook withBars() {
      var book = SectionBook();
      book = book.add(SectionType.verse, 2.1, grid: g).book; // 2마디
      book = book.add(SectionType.chorus, 10.1, grid: g).book; // 6마디
      return book;
    }

    test('이름 바꾸기: 다듬고, 비우면 기본 이름으로', () {
      final book = withBars();
      final verse = book.markers.first;
      final renamed = book.rename(verse, ' 2절 ');
      expect(renamed.markers.first.label, '2절');
      expect(renamed.markers.first.startBar, 2);
      expect(renamed.markers.first.endBar, verse.endBar);
      expect(renamed.markers.first.id, 'verse');

      final back = renamed.rename(renamed.markers.first, '  ');
      expect(back.markers.first.label, '절');

      expect(renamed.rename(renamed.markers.first, '2절'), same(renamed));
      expect(renamed.rename(verse, '1절'), same(renamed)); // 없는 마커(바뀐 이름)
    });

    test('삭제하면 뒤 마커의 endBar가 다시 이어진다', () {
      var book = SectionBook();
      book = book.add(SectionType.intro, 0.1, grid: g).book; // 1마디
      book = book.add(SectionType.verse, 2.1, grid: g).book; // 2마디
      book = book.add(SectionType.chorus, 6.1, grid: g).book; // 4마디
      expect(book.markers.map((m) => m.endBar), [1, 3, 8]);

      final middle = book.markers[1];
      final removed = book.remove(middle);
      expect(removed.markers.map((m) => m.startBar), [1, 4]);
      expect(removed.markers.map((m) => m.endBar), [3, 8]);
      expect(removed.markers.map((m) => m.id), ['intro', 'chorus']);
      expect(removed.markers.length, 2);

      // 마지막 마커를 지우면 앞 마커가 곡 끝까지 이어진다.
      final last = removed.remove(removed.markers.last);
      expect(last.markers.single.endBar, 8);

      // 없는 마커는 그대로.
      expect(book.remove(middle.copyWith(label: '없음')), same(book));
    });

    test('전부 지우면 빈 책', () {
      var book = withBars();
      for (final m in [...book.markers]) {
        book = book.remove(m);
      }
      expect(book.isEmpty, isTrue);
      expect(book.totalBars, 8); // 박자 정보는 남는다
    });

    test('다시 검출한 박자에 맞춰 시작 시각을 옮긴다 (withGrid)', () {
      final book = withBars();
      // 마디가 더 짧아진 새 타임라인(150 BPM → 박 0.4초, 마디 1.6초)
      final fast = _grid(bars: 12, bpm: 150);
      final synced = book.withGrid(fast);
      expect(synced.markers[0].startSec, fast.bars[1].start); // 2마디 → 1.6초
      expect(synced.markers[0].startBar, 2);
      expect(synced.markers[1].startBar, 6);
      expect(synced.markers[1].endBar, 12);
      expect(synced.totalBars, 12);
      expect(synced.bpm, 150);
      expect(synced.beatsPerBar, 4);
      expect(synced.source, SectionBook.sourceBeats);
    });

    test('withGrid: 박자가 없으면 그대로, 시각만 찍은 마커는 건드리지 않는다', () {
      final book = withBars();
      expect(book.withGrid(null), same(book));
      expect(book.withGrid(_beatsOnly()), same(book));

      final timeOnly = SectionBook().add(SectionType.bridge, 4.4).book;
      final synced = timeOnly.withGrid(g);
      expect(synced.markers.single.startSec, 4.4);
      expect(synced.markers.single.startBar, isNull);
      expect(synced.markers.single.snapped, isFalse);
      expect(synced.totalBars, 8); // 박자 정보는 붙는다
    });

    test('withGrid: 지금 마디 수보다 뒤에 있는 마커는 그대로 둔다', () {
      final book = withBars();
      final short = _grid(bars: 4); // 6마디 마커가 곡 밖
      final synced = book.withGrid(short);
      expect(synced.markers[1].startSec, 10.0); // 6마디 시각 그대로
      expect(synced.markers[1].startBar, 6);
      expect(synced.totalBars, 4);
    });

    test('지금 재생 위치가 어느 마커 구간인지 알려 준다', () {
      final book = withBars(); // 2초(2마디), 10초(6마디)
      expect(book.playingIndex(0.0), -1);
      expect(book.playingIndex(2.0), 0);
      expect(book.playingIndex(9.99), 0);
      expect(book.playingIndex(10.0), 1);
      expect(book.playingIndex(300.0), 1);
    });
  });

  group('SectionNotebook: 편집 세션', () {
    final g = _grid(); // 120 BPM 4/4: 마디 2초

    test('저장본을 읽기 전에는 편집이 아무것도 하지 않는다', () {
      final nb = SectionNotebook();
      expect(nb.loaded, isFalse);
      expect(nb.add(SectionType.verse, 2.1, grid: g), isNull);
      expect(nb.book.isEmpty, isTrue);
      expect(nb.canUndo, isFalse);

      final saved = SectionBook().add(SectionType.chorus, 6.1, grid: g).book;
      // 읽기 전에는 삭제·이름 바꾸기·되돌리기도 막힌다.
      expect(nb.remove(saved.markers.first), isFalse);
      expect(nb.rename(saved.markers.first, 'x'), isFalse);
      expect(nb.undo(), isFalse);
      // 읽기 전에 박자가 바뀌어도 아무 일 없다.
      nb.setGrid(g);
      expect(nb.book.isEmpty, isTrue);

      // 다 읽으면 저장본이 그대로 지금 책이 된다.
      nb.load(saved, null);
      expect(nb.loaded, isTrue);
      expect(nb.book.markers.single.type, SectionType.chorus);
      expect(nb.book.markers.single.startSec, 6.0);
      expect(nb.canUndo, isFalse);
    });

    test('읽기 전에 누른 추가는 저장본을 채택할 때 사라진다(파일을 덮지 않는다)', () {
      final nb = SectionNotebook();
      // 비동기 로딩이 끝나기 전에 사용자가 절 버튼을 눌렀다.
      expect(nb.add(SectionType.verse, 2.1, grid: g), isNull);
      final saved = SectionBook().add(SectionType.intro, 0.1, grid: g).book;
      nb.load(saved, g);
      expect(nb.book.markers.single.type, SectionType.intro); // 저장돼 있던 인만 남는다
      expect(nb.book.markers.single.startSec, 0.0);
    });

    test('읽고 나면 추가·삭제·이름 바꾸기·되돌리기가 되고, 기록을 쌓는다', () {
      final nb = SectionNotebook()..load(SectionBook(), g);
      final res = nb.add(SectionType.verse, 2.1, grid: g)!;
      expect(res.added, isTrue);
      expect(nb.book.markers.single.startBar, 2);
      expect(nb.canUndo, isTrue);

      // 같은 자리에 같은 섹션은 두 번 놓지 않는다.
      final dup = nb.add(SectionType.verse, 2.4, grid: g)!;
      expect(dup.added, isFalse);
      expect(nb.book.markers.length, 1);

      nb.add(SectionType.chorus, 10.1, grid: g); // 6마디
      expect(nb.book.markers.map((m) => m.startBar), [2, 6]);

      final chorus = nb.book.markers.last;
      expect(nb.rename(chorus, '마지막 후렴'), isTrue);
      expect(nb.book.markers.last.label, '마지막 후렴');
      expect(nb.rename(nb.book.markers.last, '마지막 후렴'), isFalse); // 그대로면 거짓

      expect(nb.remove(nb.book.markers.first), isTrue);
      expect(nb.book.markers.single.startBar, 6);
      expect(nb.remove(chorus), isFalse); // 이미 없는(바뀐) 마커

      expect(nb.undo(), isTrue); // 삭제 되돌리기
      expect(nb.book.markers.length, 2);
      expect(nb.undo(), isTrue); // 이름 바꾸기 되돌리기
      expect(nb.book.markers.last.label, '후렴');
      expect(nb.undo(), isTrue); // 후렴 추가 되돌리기
      expect(nb.book.markers.length, 1);
      expect(nb.undo(), isTrue); // 절 추가 되돌리기
      expect(nb.book.isEmpty, isTrue);
      expect(nb.undo(), isFalse);
    });

    test('기록은 historyMax개까지만 남긴다', () {
      final nb = SectionNotebook(historyMax: 2)..load(SectionBook(), g);
      nb.add(SectionType.intro, 0.1, grid: g);
      nb.add(SectionType.verse, 2.1, grid: g);
      nb.add(SectionType.chorus, 6.1, grid: g);
      expect(nb.undo(), isTrue);
      expect(nb.undo(), isTrue);
      expect(nb.undo(), isFalse); // 처음 기록은 밀려났다
      expect(nb.book.markers.length, 1);
    });

    test('박자를 고치면 되돌리기 기록도 새 그리드에 맞춘다', () {
      final nb = SectionNotebook()..load(SectionBook(), g);
      nb.add(SectionType.verse, 2.1, grid: g); // 2마디 = 2.0초 (120 BPM)
      nb.add(SectionType.chorus, 10.1, grid: g); // 6마디 = 10.0초
      expect(nb.book.markers.map((m) => m.startSec), [2.0, 10.0]);

      // «Marca el 1» 보정: 150 BPM 그리드로 바뀜(마디 1.6초).
      final fast = _grid(bars: 12, bpm: 150);
      nb.setGrid(fast);
      expect(nb.book.markers[0].startSec, closeTo(fast.bars[1].start, 0.001));
      expect(nb.book.markers[1].startSec, closeTo(fast.bars[5].start, 0.001));

      // 되돌리면 절 하나만 남은 책: 옛 그리드(2.0초)가 아니라 새 그리드의 2마디여야 한다.
      expect(nb.undo(), isTrue);
      expect(nb.book.markers.single.type, SectionType.verse);
      expect(nb.book.markers.single.startBar, 2);
      expect(
        nb.book.markers.single.startSec,
        closeTo(fast.bars[1].start, 0.001),
      );
      expect(nb.book.bpm, 150);
      expect(nb.book.totalBars, 12);

      expect(nb.undo(), isTrue);
      expect(nb.book.isEmpty, isTrue);
    });

    test('되돌리기 기록의 여러 단계 모두 새 그리드로 맞춰진다', () {
      final nb = SectionNotebook()..load(SectionBook(), g);
      nb.add(SectionType.verse, 2.1, grid: g); // 2마디 (2.0초)
      nb.add(SectionType.chorus, 6.1, grid: g); // 4마디 (6.0초)
      nb.remove(nb.book.markers.first); // 절 삭제 → 후렴만
      final fast = _grid(bars: 12, bpm: 150); // 4마디 = 4.8초
      nb.setGrid(fast);
      expect(
        nb.book.markers.single.startSec,
        closeTo(fast.bars[3].start, 0.001),
      );

      // 삭제 되돌리기: 두 마커 모두 새 그리드 시각으로 돌아온다.
      expect(nb.undo(), isTrue);
      expect(nb.book.markers.length, 2);
      expect(nb.book.markers[0].startSec, closeTo(fast.bars[1].start, 0.001));
      expect(nb.book.markers[1].startSec, closeTo(fast.bars[3].start, 0.001));
      expect(nb.book.markers.map((m) => m.startBar), [2, 4]);
    });
  });
}
