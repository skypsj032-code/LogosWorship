// AR/MR 짝 연결: song.json의 pair id, 하위 호환(짝 없음), 공유 메타(섹션·가사) 복사/미러.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_stems/engine/song_pair.dart';
import 'package:open_stems/engine/track_kind.dart';

Directory _song(String root, String name, {TrackKind? kind}) {
  final d = Directory('$root/$name')..createSync(recursive: true);
  if (kind != null) TrackKindStore.save(d.path, kind);
  return d;
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('lw_pair_'));
  tearDown(() => root.deleteSync(recursive: true));

  group('SongPairStore — 연결/해제/하위 호환', () {
    test('짝 없는 곡은 pair id도 상대도 없다(예전과 같은 단일 곡)', () {
      final a = _song(root.path, '은혜 MR', kind: TrackKind.mr);
      expect(SongPairStore.pairIdOf(a.path), isNull);
      expect(SongPairStore.partnerOf(root.path, a.path), isNull);
    });

    test('link: 두 곡에 같은 pair id를 쓰고 kind는 그대로 둔다', () {
      final a = _song(root.path, '은혜 AR', kind: TrackKind.ar);
      final b = _song(root.path, '은혜 MR', kind: TrackKind.mr);
      expect(SongPairStore.link(a.path, b.path), isTrue);
      final idA = SongPairStore.pairIdOf(a.path);
      final idB = SongPairStore.pairIdOf(b.path);
      expect(idA, isNotNull);
      expect(idA, idB);
      expect(SongPairStore.partnerOf(root.path, a.path), b.path);
      expect(SongPairStore.partnerOf(root.path, b.path), a.path);
      final ja = jsonDecode(File('${a.path}/song.json').readAsStringSync());
      final jb = jsonDecode(File('${b.path}/song.json').readAsStringSync());
      expect(ja['kind'], 'ar');
      expect(jb['kind'], 'mr');
    });

    test('연결 뒤 TrackKindStore.save를 써도 pair id가 지워지지 않는다', () {
      final a = _song(root.path, 'AR', kind: TrackKind.ar);
      final b = _song(root.path, 'MR', kind: TrackKind.mr);
      SongPairStore.link(a.path, b.path);
      expect(TrackKindStore.save(a.path, TrackKind.mr), isTrue);
      final j = jsonDecode(File('${a.path}/song.json').readAsStringSync());
      expect(j['kind'], 'mr');
      expect(j['pair'], SongPairStore.pairIdOf(b.path));
      expect(SongPairStore.partnerOf(root.path, a.path), b.path);
    });

    test('짝 없는 곡에 kind를 저장하면 song.json은 예전처럼 kind만 갖는다', () {
      final a = _song(root.path, '은혜');
      TrackKindStore.save(a.path, TrackKind.ar);
      expect(jsonDecode(File('${a.path}/song.json').readAsStringSync()), {
        'kind': 'ar',
      });
    });

    test('link는 자기 자신·없는 폴더를 거절한다', () {
      final a = _song(root.path, '하나');
      expect(SongPairStore.link(a.path, a.path), isFalse);
      expect(SongPairStore.link(a.path, '${root.path}/없는 곡'), isFalse);
      expect(SongPairStore.pairIdOf(a.path), isNull);
    });

    test('unlink(stemsRoot): 두 곡 모두에서 pair id를 지운다', () {
      final a = _song(root.path, 'AR', kind: TrackKind.ar);
      final b = _song(root.path, 'MR', kind: TrackKind.mr);
      SongPairStore.link(a.path, b.path);
      expect(SongPairStore.unlink(a.path, stemsRoot: root.path), isTrue);
      expect(SongPairStore.pairIdOf(a.path), isNull);
      expect(SongPairStore.pairIdOf(b.path), isNull);
      expect(SongPairStore.partnerOf(root.path, a.path), isNull);
      // kind는 남는다.
      expect(TrackKindStore.load(a.path), TrackKind.ar);
      expect(TrackKindStore.load(b.path), TrackKind.mr);
      expect(SongPairStore.unlink(a.path, stemsRoot: root.path), isFalse);
    });

    test('짝 곡 폴더가 지워지면 남은 곡은 저절로 단일 곡으로 동작한다', () {
      final a = _song(root.path, 'AR', kind: TrackKind.ar);
      final b = _song(root.path, 'MR', kind: TrackKind.mr);
      SongPairStore.link(a.path, b.path);
      b.deleteSync(recursive: true);
      expect(SongPairStore.partnerOf(root.path, a.path), isNull);
      // kind는 그대로 읽힌다.
      expect(TrackKindStore.load(a.path), TrackKind.ar);
    });
  });

  group('공유 메타 — 섹션 마커·가사', () {
    test('link: 한쪽에만 있으면 다른 쪽에 복사한다(양방향, 있는 쪽 것 유지)', () {
      final a = _song(root.path, 'AR');
      final b = _song(root.path, 'MR');
      File('${a.path}/sections.json')
          .writeAsStringSync('{"sections":["de A"]}');
      File('${b.path}/lyrics.json').writeAsStringSync('{"de":"B"}');
      File('${a.path}/lyrics.lrc').writeAsStringSync('[00:01.00] A lrc');
      File('${b.path}/lyrics.json').writeAsStringSync('{"de":"B"}');
      File('${a.path}/lyrics.json').writeAsStringSync('{"de":"A"}');
      SongPairStore.link(a.path, b.path);
      // 섹션: A에만 있어 B로 복사.
      expect(
        File('${b.path}/sections.json').readAsStringSync(),
        contains('de A'),
      );
      // 가사: 양쪽 다 있으면 서로 덮지 않는다.
      expect(File('${a.path}/lyrics.json').readAsStringSync(), contains('"A"'));
      expect(File('${b.path}/lyrics.json').readAsStringSync(), contains('"B"'));
      // lrc: A에만 있어 B로 복사.
      expect(File('${b.path}/lyrics.lrc').existsSync(), isTrue);
    });

    test('copySharedMeta(overwrite)는 짝 전환 전에 지금 곡 기준으로 맞춘다', () {
      final a = _song(root.path, 'AR');
      final b = _song(root.path, 'MR');
      File('${a.path}/sections.json').writeAsStringSync('{"v":"nuevo"}');
      File('${b.path}/sections.json').writeAsStringSync('{"v":"viejo"}');
      File('${a.path}/lyrics.json').writeAsStringSync('{"v":"nuevo"}');
      File('${b.path}/lyrics.json').writeAsStringSync('{"v":"viejo"}');
      // 덮어쓰지 않으면 그대로.
      SongPairStore.copySharedMeta(a.path, b.path);
      expect(
        File('${b.path}/sections.json').readAsStringSync(),
        contains('viejo'),
      );
      // 덮어쓰면 지금 곡 기준.
      SongPairStore.copySharedMeta(a.path, b.path, overwrite: true);
      expect(
        File('${b.path}/sections.json').readAsStringSync(),
        contains('nuevo'),
      );
      expect(
        File('${b.path}/lyrics.json').readAsStringSync(),
        contains('nuevo'),
      );
    });

    test('mirrorSharedFile: 저장할 때마다 짝 폴더에도 같은 내용, 지우면 짝도 지운다', () {
      final a = _song(root.path, 'AR');
      final b = _song(root.path, 'MR');
      File('${a.path}/sections.json').writeAsStringSync('{"v":1}');
      expect(
        SongPairStore.mirrorSharedFile(a.path, b.path, 'sections.json'),
        isTrue,
      );
      expect(File('${b.path}/sections.json').readAsStringSync(), '{"v":1}');
      // 고치면 짝도 새 내용으로 바뀐다(임시 파일 경유).
      File('${a.path}/sections.json').writeAsStringSync('{"v":2}');
      SongPairStore.mirrorSharedFile(a.path, b.path, 'sections.json');
      expect(File('${b.path}/sections.json').readAsStringSync(), '{"v":2}');
      // 원본이 없어지면 짝의 낡은 파일도 지운다.
      File('${a.path}/sections.json').deleteSync();
      SongPairStore.mirrorSharedFile(a.path, b.path, 'sections.json');
      expect(File('${b.path}/sections.json').existsSync(), isFalse);
      // 짝이 없으면 아무 것도 안 한다.
      expect(
        SongPairStore.mirrorSharedFile(a.path, null, 'sections.json'),
        isFalse,
      );
    });

    test('짝 폴더에 지금 없는 파일을 미러링해도 오류 없이 false', () {
      final a = _song(root.path, 'AR');
      File('${a.path}/lyrics.json').writeAsStringSync('{}');
      expect(
        SongPairStore.mirrorSharedFile(
          a.path,
          '${root.path}/없음',
          'lyrics.json',
        ),
        isFalse,
      );
    });
  });
}
