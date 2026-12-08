import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/nonogram/nonogram_engine.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';
import 'nonogram_board.dart';
import 'nonogram_viewport.dart';
import 'nonogram_widgets.dart';

/// 数织游玩页：点击填涂、长按/右键标记，全部涂对即获胜。
class NonogramPlayPage extends StatefulWidget {
  const NonogramPlayPage({super.key, required this.puzzle});

  final NonogramPuzzle puzzle;

  @override
  State<NonogramPlayPage> createState() => _NonogramPlayPageState();
}

class _NonogramPlayPageState extends State<NonogramPlayPage> {
  late List<NonogramEntry> _entries;
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _ticker;
  bool _solved = false;

  /// 当前绘制工具：方块、X 标记或擦除。
  NonogramEntry _tool = NonogramEntry.filled;

  /// 一次拖动中实际使用的模式：从已涂格起笔时整笔转为擦除。
  NonogramEntry? _strokeTool;

  /// 擦除笔只清除起笔时对应的类型，避免顺手清掉另一种标记。
  NonogramEntry? _strokeEraseTarget;

  /// 棋盘缩放比例，仅用于顶部信息展示。
  double _zoom = 1;

  @override
  void initState() {
    super.initState();
    _entries = List<NonogramEntry>.filled(
      widget.puzzle.cellCount,
      NonogramEntry.unknown,
    );
    _startClock();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _stopwatch.stop();
    super.dispose();
  }

  void _startClock() {
    _stopwatch
      ..reset()
      ..start();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !_solved) setState(() {});
    });
  }

  void _handleTap(NonogramCell cell) {
    if (_solved) return;
    final index = cell.row * widget.puzzle.columns + cell.column;
    // 再次点击同一格时取消，方便快速删除误涂。
    final next = _entries[index] == _tool ? NonogramEntry.unknown : _tool;
    if (next == _entries[index]) return;
    setState(() => _entries[index] = next);
    if (next == NonogramEntry.filled) _checkSolved();
  }

  /// 按住拖动时连续应用当前工具；从已涂格起笔时整笔改为擦除。
  void _handleDrag(NonogramCell cell) {
    if (_solved) return;
    final index = cell.row * widget.puzzle.columns + cell.column;
    final tool = _strokeTool ?? _resolveStrokeTool(index);
    _strokeTool = tool;
    if (tool == NonogramEntry.unknown) {
      final target = _strokeEraseTarget;
      if (target != null && _entries[index] != target) return;
    }
    if (_entries[index] == tool) return;
    setState(() => _entries[index] = tool);
    if (tool == NonogramEntry.filled) _checkSolved();
  }

  NonogramEntry _resolveStrokeTool(int startIndex) {
    if (_tool == NonogramEntry.unknown) {
      // 主动选择橡皮擦时可以清除任意类型。
      _strokeEraseTarget = null;
      return NonogramEntry.unknown;
    }
    if (_entries[startIndex] == _tool) {
      _strokeEraseTarget = _tool;
      return NonogramEntry.unknown;
    }
    _strokeEraseTarget = null;
    return _tool;
  }

  void _resetStroke() {
    _strokeTool = null;
    _strokeEraseTarget = null;
  }

  void _handleMark(NonogramCell cell) {
    if (_solved) return;
    final index = cell.row * widget.puzzle.columns + cell.column;
    setState(() {
      _entries[index] = _entries[index] == NonogramEntry.marked
          ? NonogramEntry.unknown
          : NonogramEntry.marked;
    });
  }

  void _checkSolved() {
    final filled = <bool>[
      for (final entry in _entries) entry == NonogramEntry.filled,
    ];
    if (!widget.puzzle.solves(filled)) return;
    final elapsed = _formatDuration(_stopwatch.elapsed);
    _ticker?.cancel();
    _ticker = null;
    _stopwatch.stop();
    setState(() => _solved = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showWinDialog(elapsed);
    });
  }

  Future<void> _showWinDialog(String elapsed) async {
    final l10n = context.l10n;
    final title = nonogramTitleText(l10n, widget.puzzle);
    final again = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.auto_awesome),
        title: Text(l10n.nonogramSolvedTitle),
        content: Text(l10n.nonogramSolvedBody(elapsed, title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.nonogramBackToList),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.nonogramPlayAgain),
          ),
        ],
      ),
    );
    if (!mounted || again != true) return;
    _restart();
  }

  void _restart() {
    setState(() {
      _entries.fillRange(0, _entries.length, NonogramEntry.unknown);
      _solved = false;
    });
    _startClock();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final title = nonogramTitleText(l10n, widget.puzzle);
    final filledCount = _entries
        .where((entry) => entry == NonogramEntry.filled)
        .length;

    return ToolPage(
      title: title,
      subtitle: l10n.nonogramPlaySubtitle,
      actions: [
        IconButton(
          tooltip: l10n.commonShare,
          onPressed: () => showNonogramShareDialog(context, widget.puzzle),
          icon: const Icon(Icons.ios_share_rounded),
        ),
        IconButton(
          tooltip: l10n.nonogramReset,
          onPressed: _restart,
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: LayoutBuilder(
        builder: (context, constraints) {
          final boardWidth = math.min(560.0, constraints.maxWidth - 40);
          final boardLayout = NonogramBoardLayout.fit(
            puzzle: widget.puzzle,
            maxWidth: boardWidth,
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _InfoChip(
                    icon: Icons.timer_outlined,
                    label: l10n.nonogramTime,
                    value: _formatDuration(_stopwatch.elapsed),
                  ),
                  _InfoChip(
                    icon: Icons.brush_outlined,
                    label: l10n.nonogramFilled,
                    value: '$filledCount/${widget.puzzle.filledCount}',
                  ),
                  _InfoChip(
                    icon: Icons.grid_on_rounded,
                    label: l10n.nonogramSize,
                    value: '${widget.puzzle.rows} × ${widget.puzzle.columns}',
                  ),
                  _InfoChip(
                    icon: Icons.zoom_in_rounded,
                    label: l10n.nonogramZoom,
                    value: '${(_zoom * 100).round()}%',
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Center(
                child: NonogramZoomViewport(
                  width: boardLayout.width,
                  height: boardLayout.height,
                  onScaleChanged: (value) {
                    if (!mounted || (value - _zoom).abs() < 0.001) return;
                    setState(() => _zoom = value);
                  },
                  builder: (interactive) => NonogramBoard(
                    puzzle: widget.puzzle,
                    entries: _entries,
                    maxWidth: boardWidth,
                    onTap: (cell) {
                      if (interactive) _handleTap(cell);
                    },
                    onDrag: (cell) {
                      if (interactive) _handleDrag(cell);
                    },
                    onDragStart: () {
                      if (interactive) _resetStroke();
                    },
                    onDragEnd: () {
                      if (interactive) _resetStroke();
                    },
                    onMark: (cell) {
                      if (interactive) _handleMark(cell);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SectionCard(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<NonogramEntry>(
                    segments: [
                      ButtonSegment<NonogramEntry>(
                        value: NonogramEntry.filled,
                        icon: const Icon(
                          Icons.crop_square_rounded,
                          size: 18,
                        ),
                        label: Text(l10n.nonogramFillMode),
                      ),
                      ButtonSegment<NonogramEntry>(
                        value: NonogramEntry.marked,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        label: Text(l10n.nonogramMarkMode),
                      ),
                      ButtonSegment<NonogramEntry>(
                        value: NonogramEntry.unknown,
                        icon: const Icon(
                          Icons.cleaning_services_outlined,
                          size: 18,
                        ),
                        label: Text(l10n.nonogramEraseMode),
                      ),
                    ],
                    selected: <NonogramEntry>{_tool},
                    showSelectedIcon: false,
                    onSelectionChanged: (values) =>
                        setState(() => _tool = values.first),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _solved ? l10n.nonogramSolvedHint : l10n.nonogramCellHint,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  height: 1.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (duration.inHours > 0) {
    return '${duration.inHours}:$minutes:$seconds';
  }
  return '$minutes:$seconds';
}
