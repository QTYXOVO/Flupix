import 'package:flutter/material.dart';

import '../../core/error_log.dart';
import '../../core/nonogram/nonogram_engine.dart';
import '../../core/nonogram/nonogram_store.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';
import 'nonogram_board.dart';
import 'nonogram_widgets.dart';

/// 数织编辑器：绘制图案、实时查看线索，并保存/分享成分享码。
class NonogramEditorPage extends StatefulWidget {
  const NonogramEditorPage({super.key, this.initial});

  /// 编辑已有谜题时传入；为 null 表示新建。
  final NonogramPuzzle? initial;

  @override
  State<NonogramEditorPage> createState() => _NonogramEditorPageState();
}

class _NonogramEditorPageState extends State<NonogramEditorPage> {
  static const List<int> _sizeOptions = <int>[5, 10, 15];

  final NonogramStore _store = NonogramStore();
  late TextEditingController _titleController;
  late int _rows;
  late int _columns;
  late List<bool> _cells;

  bool _fillMode = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _titleController = TextEditingController(text: initial?.title ?? '');
    _rows = initial?.rows ?? 10;
    _columns = initial?.columns ?? 10;
    _cells = initial == null
        ? List<bool>.filled(_rows * _columns, false)
        : List<bool>.of(initial.cells);
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  void _resize(int size) {
    setState(() {
      _rows = size;
      _columns = size;
      _cells = List<bool>.filled(size * size, false);
      _fillMode = true;
    });
  }

  void _applyCell(NonogramCell cell) {
    final index = cell.row * _columns + cell.column;
    if (index < 0 || index >= _cells.length) return;
    if (_cells[index] == _fillMode) return;
    setState(() => _cells[index] = _fillMode);
  }

  void _clearGrid() {
    if (_cells.every((filled) => !filled)) return;
    setState(() => _cells = List<bool>.filled(_cells.length, false));
  }

  NonogramPuzzle _buildPuzzle() {
    final title = _titleController.text.trim();
    return NonogramPuzzle.fromCells(
      title: title.isEmpty ? context.l10n.nonogramDefaultTitle : title,
      rows: _rows,
      columns: _columns,
      cells: _cells,
    );
  }

  Future<NonogramPuzzle?> _save() async {
    if (_saving) return null;
    if (_cells.every((filled) => !filled)) {
      _notify(context.l10n.nonogramEmptyPuzzle);
      return null;
    }
    setState(() => _saving = true);
    try {
      final puzzle = _buildPuzzle();
      final initial = widget.initial;
      if (initial != null && initial.code != puzzle.code) {
        await _store.remove(initial);
      }
      await _store.save(puzzle);
      return puzzle;
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (mounted) _notify('$error');
      return null;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAndClose() async {
    final puzzle = await _save();
    if (puzzle == null || !mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _saveAndShare() async {
    final puzzle = await _save();
    if (puzzle == null || !mounted) return;
    await showNonogramShareDialog(context, puzzle);
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final preview = NonogramPuzzle.fromCells(
      title: '',
      rows: _rows,
      columns: _columns,
      cells: _cells,
    );
    final entries = <NonogramEntry>[
      for (final filled in _cells)
        filled ? NonogramEntry.filled : NonogramEntry.unknown,
    ];
    final selectedSize =
        _rows == _columns && _sizeOptions.contains(_rows) ? _rows : null;

    return ToolPage(
      title: widget.initial == null
          ? l10n.nonogramCreate
          : l10n.nonogramEditTitle,
      subtitle: '$_rows × $_columns',
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              children: [
                SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _titleController,
                        maxLength: 24,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: l10n.nonogramTitleLabel,
                          hintText: l10n.nonogramTitleHint,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(l10n.nonogramSize, style: textTheme.titleSmall),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          segments: [
                            for (final size in _sizeOptions)
                              ButtonSegment<int>(
                                value: size,
                                label: Text('$size × $size'),
                              ),
                          ],
                          selected: <int>{?selectedSize},
                          emptySelectionAllowed: true,
                          showSelectedIcon: false,
                          onSelectionChanged: (values) {
                            if (values.isEmpty) return;
                            _resize(values.first);
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.nonogramSizeHint,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SectionCard(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<bool>(
                          segments: [
                            ButtonSegment<bool>(
                              value: true,
                              icon: const Icon(Icons.brush_rounded, size: 18),
                              label: Text(l10n.nonogramFillMode),
                            ),
                            ButtonSegment<bool>(
                              value: false,
                              icon: const Icon(
                                Icons.cleaning_services_outlined,
                                size: 18,
                              ),
                              label: Text(l10n.nonogramEraseMode),
                            ),
                          ],
                          selected: <bool>{_fillMode},
                          showSelectedIcon: false,
                          onSelectionChanged: (values) =>
                              setState(() => _fillMode = values.first),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: _clearGrid,
                        icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                        label: Text(l10n.commonClear),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: NonogramBoard(
                    puzzle: preview,
                    entries: entries,
                    onTap: _applyCell,
                    onDrag: _applyCell,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.nonogramEditorHint,
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Material(
            color: scheme.surface,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : _saveAndShare,
                      icon: const Icon(Icons.ios_share_rounded, size: 18),
                      label: Text(l10n.nonogramSaveAndShare),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _saveAndClose,
                      icon: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_rounded, size: 18),
                      label: Text(l10n.nonogramSavePuzzle),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
