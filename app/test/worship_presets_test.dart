import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/stem_player.dart';
import 'package:open_stems/worship_presets.dart';

/// Mezcla tal como la guarda el mezclador: silenciadas, solos y volúmenes.
class _Mix {
  _Mix(
    List<Stem> stems, {
    Set<Stem>? muted,
    Set<Stem>? solo,
    Map<Stem, double>? volume,
  }) : muted = {...?muted},
       solo = {...?solo},
       volume = {for (final s in stems) s: volume?[s] ?? 1.0};

  final Set<Stem> muted;
  final Set<Stem> solo;
  final Map<Stem, double> volume;

  /// Lo mismo que hace el mezclador al tocar un preset.
  void apply(PresetPlan plan) =>
      applyPresetPlan(plan, muted: muted, solo: solo, volume: volume);

  /// Si la pista se oye ahora mismo (misma regla que el mezclador).
  bool audible(Stem s) =>
      solo.isNotEmpty ? solo.contains(s) : !muted.contains(s);

  bool follows(PresetPlan plan) =>
      isPresetActive(plan, muted: muted, volume: volume, solo: solo);
}

List<Stem> _tracks(List<String> names) => [
  for (var i = 0; i < names.length; i++) Stem.track(i, names[i]),
];

void main() {
  final four = Stem.values.take(4).toList(); // drums, bass, other, vocals
  final six = Stem.values; // + guitar, piano

  group('clasificación de pistas', () {
    test('inglés, español y coreano', () {
      expect(roleOfLabel('Vocal'), StemRole.vocals);
      expect(roleOfLabel('Vox'), StemRole.vocals);
      expect(roleOfLabel('Voz'), StemRole.vocals);
      expect(roleOfLabel('Coro'), StemRole.vocals);
      expect(roleOfLabel('보컬1'), StemRole.vocals);
      expect(roleOfLabel('인도'), StemRole.vocals);
      expect(roleOfLabel('코러스'), StemRole.vocals);

      expect(roleOfLabel('Drums'), StemRole.drums);
      expect(roleOfLabel('Batería'), StemRole.drums);
      expect(roleOfLabel('Kick'), StemRole.drums);
      expect(roleOfLabel('드럼'), StemRole.drums);
      expect(roleOfLabel('스네어'), StemRole.drums);

      expect(roleOfLabel('Bass'), StemRole.bass);
      expect(roleOfLabel('Bajo'), StemRole.bass);
      expect(roleOfLabel('베이스'), StemRole.bass);

      expect(roleOfLabel('Guitar'), StemRole.guitar);
      expect(roleOfLabel('Guitarra acústica'), StemRole.guitar);
      expect(roleOfLabel('기타'), StemRole.guitar);

      expect(roleOfLabel('Piano'), StemRole.keys);
      expect(roleOfLabel('Keys'), StemRole.keys);
      expect(roleOfLabel('Teclado'), StemRole.keys);
      expect(roleOfLabel('Synth Pad'), StemRole.keys);
      expect(roleOfLabel('건반'), StemRole.keys);
      expect(roleOfLabel('피아노'), StemRole.keys);

      expect(roleOfLabel('Strings'), StemRole.other);
      expect(roleOfLabel('Track 1'), StemRole.other);
      expect(roleOfLabel('트랙 3'), StemRole.other);
      expect(roleOfLabel('MR'), StemRole.other);
    });

    test('las palabras compuestas no se confunden', () {
      expect(roleOfLabel('Bass Drum'), StemRole.drums);
      expect(roleOfLabel('Bass Guitar'), StemRole.bass);
      expect(roleOfLabel('Synth Bass'), StemRole.bass);
      expect(roleOfLabel('Electric Piano'), StemRole.keys);
      expect(roleOfLabel('Guitar Pad'), StemRole.guitar);
      expect(roleOfLabel('Rhodes'), StemRole.keys);
    });

    test('el clic y la guía se reconocen antes que cualquier instrumento', () {
      expect(roleOfLabel('Click'), StemRole.cue);
      expect(roleOfLabel('Metrónomo'), StemRole.cue);
      expect(roleOfLabel('Guía'), StemRole.cue);
      expect(roleOfLabel('Guide'), StemRole.cue);
      expect(roleOfLabel('Cue'), StemRole.cue);
      expect(roleOfLabel('Count In'), StemRole.cue);
      expect(roleOfLabel('Drum Click'), StemRole.cue);
      expect(roleOfLabel('Vocal Guide'), StemRole.cue);
      expect(roleOfLabel('클릭'), StemRole.cue);
      expect(roleOfLabel('메트로놈'), StemRole.cue);
      expect(roleOfLabel('가이드'), StemRole.cue);
      expect(roleOfLabel('카운트'), StemRole.cue);
      // y Stem.isCue (la regla que pone a 0 la salida al público) dice lo mismo
      for (final n in [
        'Click',
        'Count In',
        'Vocal Guide',
        '클릭',
        '메트로놈',
        '가이드',
      ]) {
        expect(Stem.track(0, n).isCue, isTrue, reason: n);
      }
      for (final n in ['Vocal', 'Drums', 'Bass', 'Keys', '건반']) {
        expect(Stem.track(0, n).isCue, isFalse, reason: n);
      }
    });
  });

  group('canción de 4 pistas', () {
    test('풀밴드: todo el acompañamiento a 100 % y la voz apagada', () {
      final plan = buildPresetPlan(WorshipPreset.fullBand, four)!;
      expect(plan.targets[Stem.vocals]!.audible, isFalse);
      for (final s in [Stem.drums, Stem.bass, Stem.other]) {
        expect(plan.targets[s]!.audible, isTrue);
        expect(plan.targets[s]!.gain, 1.0);
      }
      final mix = _Mix(four, muted: {Stem.vocals}, volume: {Stem.drums: 0.4})
        ..apply(plan);
      expect(mix.muted, {Stem.vocals});
      expect(mix.volume[Stem.drums], 1.0);
      expect(mix.follows(plan), isTrue);
    });

    test('미디엄: 드럼·그 외를 낮추고 베이스는 그대로', () {
      final plan = buildPresetPlan(WorshipPreset.medium, four)!;
      expect(plan.targets[Stem.drums]!.gain, lessThan(1));
      expect(plan.targets[Stem.other]!.gain, lessThan(1));
      expect(plan.targets[Stem.bass]!.gain, 1.0);
      expect(plan.targets[Stem.vocals]!.audible, isFalse);
    });

    test('건반+기타: 드럼·베이스·보컬을 끄고 ‘그 외’만 남긴다', () {
      final plan = buildPresetPlan(WorshipPreset.keysGuitar, four)!;
      expect(plan.targets[Stem.other]!.audible, isTrue);
      for (final s in [Stem.drums, Stem.bass, Stem.vocals]) {
        expect(plan.targets[s]!.audible, isFalse);
      }
    });

    test('건반만: 건반 트랙이 없으므로 쓸 수 없다', () {
      expect(buildPresetPlan(WorshipPreset.keysOnly, four), isNull);
    });
  });

  group('canción de 6 pistas', () {
    test('건반만: 피아노만 남기고 나머지는 모두 끈다', () {
      final plan = buildPresetPlan(WorshipPreset.keysOnly, six)!;
      expect(plan.targets[Stem.piano]!.audible, isTrue);
      expect(plan.targets[Stem.piano]!.gain, 1.0);
      for (final s in [
        Stem.drums,
        Stem.bass,
        Stem.other,
        Stem.vocals,
        Stem.guitar,
      ]) {
        expect(plan.targets[s]!.audible, isFalse, reason: s.name);
      }
    });

    test('건반+기타: 피아노·기타·그 외를 켜고 드럼·베이스·보컬을 끈다', () {
      final plan = buildPresetPlan(WorshipPreset.keysGuitar, six)!;
      for (final s in [Stem.piano, Stem.guitar, Stem.other]) {
        expect(plan.targets[s]!.audible, isTrue, reason: s.name);
      }
      for (final s in [Stem.drums, Stem.bass, Stem.vocals]) {
        expect(plan.targets[s]!.audible, isFalse, reason: s.name);
      }
    });

    test('풀밴드: 기타·피아노까지 모두 100 %로 돌아온다', () {
      final plan = buildPresetPlan(WorshipPreset.fullBand, six)!;
      for (final s in six.where((s) => s != Stem.vocals)) {
        expect(plan.targets[s]!.audible, isTrue, reason: s.name);
        expect(plan.targets[s]!.gain, 1.0, reason: s.name);
      }
      expect(plan.targets[Stem.vocals]!.audible, isFalse);
    });

    test('미디엄: 드럼과 기타를 낮춘다', () {
      final plan = buildPresetPlan(WorshipPreset.medium, six)!;
      expect(plan.targets[Stem.drums]!.gain, lessThan(1));
      expect(plan.targets[Stem.guitar]!.gain, lessThan(1));
      expect(plan.targets[Stem.piano]!.gain, 1.0);
      expect(plan.targets[Stem.bass]!.gain, 1.0);
    });
  });

  group('secuencia multipista', () {
    test('nombre libre → rol, con 보컬·건반 apagados en los presets', () {
      final stems = _tracks([
        '인도 보컬',
        '드럼',
        '베이스',
        '어쿠스틱 기타',
        '피아노',
        '신스 패드',
        '현악기',
        '클릭',
        '가이드',
      ]);
      final full = buildPresetPlan(WorshipPreset.fullBand, stems)!;
      expect(full.targets[stems[0]]!.audible, isFalse); // 보컬
      for (var i = 1; i <= 6; i++) {
        expect(full.targets[stems[i]]!.audible, isTrue, reason: stems[i].label);
        expect(full.targets[stems[i]]!.gain, 1.0, reason: stems[i].label);
      }
      final keys = buildPresetPlan(WorshipPreset.keysOnly, stems)!;
      expect(keys.targets[stems[4]]!.audible, isTrue); // 피아노
      expect(keys.targets[stems[5]]!.audible, isTrue); // 신스 패드
      for (final i in [0, 1, 2, 3, 6]) {
        expect(
          keys.targets[stems[i]]!.audible,
          isFalse,
          reason: stems[i].label,
        );
      }
      final kg = buildPresetPlan(WorshipPreset.keysGuitar, stems)!;
      expect(kg.targets[stems[3]]!.audible, isTrue); // 기타
      expect(kg.targets[stems[4]]!.audible, isTrue); // 피아노
      expect(kg.targets[stems[1]]!.audible, isFalse); // 드럼
      expect(kg.targets[stems[2]]!.audible, isFalse); // 베이스
    });

    test('el clic y la guía nunca se tocan en ningún preset', () {
      final stems = _tracks([
        'Vocal',
        'Drums',
        'Bass',
        'Guitar',
        'Keys',
        'Click',
        'Guide',
        'Count In',
        '메트로놈',
        '가이드',
      ]);
      final cues = stems.where((s) => s.isCue).toList();
      expect(cues.length, 5);
      for (final p in WorshipPreset.values) {
        final plan = buildPresetPlan(p, stems);
        expect(plan, isNotNull, reason: p.name);
        for (final c in cues) {
          expect(
            plan!.targets[c]!.audible,
            isNull,
            reason: '${p.name}:${c.label}',
          );
          expect(plan.targets[c]!.gain, isNull, reason: '${p.name}:${c.label}');
        }
        // ningún objetivo "encendido" es un clic o una guía
        for (final e in plan!.targets.entries) {
          if (e.value.audible == true) expect(e.key.isCue, isFalse);
        }
      }
    });

    test('aplicar un preset deja el clic y la guía como estaban', () {
      final stems = _tracks(['보컬', '드럼', '베이스', '기타', '건반', '클릭', '가이드']);
      // clic encendido solo en los auriculares y guía silenciada: no deben cambiar
      final mix = _Mix(
        stems,
        muted: {stems[0], stems[6]},
        volume: {
          stems[1]: 0.4,
          stems[2]: 0.4,
          stems[3]: 0.4,
          stems[4]: 0.4,
          stems[5]: 0.8,
        },
      );
      final plan = buildPresetPlan(WorshipPreset.fullBand, stems)!;
      mix.apply(plan);
      expect(mix.muted.contains(stems[5]), isFalse); // clic sigue encendido
      expect(mix.volume[stems[5]], 0.8); // y con su volumen
      expect(mix.muted.contains(stems[6]), isTrue); // guía sigue silenciada
      expect(mix.volume[stems[1]], 1.0);
      expect(mix.volume[stems[3]], 1.0);
      expect(mix.muted.contains(stems[0]), isTrue); // 보컬 sigue apagada

      final keys = buildPresetPlan(WorshipPreset.keysOnly, stems)!;
      mix.apply(keys);
      expect(mix.muted.contains(stems[5]), isFalse);
      expect(mix.muted.contains(stems[6]), isTrue);
      expect(mix.follows(keys), isTrue);
    });

    test('sin acompañamiento que usar, el preset no está disponible', () {
      final onlyVoiceAndCue = _tracks(['보컬', '클릭']);
      for (final p in WorshipPreset.values) {
        expect(buildPresetPlan(p, onlyVoiceAndCue), isNull, reason: p.name);
      }
      final vocalAndMr = _tracks(['Vocal', 'MR']);
      expect(buildPresetPlan(WorshipPreset.keysOnly, vocalAndMr), isNull);
      final full = buildPresetPlan(WorshipPreset.fullBand, vocalAndMr)!;
      expect(full.targets[vocalAndMr[1]]!.audible, isTrue); // la pista MR suena
      expect(full.targets[vocalAndMr[0]]!.audible, isFalse);
    });
  });

  group('botón activo', () {
    test('solo se marca el preset que la mezcla cumple tal cual', () {
      final plan = buildPresetPlan(WorshipPreset.fullBand, six)!;
      final mix = _Mix(six, muted: {Stem.vocals})..volume[Stem.drums] = 0.5;
      expect(mix.follows(plan), isFalse); // el volumen no es el del preset
      mix.apply(plan);
      expect(mix.follows(plan), isTrue);
      mix.muted.remove(Stem.vocals); // el usuario volvió a encender la voz
      expect(mix.follows(plan), isFalse);
      mix.muted.add(Stem.vocals);
      mix.solo.add(Stem.drums); // con solo activo, ningún preset está activo
      expect(mix.follows(plan), isFalse);
    });

    test('el clic no cuenta para saber si el preset está activo', () {
      final stems = _tracks(['Vocal', 'Drums', 'Bass', 'Keys', 'Click']);
      final plan = buildPresetPlan(WorshipPreset.fullBand, stems)!;
      final mix = _Mix(stems)..apply(plan);
      mix.muted.remove(stems[4]); // clic encendido a mano
      expect(mix.follows(plan), isTrue);
    });
  });

  group('solo y presets: el clic y la guía no cambian de sonoridad', () {
    final stems = _tracks(['Vocal', 'Drums', 'Bass', 'Keys', 'Click', 'Guide']);
    final vocal = stems[0], drums = stems[1], bass = stems[2], keys = stems[3];
    final click = stems[4], guide = stems[5];

    test('solo en una pista: el clic y la guía que el solo callaba siguen callados', () {
      // Solo en la batería: el clic y la guía quedaban silenciados por el solo.
      final mix = _Mix(stems, solo: {drums});
      expect(mix.audible(click), isFalse);
      expect(mix.audible(guide), isFalse);

      mix.apply(buildPresetPlan(WorshipPreset.fullBand, stems)!);
      expect(mix.solo, isEmpty); // el solo se quita…
      expect(mix.audible(click), isFalse); // …pero el clic no aparece
      expect(mix.audible(guide), isFalse);
      expect(mix.audible(drums), isTrue);

      // Otro preset tampoco lo enciende.
      mix.apply(buildPresetPlan(WorshipPreset.keysOnly, stems)!);
      expect(mix.audible(click), isFalse);
      expect(mix.audible(guide), isFalse);
      expect(mix.audible(keys), isTrue);
    });

    test('solo en el clic (aunque esté en muted) y guía fuera del solo', () {
      // El clic está en solo y además en muted: con solo se oye (el solo manda).
      // La guía está en muted y fuera del solo: no se oye.
      final mix = _Mix(stems, solo: {click}, muted: {click, guide});
      expect(mix.audible(click), isTrue);
      expect(mix.audible(guide), isFalse);

      mix.apply(buildPresetPlan(WorshipPreset.fullBand, stems)!);
      expect(mix.solo, isEmpty);
      expect(mix.audible(click), isTrue); // sigue sonando
      expect(mix.muted.contains(click), isFalse);
      expect(mix.audible(guide), isFalse); // sigue callado
      expect(mix.muted.contains(guide), isTrue);
    });

    test('solo en el clic y en la batería: el clic suena y la guía calla', () {
      final mix = _Mix(stems, solo: {drums, click}, muted: {click, guide});
      expect(mix.audible(click), isTrue);
      expect(mix.audible(guide), isFalse);
      expect(mix.audible(bass), isFalse); // fuera del solo

      mix.apply(buildPresetPlan(WorshipPreset.keysOnly, stems)!);
      expect(mix.solo, isEmpty);
      expect(mix.audible(click), isTrue);
      expect(mix.audible(guide), isFalse);
      expect(mix.audible(bass), isFalse); // el preset apaga el bajo igual
      expect(mix.audible(keys), isTrue);
    });

    test('sin solo, el estado del clic y de la guía queda igual que antes', () {
      final mix = _Mix(stems, muted: {guide});
      expect(mix.audible(click), isTrue);
      expect(mix.audible(guide), isFalse);
      mix.apply(buildPresetPlan(WorshipPreset.keysGuitar, stems)!);
      expect(mix.audible(click), isTrue);
      expect(mix.audible(guide), isFalse);
      expect(mix.muted.contains(vocal), isTrue);
      expect(mix.volume[click], 1.0);
    });
  });
}
