// 루트 화면 「뒤로가기 두 번으로 종료」 테스트: 상태 기계(2초 창), 안내 문구,
// 라이브러리 화면에서 1회 차단+스낵바 / 2초 안 2회 종료 / 2초 지나면 리셋,
// 작업 중이면 «취소되고 종료» 안내, 하위 화면은 정상 pop.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/double_back_exit.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/main.dart';
import 'package:open_stems/ui/palette.dart';

void main() {
  setUp(() {
    spanish = false;
    korean = true;
    debugLocaleOverride = null;
    Palette.light = false;
  });
  tearDown(() {
    spanish = true;
    korean = false;
    Palette.light = false;
  });

  group('DoubleBackExit — 순수 상태', () {
    testWidgets('첫 누름은 무장만, 2초 안 두 번째는 종료', (tester) async {
      final exit = DoubleBackExit();
      var armed = 0, disarmed = 0;
      expect(
        exit.press(onArmed: () => armed++, onDisarm: () => disarmed++),
        isFalse,
      );
      expect(exit.armed, isTrue);
      expect(armed, 1);
      expect(disarmed, 0);

      expect(
        exit.press(onArmed: () => armed++, onDisarm: () => disarmed++),
        isTrue,
      );
      expect(exit.armed, isFalse);
      expect(armed, 1); // 두 번째는 무장하지 않는다
      expect(disarmed, 0); // 타이머도 취소됐다 (나중에 불리지 않음)
      await tester.pump(const Duration(seconds: 3));
      expect(disarmed, 0);
    });

    testWidgets('2초가 지나면 저절로 풀리고, 다음 누름은 다시 첫 번째', (tester) async {
      final exit = DoubleBackExit();
      var disarmed = 0;
      expect(exit.press(onDisarm: () => disarmed++), isFalse);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(exit.armed, isTrue);
      expect(disarmed, 0);
      await tester.pump(const Duration(milliseconds: 2));
      expect(exit.armed, isFalse);
      expect(disarmed, 1);

      // 지난 뒤의 누름은 종료가 아니라 새 첫 번째다.
      expect(exit.press(), isFalse);
      expect(exit.armed, isTrue);
      expect(exit.press(), isTrue);
    });

    testWidgets('reset은 무장을 풀고 타이머를 취소한다', (tester) async {
      final exit = DoubleBackExit();
      var disarmed = 0;
      exit.press(onDisarm: () => disarmed++);
      expect(exit.armed, isTrue);
      exit.reset();
      expect(exit.armed, isFalse);
      await tester.pump(const Duration(seconds: 3));
      expect(disarmed, 0);
    });

    test('안내 문구(한국어 원문 그대로)', () {
      expect(backExitHint(busy: false), '뒤로가기를 한 번 더 누르면 종료됩니다');
      expect(backExitHint(busy: true), contains('진행 중'));
      expect(backExitHint(busy: true), contains('취소되고 종료'));

      spanish = false;
      korean = false;
      expect(backExitHint(busy: false), 'Press back again to exit.');
      spanish = true;
      expect(backExitHint(busy: false), 'Pulsa atrás otra vez para salir.');
    });
  });

  group('LibraryScreen — 루트 뒤로가기', () {
    late Directory dir;
    late int pops;

    Future<void> pumpLibrary(
      WidgetTester tester, {
      bool busy = false,
      bool withModel = true,
    }) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      dir = Directory.systemTemp.createTempSync('lw_back_');
      addTearDown(() => dir.deleteSync(recursive: true));
      Directory('${dir.path}/models').createSync();
      if (withModel) {
        File('${dir.path}/models/htdemucs_fp16w.ort').writeAsBytesSync([0]);
      }
      pops = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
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
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemNavigator.pop') pops++;
        return null;
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.theme(),
          home: LibraryScreen(debugBusy: busy),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250)); // 스낵바 등장
    }

    testWidgets('1회: 종료하지 않고 스낵바, 2초 안 2회: 종료(SystemNavigator.pop)', (
      tester,
    ) async {
      await pumpLibrary(tester);
      expect(find.byKey(const ValueKey('back-exit-hint')), findsNothing);

      await back(tester);
      expect(find.byKey(const ValueKey('back-exit-hint')), findsOneWidget);
      expect(find.text('뒤로가기를 한 번 더 누르면 종료됩니다'), findsOneWidget);
      expect(pops, 0);

      await back(tester);
      expect(pops, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('2초가 지나면 리셋: 다시 1회는 차단+스낵바', (tester) async {
      await pumpLibrary(tester);
      await back(tester);
      expect(find.byKey(const ValueKey('back-exit-hint')), findsOneWidget);
      // 2초 창이 지나고 스낵바도 사라질 때까지.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(pops, 0);

      await back(tester);
      expect(find.byKey(const ValueKey('back-exit-hint')), findsOneWidget);
      expect(pops, 0);

      // 그 안에 다시 누르면 종료.
      await back(tester);
      expect(pops, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('작업 중이면 안내가 «취소되고 종료»로 바뀌고, 두 번째 누름에 종료', (tester) async {
      await pumpLibrary(tester, busy: true);
      await back(tester);
      final hint = tester.widget<Text>(
        find.byKey(const ValueKey('back-exit-hint')),
      );
      expect(hint.data, contains('진행 중'));
      expect(hint.data, contains('취소되고 종료'));
      expect(pops, 0);

      await back(tester);
      expect(pops, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('하위 화면은 정상 pop (루트 종료 안 함)', (tester) async {
      await pumpLibrary(tester);
      final navigator = Navigator.of(
        tester.element(find.byType(LibraryScreen)),
      );
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Center(child: Text('하위 화면'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('하위 화면'), findsOneWidget);

      await back(tester);
      await tester.pumpAndSettle();
      expect(find.text('하위 화면'), findsNothing);
      expect(find.byType(LibraryScreen), findsOneWidget);
      expect(pops, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
