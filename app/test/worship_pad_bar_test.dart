import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/worship_pad.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/worship_pad_bar.dart';

class _Calls {
  final enabled = <bool>[];
  final keys = <PadKey>[];
  final tone = <double>[];
  final motion = <double>[];
  final volume = <double>[];
  final keep = <bool>[];
}

Widget _app(WorshipPadState state, _Calls calls) => MaterialApp(
  theme: Palette.theme(),
  home: Scaffold(
    body: SingleChildScrollView(
      child: WorshipPadBar(
        state: state,
        onEnabled: calls.enabled.add,
        onKey: calls.keys.add,
        onTone: calls.tone.add,
        onMotion: calls.motion.add,
        onVolume: calls.volume.add,
        onKeep: calls.keep.add,
      ),
    ),
  ),
);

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

  testWidgets('한국어 UI: 제목·12키·세 슬라이더·Keep Pad 토글·꺼짐 안내', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_app(const WorshipPadState(), calls));

    expect(find.text('워십 패드'), findsOneWidget);
    expect(find.text('꺼짐'), findsOneWidget);
    // 12키(C~B) 버튼.
    for (final k in PadKey.values) {
      expect(
        find.byKey(ValueKey('pad-key-${k.name}')),
        findsOneWidget,
        reason: k.label,
      );
      expect(find.text(k.label), findsOneWidget, reason: k.label);
    }
    expect(find.text('톤'), findsOneWidget);
    expect(find.text('따뜻함 ↔ 밝음'), findsOneWidget);
    expect(find.text('모션'), findsOneWidget);
    expect(find.text('정지 ↔ 느린 변화'), findsOneWidget);
    expect(find.text('볼륨'), findsOneWidget);
    expect(find.text('정지·멘트 시 패드 유지'), findsOneWidget);
    expect(find.text('정지하면 4초 동안 페이드아웃해요'), findsOneWidget);
    expect(find.textContaining('패드가 채워요'), findsOneWidget);
    // 기본값: 꺼짐·C키·볼륨 80 %·Keep Pad 꺼짐.
    final sw = tester.widget<Switch>(find.byKey(const ValueKey('pad-toggle')));
    expect(sw.value, isFalse);
    final keep = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('pad-keep')),
    );
    expect(keep.value, isFalse);
    expect(find.text('80 %'), findsOneWidget);
    expect(find.text('55 %'), findsOneWidget);
    expect(find.text('35 %'), findsOneWidget);
  });

  testWidgets('스위치를 켜면 onEnabled(true)가 불린다', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_app(const WorshipPadState(), calls));
    await tester.tap(find.byKey(const ValueKey('pad-toggle')));
    await tester.pump();
    expect(calls.enabled, [true]);
  });

  testWidgets('12키 중 하나를 누르면 onKey로 그 키가 간다', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_app(const WorshipPadState(), calls));
    await tester.tap(find.byKey(const ValueKey('pad-key-e')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pad-key-aSharp')));
    await tester.pump();
    expect(calls.keys, [PadKey.e, PadKey.aSharp]);
  });

  testWidgets('Tone·Motion·Volume 슬라이더가 값을 알린다', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_app(const WorshipPadState(), calls));

    final tone = tester.widget<Slider>(find.byKey(const ValueKey('pad-tone')));
    expect(tone.value, closeTo(0.55, 1e-9));
    tone.onChanged!(0.9);
    final motion = tester.widget<Slider>(
      find.byKey(const ValueKey('pad-motion')),
    );
    motion.onChanged!(0.1);
    final volume = tester.widget<Slider>(
      find.byKey(const ValueKey('pad-volume')),
    );
    expect(volume.value, closeTo(0.8, 1e-9));
    volume.onChanged!(0.4);
    expect(calls.tone, [0.9]);
    expect(calls.motion, [0.1]);
    expect(calls.volume, [0.4]);

    // 오른쪽으로 끌면 Tone이 올라간다.
    final before = calls.tone.length;
    await tester.ensureVisible(find.byKey(const ValueKey('pad-tone')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('pad-tone')),
      const Offset(80, 0),
    );
    await tester.pump();
    expect(calls.tone.length, greaterThan(before));
    expect(calls.tone.last, greaterThan(0.55));
  });

  testWidgets('Keep Pad 토글을 누르면 onKeep이 불린다', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_app(const WorshipPadState(), calls));
    await tester.ensureVisible(find.byKey(const ValueKey('pad-keep')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pad-keep')));
    await tester.pump();
    expect(calls.keep, [true]);
  });

  testWidgets('상태 문구: 재생 중·전환 중·유지 중·페이드아웃 중', (tester) async {
    final calls = _Calls();
    // 재생 중: 고른 키(C)를 보여 주고 켜기 안내는 사라진다.
    var s = const WorshipPadState().setEnabled(true);
    await tester.pumpWidget(_app(s, calls));
    expect(find.text('C 키 재생 중'), findsOneWidget);
    expect(find.textContaining('패드가 채워요'), findsNothing);

    // 키를 바꾸면 크로스페이드 중.
    s = s.setKey(PadKey.g);
    await tester.pumpWidget(_app(s, calls));
    expect(find.text('G 키로 전환 중…'), findsOneWidget);

    // Keep Pad를 켜고 정지하면 유지.
    s = const WorshipPadState().withKeepOnStop(true).setEnabled(true).onStop();
    await tester.pumpWidget(_app(s, calls));
    expect(find.text('C 키 유지 중'), findsOneWidget);
    expect(find.text('멘트·기도 동안 패드가 이어져요'), findsOneWidget);
    final keep = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('pad-keep')),
    );
    expect(keep.value, isTrue);

    // Keep Pad를 끄고 정지하면 4초 페이드아웃.
    s = const WorshipPadState().setEnabled(true).onStop();
    await tester.pumpWidget(_app(s, calls));
    expect(find.text('4초 페이드아웃 중'), findsOneWidget);
    expect(find.text('정지하면 4초 동안 페이드아웃해요'), findsOneWidget);

    // 페이드아웃 시간을 바꾸면 문구도 따라간다.
    s = const WorshipPadState().withFadeOutSec(2.5).setEnabled(true).onStop();
    await tester.pumpWidget(_app(s, calls));
    expect(find.text('2.5초 페이드아웃 중'), findsOneWidget);
    expect(find.text('정지하면 2.5초 동안 페이드아웃해요'), findsOneWidget);
  });

  testWidgets('고른 키 칩이 선택으로 보인다', (tester) async {
    final calls = _Calls();
    final s = const WorshipPadState(key: PadKey.fSharp);
    await tester.pumpWidget(_app(s, calls));
    final chosen = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('pad-key-fSharp')),
    );
    expect(chosen.selected, isTrue);
    final other = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('pad-key-c')),
    );
    expect(other.selected, isFalse);
  });

  testWidgets('영어·스페인어 문구', (tester) async {
    final calls = _Calls();
    spanish = false;
    korean = false;
    await tester.pumpWidget(_app(const WorshipPadState(), calls));
    expect(find.text('Worship pad'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    expect(find.text('Tone'), findsOneWidget);
    expect(find.text('Motion'), findsOneWidget);
    expect(find.text('Volume'), findsOneWidget);
    expect(find.text('Keep pad on stop'), findsOneWidget);

    spanish = true;
    await tester.pumpWidget(_app(const WorshipPadState(), calls));
    expect(find.text('Pad de adoración'), findsOneWidget);
    expect(find.text('Apagado'), findsOneWidget);
    expect(find.text('Tono'), findsOneWidget);
    expect(find.text('Movimiento'), findsOneWidget);
    expect(find.text('Volumen'), findsOneWidget);
  });
}
