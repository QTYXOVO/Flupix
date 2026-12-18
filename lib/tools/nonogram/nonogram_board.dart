import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/nonogram/nonogram_engine.dart';

/// 玩家在棋盘上留下的状态。
enum NonogramEntry { unknown, filled, marked }

/// 棋盘布局：按可用宽度同时为线索留出空间。
class NonogramBoardLayout {
  factory NonogramBoardLayout.fit({
    required NonogramPuzzle puzzle,
    required double maxWidth,
  }) {
    final maxRowClues = puzzle.rowClues.fold<int>(
      1,
      (value, clues) => math.max(value, clues.length),
    );
    final maxColumnClues = puzzle.columnClues.fold<int>(
      1,
      (value, clues) => math.max(value, clues.length),
    );
    final available = math.max(120.0, maxWidth);
    final cell = math.min(
      available / (puzzle.columns + maxRowClues + 0.4),
      available / (puzzle.rows + maxColumnClues + 0.4),
    );
    return NonogramBoardLayout._(
      puzzle: puzzle,
      cell: cell,
      maxRowClues: maxRowClues,
      maxColumnClues: maxColumnClues,
    );
  }

  NonogramBoardLayout._({
    required this.puzzle,
    required this.cell,
    required this.maxRowClues,
    required this.maxColumnClues,
  }) : padding = cell * 0.2,
       rowGutter = maxRowClues * cell + cell * 0.2,
       columnGutter = maxColumnClues * cell + cell * 0.2;

  final NonogramPuzzle puzzle;
  final double cell;
  final int maxRowClues;
  final int maxColumnClues;
  final double padding;
  final double rowGutter;
  final double columnGutter;

  double get width => rowGutter + puzzle.columns * cell + padding;

  double get height => columnGutter + puzzle.rows * cell + padding;

  Size get size => Size(width, height);

  Rect get gridRect => Rect.fromLTWH(
    rowGutter,
    columnGutter,
    puzzle.columns * cell,
    puzzle.rows * cell,
  );

  /// 把棋盘内的局部坐标换算为格子；落在线索区或棋盘外时返回 null。
  NonogramCell? cellAt(Offset position) {
    final dx = position.dx - rowGutter;
    final dy = position.dy - columnGutter;
    if (dx < 0 || dy < 0) return null;
    final column = (dx / cell).floor();
    final row = (dy / cell).floor();
    if (row < 0 || row >= puzzle.rows) return null;
    if (column < 0 || column >= puzzle.columns) return null;
    return NonogramCell(row, column);
  }
}

/// 数织棋盘：负责绘制线索与格子，并把点击/拖动转成格子坐标。
class NonogramBoard extends StatelessWidget {
  const NonogramBoard({
    super.key,
    required this.puzzle,
    required this.entries,
    this.onTap,
    this.onDrag,
    this.onDragStart,
    this.onDragEnd,
    this.onMark,
    this.maxWidth = 560,
  });

  final NonogramPuzzle puzzle;
  final List<NonogramEntry> entries;

  /// 单击格子。
  final ValueChanged<NonogramCell>? onTap;

  /// 按住并拖动经过的格子，用于连续涂色或擦除。
  final ValueChanged<NonogramCell>? onDrag;

  /// 一次拖动开始/结束，用于让调用方按起始格决定整笔的涂/擦模式。
  final VoidCallback? onDragStart;
  final VoidCallback? onDragEnd;

  /// 长按或右键格子，用于快速标记。
  final ValueChanged<NonogramCell>? onMark;

  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = math.min(
          maxWidth,
          constraints.maxWidth.isFinite ? constraints.maxWidth : maxWidth,
        );
        final layout = NonogramBoardLayout.fit(
          puzzle: puzzle,
          maxWidth: available,
        );

        void handleTap(Offset position) {
          final cell = layout.cellAt(position);
          if (cell != null) onTap?.call(cell);
        }

        void handleMark(Offset position) {
          final cell = layout.cellAt(position);
          if (cell != null) onMark?.call(cell);
        }

        void handleDrag(Offset position) {
          final cell = layout.cellAt(position);
          if (cell != null) onDrag?.call(cell);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: onTap == null ? null : (details) => handleTap(details.localPosition),
          onLongPressStart: onMark == null
              ? null
              : (details) => handleMark(details.localPosition),
          onSecondaryTapUp: onMark == null
              ? null
              : (details) => handleMark(details.localPosition),
          onPanStart: onDrag == null
              ? null
              : (details) {
                  onDragStart?.call();
                  handleDrag(details.localPosition);
                },
          onPanUpdate: onDrag == null
              ? null
              : (details) => handleDrag(details.localPosition),
          onPanEnd: onDrag == null ? null : (_) => onDragEnd?.call(),
          onPanCancel: onDrag == null ? null : () => onDragEnd?.call(),
          child: CustomPaint(
            size: layout.size,
            painter: NonogramPainter(
              puzzle: puzzle,
              // 调用方通常是原地修改同一个列表，这里按当前帧快照一份，
              // 否则 shouldRepaint 无法感知内容变化。
              entries: List<NonogramEntry>.of(entries),
              layout: layout,
              scheme: scheme,
            ),
          ),
        );
      },
    );
  }
}

class NonogramPainter extends CustomPainter {
  NonogramPainter({
    required this.puzzle,
    required this.entries,
    required this.layout,
    required this.scheme,
  });

  final NonogramPuzzle puzzle;
  final List<NonogramEntry> entries;
  final NonogramBoardLayout layout;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = layout.gridRect;
    final cell = layout.cell;

    canvas.drawRRect(
      RRect.fromRectAndRadius(grid, Radius.circular(cell * 0.2)),
      Paint()..color = scheme.surfaceContainerLowest,
    );

    _paintEntries(canvas, grid, cell);
    _paintGridLines(canvas, grid, cell);
    _paintClues(canvas, cell);
  }

  void _paintEntries(Canvas canvas, Rect grid, double cell) {
    final filledPaint = Paint()..color = scheme.primary;
    final markPaint = Paint()
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.72)
      ..strokeWidth = math.max(1.4, cell * 0.08)
      ..strokeCap = StrokeCap.round;

    for (var row = 0; row < puzzle.rows; row++) {
      for (var column = 0; column < puzzle.columns; column++) {
        final entry = entries[row * puzzle.columns + column];
        if (entry == NonogramEntry.unknown) continue;
        final rect = Rect.fromLTWH(
          grid.left + column * cell,
          grid.top + row * cell,
          cell,
          cell,
        );
        if (entry == NonogramEntry.filled) {
          final inset = math.max(1.0, cell * 0.07);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              rect.deflate(inset),
              Radius.circular(cell * 0.16),
            ),
            filledPaint,
          );
        } else {
          final inset = math.max(2.0, cell * 0.3);
          final area = rect.deflate(inset);
          canvas
            ..drawLine(area.topLeft, area.bottomRight, markPaint)
            ..drawLine(area.topRight, area.bottomLeft, markPaint);
        }
      }
    }
  }

  void _paintGridLines(Canvas canvas, Rect grid, double cell) {
    final minor = Paint()
      ..color = scheme.onSurface.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    final major = Paint()
      ..color = scheme.onSurface.withValues(alpha: 0.45)
      ..strokeWidth = math.max(1.6, cell * 0.06);

    for (var column = 0; column <= puzzle.columns; column++) {
      final x = grid.left + column * cell;
      canvas.drawLine(
        Offset(x, grid.top),
        Offset(x, grid.bottom),
        column % 5 == 0 || column == puzzle.columns ? major : minor,
      );
    }
    for (var row = 0; row <= puzzle.rows; row++) {
      final y = grid.top + row * cell;
      canvas.drawLine(
        Offset(grid.left, y),
        Offset(grid.right, y),
        row % 5 == 0 || row == puzzle.rows ? major : minor,
      );
    }
  }

  void _paintClues(Canvas canvas, double cell) {
    final fontSize = (cell * 0.52).clamp(7.0, 18.0);
    final baseStyle = TextStyle(
      fontSize: fontSize,
      height: 1,
      fontWeight: FontWeight.w600,
      color: scheme.onSurfaceVariant,
    );
    final emptyStyle = baseStyle.copyWith(
      color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
    );
    final satisfiedStyle = baseStyle.copyWith(
      fontWeight: FontWeight.w700,
      color: scheme.brightness == Brightness.dark
          ? const Color(0xFF81C784)
          : const Color(0xFF2E7D32),
    );

    final rowSatisfied = List<bool>.generate(puzzle.rows, (row) {
      final filled = <bool>[
        for (var column = 0; column < puzzle.columns; column++)
          entries[row * puzzle.columns + column] == NonogramEntry.filled,
      ];
      return nonogramLineSatisfied(puzzle.rowClue(row), filled);
    });
    final columnSatisfied = List<bool>.generate(puzzle.columns, (column) {
      final filled = <bool>[
        for (var row = 0; row < puzzle.rows; row++)
          entries[row * puzzle.columns + column] == NonogramEntry.filled,
      ];
      return nonogramLineSatisfied(puzzle.columnClue(column), filled);
    });

    void drawClue(
      String text,
      Offset center, {
      required bool empty,
      required bool satisfied,
    }) {
      final style = satisfied
          ? satisfiedStyle
          : (empty ? emptyStyle : baseStyle);
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout();
      painter.paint(
        canvas,
        Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
      );
    }

    for (var row = 0; row < puzzle.rows; row++) {
      final clues = puzzle.rowClue(row);
      final startX = layout.rowGutter - layout.padding - clues.length * cell;
      for (var i = 0; i < clues.length; i++) {
        drawClue(
          '${clues[i]}',
          Offset(
            startX + (i + 0.5) * cell,
            layout.columnGutter + (row + 0.5) * cell,
          ),
          empty: clues[i] == 0,
          satisfied: rowSatisfied[row],
        );
      }
    }

    for (var column = 0; column < puzzle.columns; column++) {
      final clues = puzzle.columnClue(column);
      final startY =
          layout.columnGutter - layout.padding - clues.length * cell;
      for (var i = 0; i < clues.length; i++) {
        drawClue(
          '${clues[i]}',
          Offset(
            layout.rowGutter + (column + 0.5) * cell,
            startY + (i + 0.5) * cell,
          ),
          empty: clues[i] == 0,
          satisfied: columnSatisfied[column],
        );
      }
    }
  }

  @override
  bool shouldRepaint(NonogramPainter oldDelegate) {
    return oldDelegate.puzzle != puzzle ||
        !listEquals(oldDelegate.entries, entries) ||
        oldDelegate.layout.cell != layout.cell ||
        oldDelegate.scheme != scheme;
  }
}

/// 谜题缩略图：直接把答案画成像素图，用于列表预览。
class NonogramPreview extends StatelessWidget {
  const NonogramPreview({super.key, required this.puzzle, this.size = 56});

  final NonogramPuzzle puzzle;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(size * 0.26),
      ),
      clipBehavior: Clip.antiAlias,
      padding: EdgeInsets.all(size * 0.12),
      child: CustomPaint(
        painter: _NonogramPreviewPainter(
          puzzle: puzzle,
          color: scheme.primary,
        ),
      ),
    );
  }
}

class _NonogramPreviewPainter extends CustomPainter {
  _NonogramPreviewPainter({required this.puzzle, required this.color});

  final NonogramPuzzle puzzle;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = math.min(size.width / puzzle.columns, size.height / puzzle.rows);
    final left = (size.width - cell * puzzle.columns) / 2;
    final top = (size.height - cell * puzzle.rows) / 2;
    final paint = Paint()..color = color;
    for (var row = 0; row < puzzle.rows; row++) {
      for (var column = 0; column < puzzle.columns; column++) {
        if (!puzzle.at(row, column)) continue;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              left + column * cell,
              top + row * cell,
              cell,
              cell,
            ).deflate(cell * 0.06),
            Radius.circular(cell * 0.2),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_NonogramPreviewPainter oldDelegate) {
    return oldDelegate.puzzle != puzzle || oldDelegate.color != color;
  }
}
