import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/i18n.dart';
import 'package:open_stems/main.dart';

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

  testWidgets('한국어 화면과 설정의 언어 바꾸기', (tester) async {
    final dir = Directory.systemTemp.createTempSync('open_stems_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/models').createSync();
    File('${dir.path}/models/htdemucs_fp16w.ort').writeAsBytesSync([0]);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('open_stems/platform'),
      (call) async => call.method == 'info'
          ? {
              'filesDir': dir.path,
              'cacheDir': dir.path,
              'totalRam': 8 << 30,
              'cores': 8,
            }
          : null,
    );

    await tester.pumpWidget(const OpenStemsApp());
    await tester.pumpAndSettle();

    expect(find.text('반주 라이브러리'), findsOneWidget);
    expect(find.text('아직 준비한 반주가 없어요'), findsOneWidget);
    expect(find.text('반주 트랙 만들기'), findsOneWidget);

    await tester.tap(find.byTooltip('설정'));
    await tester.pumpAndSettle();
    expect(find.text('설정'), findsWidgets);
    expect(find.text('언어'), findsOneWidget);
    expect(find.text('자동'), findsOneWidget);

    await tester.tap(find.text('자동'));
    await tester.pumpAndSettle();
    expect(find.text('한국어'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Español'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsWidgets);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(
      File('${dir.path}/ajustes.json').readAsStringSync(),
      contains('"en"'),
    );
  });
}
