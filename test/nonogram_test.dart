import 'dart:convert';

import 'package:flupix/core/nonogram/nonogram_engine.dart';
import 'package:flupix/core/nonogram/nonogram_store.dart';
import 'package:flupix/l10n/l10n.dart';
import 'package:flupix/tools/nonogram/nonogram_board.dart';
import 'package:flupix/tools/nonogram/nonogram_page.dart';
import 'package:flupix/tools/nonogram/nonogram_play_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('数织线索', () {
    test('空行与空列显示为 0', () {
      final puzzle = NonogramPuzzle.fromCells(
        title: '',
        rows: 2,
        columns: 2,
        cells: const <bool>[false, false, false, false],
      );
      expect(puzzle.rowClue(0), const <int>[0]);
      expect(puzzle.columnClue(0), const <int>[0]);
    });

    test('连续与分段涂色生成正确线索', () {
      final puzzle = NonogramPuzzle.fromLines(
        lines: const <String>['#..#', '##..', '..#.'],
      );
      expect(puzzle.rowClues, const <List<int>>[
        <int>[1, 1],
        <int>[2],
        <int>[1],
      ]);
      expect(puzzle.columnClues, const <List<int>>[
        <int>[2],
        <int>[1],
        <int>[1],
        <int>[1],
      ]);
    });

    test('字符画短行自动补空', () {
      final puzzle = NonogramPuzzle.fromLines(lines: const <String>['#', '##']);
      expect(puzzle.rows, 2);
      expect(puzzle.columns, 2);
      expect(puzzle.cells, const <bool>[true, false, true, true]);
    });

    test('空图案会被拒绝', () {
      expect(
        () => NonogramPuzzle.fromLines(lines: const <String>[]),
        throwsArgumentError,
      );
    });
  });

  group('数织行列满足判定', () {
    final puzzle = NonogramPuzzle.fromLines(
      lines: const <String>['##..', '..#.'],
    );

    test('段长匹配即满足，不校验位置', () {
      expect(
        nonogramLineSatisfied(
          puzzle.rowClue(0),
          const <bool>[true, true, false, false],
        ),
        isTrue,
      );
      // 答案在第 3 列，玩家涂在第 4 列，段长一致仍然视为满足。
      expect(
        nonogramLineSatisfied(
          puzzle.rowClue(1),
          const <bool>[false, false, false, true],
        ),
        isTrue,
      );
    });

    test('少涂或多涂都不满足', () {
      expect(
        nonogramLineSatisfied(
          puzzle.rowClue(0),
          const <bool>[true, false, false, false],
        ),
        isFalse,
      );
      expect(
        nonogramLineSatisfied(
          puzzle.rowClue(0),
          const <bool>[true, true, true, false],
        ),
        isFalse,
      );
    });

    test('空线线索在未涂色时满足', () {
      final empty = NonogramPuzzle.fromLines(lines: const <String>['..', '..']);
      expect(
        nonogramLineSatisfied(
          empty.rowClue(0),
          const <bool>[false, false],
        ),
        isTrue,
      );
    });
  });

  group('数织分享码', () {
    final puzzle = NonogramPuzzle.fromLines(
      title: '爱心 ♥',
      lines: const <String>['#..#', '##..', '..#.'],
    );

    test('编码解码保持图案与标题', () {
      final decoded = NonogramPuzzle.decode(puzzle.code);
      expect(decoded.title, '爱心 ♥');
      expect(decoded.rows, 3);
      expect(decoded.columns, 4);
      expect(decoded.cells, puzzle.cells);
      expect(decoded.code, puzzle.code);
    });

    test('非法分享码返回 null', () {
      expect(NonogramPuzzle.tryDecode(''), isNull);
      expect(NonogramPuzzle.tryDecode('random text'), isNull);
      expect(NonogramPuzzle.tryDecode('FLPXNO1.abc'), isNull);
      expect(
        NonogramPuzzle.tryDecode(
          puzzle.code.substring(0, puzzle.code.length - 6),
        ),
        isNull,
      );
    });

    test('拒绝超出尺寸上限的分享码', () {
      final payload = jsonEncode(<String, Object>{
        'v': 1,
        't': 'oversize',
        'r': 99,
        'c': 99,
        'd': '',
      });
      final code =
          'FLPXNO1.${base64Url.encode(utf8.encode(payload)).replaceAll('=', '')}';
      expect(NonogramPuzzle.tryDecode(code), isNull);
    });
  });

  group('数织胜负判定', () {
    final puzzle = NonogramPuzzle.fromLines(
      lines: const <String>['#..#', '##..', '..#.'],
    );

    test('满足全部行列线索时获胜', () {
      expect(puzzle.solves(puzzle.cells), isTrue);
    });

    test('多解谜题的另一种合法解同样获胜', () {
      // 2×2 的四个线索都是 1，两条对角线都是合法答案。
      final ambiguous = NonogramPuzzle.fromLines(
        lines: const <String>['#.', '.#'],
      );
      expect(ambiguous.solves(const <bool>[true, false, false, true]), isTrue);
      expect(ambiguous.solves(const <bool>[false, true, true, false]), isTrue);
    });

    test('格子数量不一致时不算完成', () {
      final incomplete = List<bool>.filled(puzzle.cellCount - 1, false);
      expect(puzzle.solves(incomplete), isFalse);
    });

    test('违反线索的填涂不算完成', () {
      final missing = List<bool>.of(puzzle.cells)..[0] = false;
      final extra = List<bool>.of(puzzle.cells)..[1] = true;
      expect(puzzle.solves(missing), isFalse);
      expect(puzzle.solves(extra), isFalse);
    });

    test('只满足行线索但列线索不符时不算完成', () {
      // 三条行线索都是 1；把三格都放在第一列虽然满足行线索，
      // 但第一列的连续段变成 3，与列线索 1 不符。
      final puzzle = NonogramPuzzle.fromLines(
        lines: const <String>['#..', '.#.', '..#'],
      );
      const allInFirstColumn = <bool>[
        true, false, false,
        true, false, false,
        true, false, false,
      ];
      expect(puzzle.solves(allInFirstColumn), isFalse);
    });
  });

  group('数织本地存储', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('保存会去重，删除后清空', () async {
      final store = NonogramStore();
      final puzzle = NonogramPuzzle.fromLines(
        title: '小图',
        lines: const <String>['#.', '##'],
      );
      await store.save(puzzle);
      await store.save(puzzle);

      var items = await store.load();
      expect(items.length, 1);
      expect(items.single.code, puzzle.code);

      await store.remove(puzzle);
      expect(await store.load(), isEmpty);
    });
  });

  testWidgets('数织首页展示推荐谜题与创建入口', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(_host(const NonogramPage()));
    await tester.pumpAndSettle();

    expect(find.text('推荐谜题'), findsOneWidget);
    expect(find.text('创建谜题'), findsOneWidget);
    expect(find.text('爱心'), findsOneWidget);
    expect(find.text('我的谜题'), findsOneWidget);
  });

  testWidgets('填满答案后弹出完成提示', (tester) async {
    final puzzle = NonogramPuzzle.fromLines(
      title: '两格',
      lines: const <String>['##', '..'],
    );
    await tester.pumpWidget(_host(NonogramPlayPage(puzzle: puzzle)));
    await tester.pump();

    final board = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is NonogramPainter,
    );
    expect(board, findsOneWidget);
    final origin = tester.getTopLeft(board);
    final layout = NonogramBoardLayout.fit(
      puzzle: puzzle,
      maxWidth: tester.getSize(board).width,
    );

    Offset cellCenter(int row, int column) {
      return origin +
          Offset(
            layout.gridRect.left + (column + 0.5) * layout.cell,
            layout.gridRect.top + (row + 0.5) * layout.cell,
          );
    }

    await tester.tapAt(cellCenter(0, 0));
    await tester.pump();
    await tester.tapAt(cellCenter(0, 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('完成！'), findsOneWidget);
  });
  testWidgets('选择 X 工具后点击直接标记', (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final puzzle = NonogramPuzzle.fromLines(
      title: '工具',
      lines: const <String>['##', '..'],
    );
    await tester.pumpWidget(_host(NonogramPlayPage(puzzle: puzzle)));
    await tester.pump();

    await tester.tap(find.text('标记'));
    await tester.pump();

    final boardFinder = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is NonogramPainter,
    );
    final layout = NonogramBoardLayout.fit(
      puzzle: puzzle,
      maxWidth: tester.getSize(boardFinder).width,
    );
    final origin = tester.getTopLeft(boardFinder);
    await tester.tapAt(
      origin +
          Offset(
            layout.gridRect.left + layout.cell * 0.5,
            layout.gridRect.top + layout.cell * 0.5,
          ),
    );
    await tester.pump();

    final board = tester.widget<NonogramBoard>(find.byType(NonogramBoard));
    expect(board.entries[0], NonogramEntry.marked);
  });

  testWidgets('再次点击同一格可取消填涂', (tester) async {
    final puzzle = NonogramPuzzle.fromLines(
      title: '取消',
      lines: const <String>['#.', '.#'],
    );
    await tester.pumpWidget(_host(NonogramPlayPage(puzzle: puzzle)));
    await tester.pump();

    final geometry = _boardGeometry(tester, puzzle);
    final center =
        geometry.origin +
        Offset(
          geometry.layout.gridRect.left + geometry.layout.cell * 0.5,
          geometry.layout.gridRect.top + geometry.layout.cell * 0.5,
        );

    await tester.tapAt(center);
    await tester.pump();
    expect(
      tester.widget<NonogramBoard>(find.byType(NonogramBoard)).entries[0],
      NonogramEntry.filled,
    );

    await tester.tapAt(center);
    await tester.pump();
    expect(
      tester.widget<NonogramBoard>(find.byType(NonogramBoard)).entries[0],
      NonogramEntry.unknown,
    );
  });

  testWidgets('按住拖动可连续填涂', (tester) async {
    final puzzle = NonogramPuzzle.fromLines(
      title: '拖动',
      lines: const <String>['#.', '.#'],
    );
    await tester.pumpWidget(_host(NonogramPlayPage(puzzle: puzzle)));
    await tester.pump();

    final geometry = _boardGeometry(tester, puzzle);
    final cell = geometry.layout.cell;
    final start =
        geometry.origin +
        Offset(
          geometry.layout.gridRect.left + cell * 0.5,
          geometry.layout.gridRect.top + cell * 0.5,
        );

    final gesture = await tester.startGesture(start);
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.3, 0));
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.5, 0));
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.5, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final board = tester.widget<NonogramBoard>(find.byType(NonogramBoard));
    expect(board.entries[0], NonogramEntry.filled);
    expect(board.entries[1], NonogramEntry.filled);
  });

  testWidgets('从已涂格开始拖动可连续擦除', (tester) async {
    final puzzle = NonogramPuzzle.fromLines(
      title: '擦除',
      lines: const <String>['#.', '.#'],
    );
    await tester.pumpWidget(_host(NonogramPlayPage(puzzle: puzzle)));
    await tester.pump();

    final geometry = _boardGeometry(tester, puzzle);
    final cell = geometry.layout.cell;
    final first =
        geometry.origin +
        Offset(
          geometry.layout.gridRect.left + cell * 0.5,
          geometry.layout.gridRect.top + cell * 0.5,
        );
    final second = first + Offset(cell, 0);

    await tester.tapAt(first);
    await tester.pump();
    await tester.tapAt(second);
    await tester.pump();
    expect(
      tester.widget<NonogramBoard>(find.byType(NonogramBoard)).entries[1],
      NonogramEntry.filled,
    );

    // 从已涂格起笔，整笔切换为擦除模式。
    final gesture = await tester.startGesture(first);
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.3, 0));
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.5, 0));
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.5, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final board = tester.widget<NonogramBoard>(find.byType(NonogramBoard));
    expect(board.entries[0], NonogramEntry.unknown);
    expect(board.entries[1], NonogramEntry.unknown);
  });

  testWidgets('拖动擦除不会清除 X 标记', (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final puzzle = NonogramPuzzle.fromLines(
      title: '类型',
      lines: const <String>['#.', '.#'],
    );
    await tester.pumpWidget(_host(NonogramPlayPage(puzzle: puzzle)));
    await tester.pump();

    final geometry = _boardGeometry(tester, puzzle);
    final cell = geometry.layout.cell;
    final first =
        geometry.origin +
        Offset(
          geometry.layout.gridRect.left + cell * 0.5,
          geometry.layout.gridRect.top + cell * 0.5,
        );
    final second = first + Offset(cell, 0);

    // 先把第二格标成 X，再用方块涂第一格。
    await tester.tap(find.text('标记'));
    await tester.pump();
    await tester.tapAt(second);
    await tester.pump();
    await tester.tap(find.text('涂色'));
    await tester.pump();
    await tester.tapAt(first);
    await tester.pump();

    // 从方块格起笔拖动，只擦除方块，X 标记保留。
    final gesture = await tester.startGesture(first);
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.3, 0));
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.5, 0));
    await tester.pump();
    await gesture.moveBy(Offset(cell * 0.5, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final board = tester.widget<NonogramBoard>(find.byType(NonogramBoard));
    expect(board.entries[0], NonogramEntry.unknown);
    expect(board.entries[1], NonogramEntry.marked);
  });

  testWidgets('双指缩放会更新缩放比例且不会误涂', (tester) async {
    final puzzle = NonogramPuzzle.fromLines(
      title: '缩放',
      lines: const <String>['##', '..'],
    );
    await tester.pumpWidget(_host(NonogramPlayPage(puzzle: puzzle)));
    await tester.pump();

    final geometry = _boardGeometry(tester, puzzle);
    final cell = geometry.layout.cell;
    final center =
        geometry.origin +
        Offset(
          geometry.layout.gridRect.center.dx,
          geometry.layout.gridRect.center.dy,
        );
    final left = center - Offset(cell * 0.5, 0);
    final right = center + Offset(cell * 0.5, 0);

    final first = await tester.createGesture();
    final second = await tester.createGesture();
    await first.down(left);
    await second.down(right);
    await tester.pump();

    // 两指各向外移动半格，间距翻倍，缩放变为 200%。
    await first.moveBy(Offset(-cell * 0.5, 0));
    await second.moveBy(Offset(cell * 0.5, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();

    expect(find.text('200%'), findsOneWidget);
    final board = tester.widget<NonogramBoard>(find.byType(NonogramBoard));
    expect(
      board.entries.every((entry) => entry == NonogramEntry.unknown),
      isTrue,
    );
  });

  group('棋盘重绘', () {
    testWidgets('原地修改条目后棋盘会重绘', (tester) async {
      final puzzle = NonogramPuzzle.fromLines(lines: const <String>['#.', '.#']);
      final entries = List<NonogramEntry>.filled(
        puzzle.rows * puzzle.columns,
        NonogramEntry.unknown,
      );

      Widget buildBoard() => _host(
        Scaffold(
          body: NonogramBoard(puzzle: puzzle, entries: entries, maxWidth: 300),
        ),
      );

      await tester.pumpWidget(buildBoard());
      final before = _painterOf(tester);

      entries[0] = NonogramEntry.filled;
      await tester.pumpWidget(buildBoard());
      final after = _painterOf(tester);

      expect(after.shouldRepaint(before), isTrue);
    });
  });
}

NonogramPainter _painterOf(WidgetTester tester) {
  final paint = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .firstWhere((widget) => widget.painter is NonogramPainter);
  return paint.painter! as NonogramPainter;
}

({NonogramBoardLayout layout, Offset origin}) _boardGeometry(
  WidgetTester tester,
  NonogramPuzzle puzzle,
) {
  final finder = find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter is NonogramPainter,
  );
  return (
    layout: NonogramBoardLayout.fit(
      puzzle: puzzle,
      maxWidth: tester.getSize(finder).width,
    ),
    origin: tester.getTopLeft(finder),
  );
}

Widget _host(Widget child) {
  return MaterialApp(
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: child,
  );
}
