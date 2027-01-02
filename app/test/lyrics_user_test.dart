// 사용자 가사: 텍스트 붙여넣기 · .lrc 파싱/직렬화 · 섹션 헤더 · 반복 문단 자동 추천 · 저장.
// 가사는 전부 지어낸 문장이다(실제 가사 없음).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_stems/engine/lyrics.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/engine/song_import.dart';

void main() {
  group('parseText — 붙여넣은 가사와 섹션 헤더', () {
    test('빈 줄로 문단(para)을 나누고 줄마다 하나의 단어로 담는다', () {
      final l = Lyrics.parseText('첫 줄\n둘째 줄\n\n새 문단');
      expect(l.lines.map((x) => x.text), ['첫 줄', '둘째 줄', '새 문단']);
      expect(l.lines.map((x) => x.para), [0, 0, 1]);
      expect(l.source, Lyrics.sourceText);
      expect(l.isUserLyrics, isTrue);
      expect(l.manual, isTrue);
      expect(l.hasTiming, isFalse); // 시간은 아직 없음
      expect(l.hasSectionTags, isFalse);
      expect(l.lines.every((x) => x.at == null), isTrue);
    });

    test('한국어 헤더: [인] [절] [1절] [프리] [후렴] [싸비] [브릿지] [아웃]', () {
      final l = Lyrics.parseText('''
[인]
전주 가락

[1절]
첫 절 가사 하나
첫 절 가사 둘

[프리]
올라가는 구간

[싸비]
반복되는 후렴 하나
반복되는 후렴 둘

[브릿지]
분위기가 바뀌는 곳

[아웃]
끝나는 곳
''');
      expect(l.lines.map((x) => x.text), [
        '전주 가락',
        '첫 절 가사 하나',
        '첫 절 가사 둘',
        '올라가는 구간',
        '반복되는 후렴 하나',
        '반복되는 후렴 둘',
        '분위기가 바뀌는 곳',
        '끝나는 곳',
      ]);
      expect(l.lines.map((x) => x.section), [
        SectionType.intro,
        SectionType.verse,
        SectionType.verse,
        SectionType.preChorus,
        SectionType.chorus,
        SectionType.chorus,
        SectionType.bridge,
        SectionType.outro,
      ]);
      // 헤더 줄 자체는 가사로 남지 않는다.
      expect(l.lines.any((x) => x.text.contains('[')), isFalse);
      expect(l.hasSectionTags, isTrue);
      // 헤더도 문단을 새로 연다.
      expect(l.lines.map((x) => x.para), [0, 1, 1, 2, 3, 3, 4, 5]);
    });

    test('영문/스페인어 헤더와 [싸비]는 후렴(chorus)으로 매핑된다', () {
      expect(Lyrics.sectionHeader('[Intro]'), SectionType.intro);
      expect(Lyrics.sectionHeader('[Verse 1]'), SectionType.verse);
      expect(Lyrics.sectionHeader('[Verse 2]'), SectionType.verse);
      expect(Lyrics.sectionHeader('[Pre-Chorus]'), SectionType.preChorus);
      expect(Lyrics.sectionHeader('[Chorus]'), SectionType.chorus);
      expect(Lyrics.sectionHeader('[Bridge]'), SectionType.bridge);
      expect(Lyrics.sectionHeader('[Outro]'), SectionType.outro);
      expect(Lyrics.sectionHeader('[Estribillo]'), SectionType.chorus);
      expect(Lyrics.sectionHeader('[Puente]'), SectionType.bridge);
      expect(Lyrics.sectionHeader('[싸비]'), SectionType.chorus);
      expect(Lyrics.sectionHeader('[후렴]'), SectionType.chorus);
      expect(Lyrics.sectionHeader('[브릿지]'), SectionType.bridge);
      expect(Lyrics.sectionHeader('[아웃]'), SectionType.outro);
      expect(Lyrics.sectionHeader('[2절]'), SectionType.verse);
      // 시간 태그·메타데이터·평범한 줄은 헤더가 아니다.
      expect(Lyrics.sectionHeader('[00:12.34]'), isNull);
      expect(Lyrics.sectionHeader('[ti:제목]'), isNull);
      expect(Lyrics.sectionHeader('[ar:가수]'), isNull);
      expect(Lyrics.sectionHeader('그냥 가사 줄'), isNull);
      expect(Lyrics.sectionHeader('[알 수 없는 괄호]'), isNull);
    });

    test('헤더가 없으면 모든 줄에 태그가 없고, 모르는 괄호 줄은 가사로 남는다', () {
      final l = Lyrics.parseText('가사 하나\n[알 수 없는 괄호]\n가사 둘');
      expect(l.lines.map((x) => x.text), ['가사 하나', '[알 수 없는 괄호]', '가사 둘']);
      expect(l.hasSectionTags, isFalse);
    });

    test('빈 글·공백만 있는 글은 빈 가사', () {
      expect(Lyrics.parseText('   \n\n  ').lines, isEmpty);
    });
  });

  group('parseLrc — .lrc 호환 파싱', () {
    test('[mm:ss.xx] 와 [mm:ss.xxx] 를 읽고 순서대로 세운다', () {
      final l = Lyrics.parseLrc('''
[ti:테스트 곡]
[ar:테스트]
[00:12.34]첫 번째 줄
[00:15.123]두 번째 줄
[01:02.5]세 번째 줄
''');
      expect(l.source, Lyrics.sourceLrc);
      expect(l.isUserLyrics, isTrue);
      expect(l.hasTiming, isTrue);
      expect(l.lines.map((x) => x.text), ['첫 번째 줄', '두 번째 줄', '세 번째 줄']);
      expect(l.lines.map((x) => x.at), [12.34, 15.123, 62.5]);
      expect(l.lines.map((x) => x.start), [12.34, 15.123, 62.5]);
      // 끝은 다음 줄이 시작하는 시간.
      expect(l.lines[0].end, closeTo(15.123, 1e-9));
      expect(l.lines[1].end, closeTo(62.5, 1e-9));
      expect(l.lines[2].end, closeTo(66.5, 1e-9));
    });

    test('한 줄에 여러 타임스탬프가 있으면 그 시간마다 같은 가사가 나온다', () {
      final l = Lyrics.parseLrc('[00:10.00][00:30.00]반복 후렴\n[00:20.00]중간 절');
      expect(l.lines.map((x) => x.text), ['반복 후렴', '중간 절', '반복 후렴']);
      expect(l.lines.map((x) => x.at), [10.0, 20.0, 30.0]);
    });

    test('빈 줄·메타 태그·빈 타임스탬프 줄은 안전하게 건너뛴다', () {
      final l = Lyrics.parseLrc('''
[ti:Título de prueba]

[00:01.00]

[offset:500]

[00:05.00]가사 하나
[00:09.00]가사 둘
''');
      expect(l.lines.map((x) => x.text), ['가사 하나', '가사 둘']);
      expect(l.lines.map((x) => x.at), [5.0, 9.0]);
    });

    test('LRC 안의 섹션 헤더([Chorus], [후렴], [싸비])는 아래 줄들에 붙는다', () {
      final l = Lyrics.parseLrc('''
[Verse 1]
[00:01.00]절 가사 하나
[00:05.00]절 가사 둘

[싸비]
[00:10.00]후렴 가사 하나
[00:14.00]후렴 가사 둘
[00:40.00]다시 후렴 하나
[00:44.00]다시 후렴 둘
''');
      expect(l.lines.map((x) => x.section), [
        SectionType.verse,
        SectionType.verse,
        SectionType.chorus,
        SectionType.chorus,
        SectionType.chorus,
        SectionType.chorus,
      ]);
    });

    test('parseAny: 시간 태그가 있으면 .lrc로, 없으면 텍스트로 읽는다', () {
      expect(Lyrics.parseAny('[00:05.00]가사').source, Lyrics.sourceLrc);
      expect(Lyrics.parseAny('[후렴]\n가사').source, Lyrics.sourceText);
      expect(Lyrics.parseAny('평범한 가사\n둘째 줄').lines.length, 2);
    });

    test('깨진 줄이 섞여도 나머지는 읽는다', () {
      final l = Lyrics.parseLrc(
        '[00:01.00]괜찮은 줄\n[00:abc]이상한 줄\n[00:03.00]다른 줄',
      );
      expect(l.lines.map((x) => x.text), contains('괜찮은 줄'));
      expect(l.lines.map((x) => x.text), contains('다른 줄'));
    });
  });

  group('toLrc · JSON 왕복', () {
    Lyrics sample() => Lyrics.parseLrc('''
[Verse]
[00:01.50]첫 줄 가사
[00:05.25]둘째 줄 가사

[Chorus]
[00:09.00]후렴 가사 하나
[00:12.75]후렴 가사 둘
''');

    test('toLrc → parseLrc 왕복에서 글·시간·섹션·문단이 유지된다', () {
      final a = sample();
      final lrc = a.toLrc();
      expect(lrc, contains('[Verse]'));
      expect(lrc, contains('[Chorus]'));
      expect(lrc, contains('[00:01.50] 첫 줄 가사'));
      expect(
        RegExp(r'^\[\d{2}:\d{2}\.\d{2}\] ', multiLine: true).hasMatch(lrc),
        isTrue,
      );
      final b = Lyrics.parseLrc(lrc);
      expect(b.lines.map((x) => x.text), a.lines.map((x) => x.text));
      expect(b.lines.map((x) => x.section), a.lines.map((x) => x.section));
      expect(b.lines.map((x) => x.para), a.lines.map((x) => x.para));
      for (var i = 0; i < a.lines.length; i++) {
        expect(b.lines[i].at, closeTo(a.lines[i].at!, 0.006));
      }
    });

    test('lyrics.json 왕복: at·section·para·source가 남고 하위 호환 필드도 있다', () {
      final a = sample();
      final j = jsonDecode(a.toJson()) as Map<String, dynamic>;
      expect(j['source'], 'lrc');
      expect(j['manual'], true);
      final line = (j['lines'] as List).first as Map<String, dynamic>;
      expect(line['at'], 1.5);
      expect(line['section'], 'verse');
      expect(line['words'], [
        [1.5, '첫 줄 가사'],
      ]);
      final b = Lyrics.parse(a.toJson());
      expect(b.source, Lyrics.sourceLrc);
      expect(b.lines.map((x) => x.at), a.lines.map((x) => x.at));
      expect(b.lines.map((x) => x.section), a.lines.map((x) => x.section));
      expect(b.lines.map((x) => x.para), a.lines.map((x) => x.para));
    });

    test('태그 없는 예전 lyrics.json(Whisper)은 그대로 읽힌다', () {
      const old =
          '{"language":"ko","length":30.0,"lines":['
          '{"start":2.0,"end":5.0,"words":[[2.0,"옛"],[2.5,"가사"]]}]}';
      final l = Lyrics.parse(old);
      expect(l.source, Lyrics.sourceHeard);
      expect(l.isUserLyrics, isFalse);
      expect(l.manual, isFalse);
      expect(l.hasTiming, isTrue);
      expect(l.lines.single.section, isNull);
      expect(l.lines.single.para, 0);
      expect(l.lines.single.at, isNull);
      expect(l.lineAt(2.0), 0);
    });

    test('수동 정렬(heard) 파일은 source 없이도 heard로, manual로 읽힌다', () {
      final l = Lyrics.parse(
        '{"language":"es","length":10.0,"manual":true,"lines":['
        '{"start":1.0,"end":4.0,"words":[[1.0,"sol"],[2.0,"luna"]]}]}',
      );
      expect(l.source, Lyrics.sourceHeard);
      expect(l.isUserLyrics, isFalse);
      expect(l.manual, isTrue);
      expect(l.lines.single.words.length, 2);
    });
  });

  group('수동 싱크 — 줄 시간', () {
    test('withLineTime으로 시간을 찍고 lineAt·linesNowNext가 그 줄을 찾는다', () {
      var l = Lyrics.parseText('첫 줄\n둘째 줄\n셋째 줄');
      expect(l.lineAt(5), -1);
      l = l.withLineTime(0, 2.5).withLineTime(1, 6.0).withLineTime(2, 9.5);
      expect(l.hasTiming, isTrue);
      expect(l.lines.map((x) => x.at), [2.5, 6.0, 9.5]);
      expect(l.lines[0].end, 6.0); // 다음 줄 시작으로 끝이 맞춰진다
      expect(l.lineAt(1.0), -1);
      expect(l.lineAt(2.5), 0);
      expect(l.lineAt(5.9), 0);
      expect(l.lineAt(6.0), 1);
      expect(l.lineAt(100), 2);
      expect(l.linesNowNext(1.0), (now: -1, next: 0));
      expect(l.linesNowNext(6.5), (now: 1, next: 2));
      expect(l.linesNowNext(10), (now: 2, next: -1));
    });

    test('줄 일부만 시간이 있으면 그 줄들만 센다', () {
      final l = Lyrics.parseText('a\nb\nc').withLineTime(1, 4.0);
      expect(l.hasTiming, isTrue);
      expect(l.lineAt(0), -1);
      expect(l.lineAt(4.0), 1);
      expect(l.lineAt(50), 1);
      expect(l.lines[0].at, isNull);
    });

    test('withLineTime(i, null)은 그 줄의 시간을 지우고, withTimesCleared는 전부', () {
      var l = Lyrics.parseText('a\nb').withLineTime(0, 1).withLineTime(1, 2);
      l = l.withLineTime(0, null);
      expect(l.lines.map((x) => x.at), [null, 2.0]);
      expect(l.hasTiming, isTrue);
      final cleared = l.withTimesCleared();
      expect(cleared.hasTiming, isFalse);
      expect(cleared.lines.map((x) => x.text), ['a', 'b']);
      expect(
        cleared.lines.every((x) => x.at == null && x.words.first.time == 0),
        isTrue,
      );
    });

    test('시간을 찍어도 섹션 태그·문단은 그대로 남는다', () {
      final l = Lyrics.parseText('[후렴]\n가사 하나\n가사 둘')
          .withLineTime(0, 3.0)
          .withLineTime(1, 7.0);
      expect(l.lines.map((x) => x.section), [
        SectionType.chorus,
        SectionType.chorus,
      ]);
      expect(l.lines.map((x) => x.para), [0, 0]);
    });

    test('withLineSection·withSections는 태그를 붙이고 지우고 덮어쓴다', () {
      final base = Lyrics.parseText('a\nb\nc');
      final one = base.withLineSection(1, SectionType.chorus);
      expect(one.lines.map((x) => x.section), [null, SectionType.chorus, null]);
      expect(base.lines.map((x) => x.section), [null, null, null]); // 원본 불변
      final cleared = one.withLineSection(1, null);
      expect(cleared.hasSectionTags, isFalse);
      final all = base.withSections({
        0: SectionType.verse,
        1: SectionType.chorus,
        2: SectionType.bridge,
      }, clearOthers: true);
      expect(all.lines.map((x) => x.section), [
        SectionType.verse,
        SectionType.chorus,
        SectionType.bridge,
      ]);
      final partial = one.withSections({2: SectionType.bridge});
      expect(partial.lines.map((x) => x.section), [
        null,
        SectionType.chorus,
        SectionType.bridge,
      ]);
    });
  });

  group('구간 자동 추천 — 반복 문단은 후렴(싸비)', () {
    const text = '''
첫 절 앞줄
첫 절 뒷줄
첫 절 셋째 줄
첫 절 넷째 줄

같은 후렴 하나
같은 후렴 둘

둘째 절 앞줄
둘째 절 뒷줄
둘째 절 셋째 줄
둘째 절 넷째 줄

같은 후렴 하나
같은 후렴 둘

짧은 브릿지
''';

    test('반복 블록 → 후렴, 앞쪽 비중복 → 절, 뒤쪽 짧은 비중복 → 브릿지', () {
      final l = Lyrics.parseText(text);
      final blocks = l.suggestSectionBlocks();
      expect(blocks.map((b) => b.type), [
        SectionType.verse,
        SectionType.chorus,
        SectionType.verse,
        SectionType.chorus,
        SectionType.bridge,
      ]);
      expect(blocks.map((b) => b.repeated), [false, true, false, true, false]);
      expect(blocks.map((b) => b.lines.length), [4, 2, 4, 2, 1]);
      final map = l.suggestSections();
      expect(map.length, l.lines.length);
      expect(map[0], SectionType.verse);
      expect(map[4], SectionType.chorus);
      expect(map[12], SectionType.bridge);
    });

    test('공백·문장부호만 다른 반복도 같은 블록으로 본다', () {
      final l = Lyrics.parseText('후렴 가사!\n\n다른 절 가사\n\n후렴  가사');
      final types = l.suggestSectionBlocks().map((b) => b.type).toList();
      expect(types, [
        SectionType.chorus,
        SectionType.verse,
        SectionType.chorus,
      ]);
    });

    test('후렴이 없는 글: 앞 절은 절, 뒤의 짧은 블록은 브릿지', () {
      final l = Lyrics.parseText('''
절 하나
절 둘
절 셋

절 넷
절 다섯
절 여섯

짧은 끝
''');
      final types = l.suggestSectionBlocks().map((b) => b.type).toList();
      expect(types, [SectionType.verse, SectionType.verse, SectionType.bridge]);
    });

    test('문단이 하나면 절로 추천한다(빈 추천 없음)', () {
      final l = Lyrics.parseText('한 줄\n두 줄');
      final b = l.suggestSectionBlocks();
      expect(b.length, 1);
      expect(b.single.type, SectionType.verse);
    });

    test('빈 가사는 추천이 없다', () {
      expect(Lyrics.parseText('').suggestSectionBlocks(), isEmpty);
      expect(Lyrics.parseText('').suggestSections(), isEmpty);
    });

    test('추천을 적용해도 원래 태그는 사용자가 적용하기 전까지 그대로다', () {
      final l = Lyrics.parseText(text);
      expect(l.hasSectionTags, isFalse);
      final applied = l.withSections(l.suggestSections(), clearOthers: true);
      expect(applied.lines[4].section, SectionType.chorus);
      expect(applied.lines[12].section, SectionType.bridge);
      expect(l.hasSectionTags, isFalse); // 원본 불변
      // 되돌리기: 적용 전 가사로 그대로 돌아갈 수 있다.
      expect(
        applied.withSections(const {}, clearOthers: true).hasSectionTags,
        isFalse,
      );
    });
  });

  group('저장 — lyrics.json + lyrics.lrc, 폴더 호환', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('lw_lyrics_user_');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('saveUser는 lyrics.json과 lyrics.lrc를 쓰고 cached가 다시 읽는다', () async {
      final l = Lyrics.parseLrc('[Verse]\n[00:01.00]가사 하나\n[00:03.50]가사 둘');
      final saved = Lyrics.saveUser(dir.path, l);
      expect(File('${dir.path}/lyrics.json').existsSync(), isTrue);
      expect(File('${dir.path}/lyrics.lrc').existsSync(), isTrue);
      expect(
        File('${dir.path}/lyrics.lrc').readAsStringSync(),
        contains('[Verse]'),
      );
      expect(saved.lines.first.end, 3.5);

      final back = await Lyrics.cached(dir.path);
      expect(back, isNotNull);
      expect(back!.source, Lyrics.sourceLrc);
      expect(back.lines.map((x) => x.text), ['가사 하나', '가사 둘']);
      expect(back.lines.map((x) => x.at), [1.0, 3.5]);
      expect(back.lines.first.section, SectionType.verse);
    });

    test('싱크 없는 사용자 가사는 lyrics.json만 남기고 낡은 .lrc는 지운다', () async {
      Lyrics.saveUser(dir.path, Lyrics.parseLrc('[00:01.00]가사'));
      expect(File('${dir.path}/lyrics.lrc').existsSync(), isTrue);
      final plain = Lyrics.parseText('시간 없는 가사');
      final saved = Lyrics.saveUser(dir.path, plain);
      expect(saved.hasTiming, isFalse);
      expect(File('${dir.path}/lyrics.lrc').existsSync(), isFalse);
      final back = await Lyrics.cached(dir.path);
      expect(back!.lines.single.text, '시간 없는 가사');
      expect(back.hasTiming, isFalse);
    });

    test('lyrics.json이 없으면 lyrics.lrc만 있어도 읽는다', () async {
      File('${dir.path}/lyrics.lrc')
          .writeAsStringSync('[00:02.00]엘알씨 가사\n[00:05.00]둘째 줄');
      final l = await Lyrics.cached(dir.path);
      expect(l, isNotNull);
      expect(l!.source, Lyrics.sourceLrc);
      expect(l.lines.map((x) => x.text), ['엘알씨 가사', '둘째 줄']);
    });

    test('둘 다 없거나 깨졌으면 null', () async {
      expect(await Lyrics.cached(dir.path), isNull);
      File('${dir.path}/lyrics.json').writeAsStringSync('{roto');
      File('${dir.path}/lyrics.lrc').writeAsStringSync('');
      expect(await Lyrics.cached(dir.path), isNull);
    });

    test('songDataFiles에 lyrics.lrc가 들어 있다', () {
      // 폴더 내보내기/가져오기가 .lrc도 함께 옮기는지(순수 상수).
      expect(songDataFiles.contains('lyrics.lrc'), isTrue);
      expect(songDataFiles.contains('lyrics.json'), isTrue);
      expect(songDataFiles.contains('sections.json'), isTrue);
    });
  });
}
