// MR/AR 판별 힌트·song.json 저장·하위 호환(파일 없음/손상) 테스트.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/track_kind.dart';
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
  });

  group('guessTrackKind — 이름 힌트', () {
    test('MR 키워드(영문·약어·한국어)', () {
      for (final name in [
        '주님의 은혜 (MR)',
        '찬양 MR',
        'song_mr_final',
        'Track01 inst',
        'instrumental ver.',
        '은혜 반주',
        '노래방 버전',
        'off vocal mix',
        '무보컬 반주',
        '찬양반주',
        'MR제거',
      ]) {
        expect(
          guessTrackKind(name),
          const TrackKindGuess(TrackKind.mr, TrackKindHint.name),
          reason: name,
        );
      }
    });

    test('AR 키워드(영문·약어·한국어)', () {
      for (final name in [
        '은혜 원곡',
        '원곡 그대로',
        'song AR',
        '01 AR - 은혜',
        'original version',
        'Canción original',
        'AR',
      ]) {
        expect(
          guessTrackKind(name),
          const TrackKindGuess(TrackKind.ar, TrackKindHint.name),
          reason: name,
        );
      }
    });

    test('단어 안에 우연히 들어간 글자는 세지 않는다', () {
      for (final name in [
        'guitar solo', // «ar» dentro de guitar
        'star light', // «ar» dentro de star
        'Instagram', // «inst» dentro de Instagram
        'hearts', // «ar» dentro de hearts
        '찬양',
      ]) {
        expect(
          guessTrackKind(name),
          const TrackKindGuess(TrackKind.unknown, TrackKindHint.none),
          reason: name,
        );
      }
    });

    test('MR과 AR 힌트가 팽팽하면 unknown', () {
      expect(
        guessTrackKind('MR AR 반주 원곡'),
        const TrackKindGuess(TrackKind.unknown, TrackKindHint.none),
      );
    });

    test('힌트가 더 많은 쪽이 이긴다', () {
      expect(guessTrackKind('MR 반주 instrumental (원곡 X)').kind, TrackKind.mr);
      expect(guessTrackKind('AR original 원곡 MR').kind, TrackKind.ar);
    });

    test('이름에 힌트가 없으면 보컬 음소거 여부로 MR 추천', () {
      expect(
        guessTrackKind('은혜', vocalsMuted: true),
        const TrackKindGuess(TrackKind.mr, TrackKindHint.vocalsMuted),
      );
      expect(
        guessTrackKind('은혜', vocalsMuted: false),
        const TrackKindGuess(TrackKind.unknown, TrackKindHint.none),
      );
    });

    test('이름 힌트는 보컬 음소거보다 우선한다', () {
      expect(guessTrackKind('은혜 원곡', vocalsMuted: true).kind, TrackKind.ar);
    });
  });

  group('TrackKindStore — song.json', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('lw_kind_');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('저장한 값이 있으면 이름 힌트보다 저장 값이 우선', () {
      // Carpeta que suena a MR pero el usuario eligió AR.
      final d = Directory('${dir.path}/찬양 MR')..createSync();
      expect(TrackKindStore.save(d.path, TrackKind.ar), isTrue);
      expect(
        TrackKindStore.load(d.path, name: '찬양 MR', vocalsMuted: true),
        TrackKind.ar,
      );
      final j = jsonDecode(File('${d.path}/song.json').readAsStringSync());
      expect(j, {'kind': 'ar'});
    });

    test('파일이 없는 예전 곡: 이름으로 추천, 없으면 unknown', () {
      expect(TrackKindStore.load(dir.path, name: '은혜 반주'), TrackKind.mr);
      expect(TrackKindStore.load(dir.path, name: '은혜'), TrackKind.unknown);
      expect(
        TrackKindStore.load(dir.path, name: '은혜', vocalsMuted: true),
        TrackKind.mr,
      );
    });

    test('손상된 파일이나 모르는 값이면 이름 추천으로 안전하게 넘어간다', () {
      File('${dir.path}/song.json').writeAsStringSync('{no es json');
      expect(TrackKindStore.saved(dir.path), isNull);
      expect(TrackKindStore.load(dir.path, name: '은혜 원곡'), TrackKind.ar);

      File('${dir.path}/song.json').writeAsStringSync('{"kind":"xyz"}');
      expect(TrackKindStore.load(dir.path, name: '은혜'), TrackKind.unknown);

      File('${dir.path}/song.json').writeAsStringSync('[1,2]');
      expect(TrackKindStore.load(dir.path, name: '은혜 MR'), TrackKind.mr);
    });

    test('unknown은 저장하지 않고, 폴더가 없으면 false', () {
      expect(TrackKindStore.save(dir.path, TrackKind.unknown), isFalse);
      expect(File('${dir.path}/song.json').existsSync(), isFalse);
      expect(
        TrackKindStore.save('${dir.path}/no_existe', TrackKind.mr),
        isFalse,
      );
    });

    test('mix.json에서 보컬 음소거 여부를 읽는다', () {
      expect(TrackKindStore.vocalsMutedInMix(dir.path), isFalse);
      File('${dir.path}/mix.json').writeAsStringSync('{"muted":["vocals"]}');
      expect(TrackKindStore.vocalsMutedInMix(dir.path), isTrue);
      File('${dir.path}/mix.json').writeAsStringSync('{"muted":["drums"]}');
      expect(TrackKindStore.vocalsMutedInMix(dir.path), isFalse);
      File('${dir.path}/mix.json').writeAsStringSync('roto');
      expect(TrackKindStore.vocalsMutedInMix(dir.path), isFalse);
    });
  });

  test('배지·이름·힌트 문구가 언어별로 나온다', () {
    expect(TrackKind.mr.badge, 'MR');
    expect(TrackKind.ar.badge, 'AR');
    expect(TrackKind.unknown.badge, '?');

    spanish = false;
    korean = true;
    expect(TrackKind.mr.label, 'MR · 반주');
    expect(TrackKind.ar.label, 'AR · 원곡');
    expect(TrackKind.unknown.label, '유형 미지정');

    spanish = true;
    korean = false;
    expect(TrackKind.mr.label, 'MR · acompañamiento');

    spanish = false;
    korean = false;
    expect(TrackKind.mr.label, 'MR · backing track');
  });

  test('parse: 알 수 없는 값은 unknown', () {
    expect(TrackKind.parse('mr'), TrackKind.mr);
    expect(TrackKind.parse('ar'), TrackKind.ar);
    expect(TrackKind.parse('unknown'), TrackKind.unknown);
    expect(TrackKind.parse(null), TrackKind.unknown);
    expect(TrackKind.parse(3), TrackKind.unknown);
  });
}
