import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/beats.dart';
import 'package:open_stems/engine/section_markers.dart';
import 'package:open_stems/i18n.dart';
import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/section_marker_bar.dart';

/// 120 BPM 4/4, 8마디: 박 0.5초, 마디 2초.
BeatGrid _grid() {
  const beat = 0.5;
  final beats = [for (var i = 0; i < 32; i++) i * beat];
  final downs = [for (var i = 0; i < 32; i += 4) i * beat];
  return BeatGrid(beats, downs, 120, 16);
}

SectionBook _book() {
  final g = _grid();
  var book = SectionBook();
  book = book.add(SectionType.verse, 2.1, grid: g).book; // 2마디, 0:02
  book = book.add(SectionType.chorus, 6.1, grid: g).book; // 4마디, 0:06
  return book;
}

Widget _app(Widget bar) => MaterialApp(
  theme: Palette.theme(),
  home: Scaffold(body: bar),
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

  testWidgets('한국어 UI: 섹션 버튼 6개, 되돌리기, 안내 문구', (tester) async {
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: SectionBook(),
          onAdd: (_) {},
          onSeek: (_) {},
          onDelete: (_) {},
          onRename: (_, _) {},
        ),
      ),
    );

    expect(find.text('섹션 마커'), findsOneWidget);
    for (final label in ['인', '절', '프리', '후렴', '브릿지', '아웃']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('되돌리기'), findsOneWidget);
    // 되돌릴 것이 없으면 버튼이 꺼져 있다.
    final undo = tester.widget<TextButton>(
      find.byKey(const ValueKey('section-undo')),
    );
    expect(undo.onPressed, isNull);
    // 마커가 없을 때: 박자 없이 만든 책은 그렇다고 말한다.
    expect(find.text('박자 없이 누른 시각 그대로'), findsOneWidget);
    expect(find.textContaining('버튼을 한 번 누르면 저장돼요'), findsOneWidget);
    expect(find.byKey(const ValueKey('section-undo')), findsOneWidget);
  });

  testWidgets('섹션 버튼을 한 번 누르면 그 섹션으로 onAdd가 불린다', (tester) async {
    final added = <SectionType>[];
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: SectionBook(),
          onAdd: added.add,
          onSeek: (_) {},
          onDelete: (_) {},
          onRename: (_, _) {},
        ),
      ),
    );
    for (final type in SectionType.values) {
      await tester.tap(find.byKey(ValueKey('section-add-${type.id}')));
      await tester.pump();
    }
    expect(added, SectionType.values);
  });

  testWidgets('1회 탭으로 마커가 추가되고 목록에 스냅 결과가 보인다', (tester) async {
    await tester.pumpWidget(_app(_TapBook(grid: _grid(), at: 12.3)));

    await tester.tap(find.byKey(const ValueKey('section-add-chorus')));
    await tester.pump();

    // 12.3초 → 가장 가까운 마디 첫 박 12.0초(7마디)에 스냅.
    expect(find.byKey(const ValueKey('section-chip-chorus')), findsOneWidget);
    expect(find.text('0:12 · 마디 7 스냅'), findsOneWidget);
    expect(find.text('후렴'), findsNWidgets(2)); // 버튼 + 목록
    // 같은 버튼을 다시 눌러도(같은 자리) 하나만 남는다.
    await tester.tap(find.byKey(const ValueKey('section-add-chorus')));
    await tester.pump();
    expect(find.text('0:12 · 마디 7 스냅'), findsOneWidget);
    expect(find.byKey(const ValueKey('section-chip-chorus-2')), findsNothing);

    // 되돌리기 버튼이 켜진다.
    final undo = tester.widget<TextButton>(
      find.byKey(const ValueKey('section-undo')),
    );
    expect(undo.onPressed, isNotNull);
  });

  testWidgets('마커를 누르면 그 시각으로 시크한다 (onSeek)', (tester) async {
    final book = _book();
    final sought = <SectionMarker>[];
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: book,
          onAdd: (_) {},
          onSeek: sought.add,
          onDelete: (_) {},
          onRename: (_, _) {},
          position: const Duration(seconds: 3),
        ),
      ),
    );
    expect(find.text('0:02 · 마디 2 스냅'), findsOneWidget);
    expect(find.text('0:06 · 마디 4 스냅'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('section-chip-verse')));
    await tester.pump();
    expect(sought.single.startSec, 2.0);
    expect(sought.single.type, SectionType.verse);

    await tester.tap(find.byKey(const ValueKey('section-chip-chorus')));
    await tester.pump();
    expect(sought.last.startSec, 6.0);
    expect(sought.last.type, SectionType.chorus);
  });

  testWidgets('마커 삭제 버튼은 그 마커로 onDelete를 부른다', (tester) async {
    final book = _book();
    final deleted = <SectionMarker>[];
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: book,
          onAdd: (_) {},
          onSeek: (_) {},
          onDelete: deleted.add,
          onRename: (_, _) {},
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('section-delete-verse')));
    await tester.pump();
    expect(deleted.single, book.markers.first);
    expect(deleted.single.label, '절');
  });

  testWidgets('이름 바꾸기 대화상자: 저장하면 onRename, 취소하면 아무 일도 없다', (tester) async {
    final book = _book();
    final renamed = <(SectionMarker, String)>[];
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: book,
          onAdd: (_) {},
          onSeek: (_) {},
          onDelete: (_) {},
          onRename: (m, label) => renamed.add((m, label)),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('section-rename-verse')));
    await tester.pumpAndSettle();
    expect(find.text('섹션 이름'), findsOneWidget);
    expect(find.text('저장'), findsOneWidget);
    expect(find.text('취소'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '2절');
    await tester.tap(find.byKey(const ValueKey('section-rename-save')));
    await tester.pumpAndSettle();
    expect(find.text('섹션 이름'), findsNothing);
    expect(renamed.single.$1, book.markers.first);
    expect(renamed.single.$2, '2절');

    // 취소하면 부르지 않는다.
    await tester.tap(find.byKey(const ValueKey('section-rename-chorus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(renamed.length, 1);
  });

  testWidgets('스냅 여부 표시: 마디 스냅·박 스냅·스냅 없음', (tester) async {
    final g = _grid();
    // 박만 있는 그리드(다운비트 없음): 박 스냅.
    final beatsOnly = BeatGrid(
      [for (var i = 0; i < 32; i++) i * 0.5],
      const [],
      120,
      16,
    );
    var book = SectionBook();
    book = book.add(SectionType.intro, 0.1, grid: g).book; // 마디 1
    book = book
        .add(SectionType.bridge, 4.1, grid: beatsOnly)
        .book; // 4.0초, 박 스냅
    book = book.add(SectionType.outro, 9.4, grid: null).book; // 9.4초, 스냅 없음

    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: book,
          onAdd: (_) {},
          onSeek: (_) {},
          onDelete: (_) {},
          onRename: (_, _) {},
        ),
      ),
    );
    expect(find.text('0:00 · 마디 1 스냅'), findsOneWidget);
    expect(find.text('0:04 · 박 스냅'), findsOneWidget);
    expect(find.text('0:09 · 스냅 없음'), findsOneWidget);
  });

  testWidgets('status 문구가 있으면 그걸 보여 준다', (tester) async {
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: SectionBook(source: SectionBook.sourceBeats),
          status: '박자 계산 중…',
          onAdd: (_) {},
          onSeek: (_) {},
          onDelete: (_) {},
          onRename: (_, _) {},
        ),
      ),
    );
    expect(find.text('박자 계산 중…'), findsOneWidget);
  });

  testWidgets('되돌리기 버튼이 onUndo를 부른다', (tester) async {
    var undone = 0;
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: _book(),
          onAdd: (_) {},
          onSeek: (_) {},
          onDelete: (_) {},
          onRename: (_, _) {},
          onUndo: () => undone++,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('section-undo')));
    await tester.pump();
    expect(undone, 1);
  });

  testWidgets('enabled: false(저장된 마커를 읽는 중): 모든 편집 버튼이 꺼진다', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      _app(
        SectionMarkerBar(
          book: _book(),
          enabled: false,
          onAdd: (_) => calls++,
          onSeek: (_) {},
          onDelete: (_) => calls++,
          onRename: (_, _) => calls++,
          onUndo: () => calls++,
        ),
      ),
    );
    for (final type in SectionType.values) {
      final b = tester.widget<OutlinedButton>(
        find.byKey(ValueKey('section-add-${type.id}')),
      );
      expect(b.onPressed, isNull, reason: type.id);
    }
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('section-undo')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('section-delete-verse')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('section-rename-verse')),
          )
          .onPressed,
      isNull,
    );

    // 눌러도 콜백이 불리지 않는다.
    await tester.tap(find.byKey(const ValueKey('section-add-verse')));
    await tester.tap(find.byKey(const ValueKey('section-delete-verse')));
    await tester.tap(find.byKey(const ValueKey('section-undo')));
    await tester.pump();
    expect(calls, 0);
  });
}

/// 한 번 누를 때마다 [at] 시각에 마커를 실제로 추가하는 작은 화면.
/// 되돌리기까지 화면 쪽에서 해 주는 흐름을 그대로 따라간다.
class _TapBook extends StatefulWidget {
  const _TapBook({required this.grid, required this.at});
  final BeatGrid grid;
  final double at;

  @override
  State<_TapBook> createState() => _TapBookState();
}

class _TapBookState extends State<_TapBook> {
  SectionBook _book = SectionBook();
  final _history = <SectionBook>[];

  @override
  Widget build(BuildContext context) => SectionMarkerBar(
    book: _book,
    position: const Duration(seconds: 12),
    status: '누르면 가장 가까운 마디 첫 박에 붙어요',
    onAdd: (type) {
      final res = _book.add(type, widget.at, grid: widget.grid);
      if (!res.added) return;
      setState(() {
        _history.add(_book);
        _book = res.book;
      });
    },
    onSeek: (_) {},
    onDelete: (m) => setState(() {
      _history.add(_book);
      _book = _book.remove(m);
    }),
    onRename: (m, label) => setState(() {
      _history.add(_book);
      _book = _book.rename(m, label);
    }),
    onUndo: _history.isEmpty
        ? null
        : () => setState(() => _book = _history.removeLast()),
  );
}
