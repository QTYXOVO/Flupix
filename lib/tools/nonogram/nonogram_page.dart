import 'package:flutter/material.dart';

import '../../core/nonogram/nonogram_engine.dart';
import '../../core/nonogram/nonogram_store.dart';
import '../../l10n/l10n.dart';
import '../../navigation/app_routes.dart';
import '../../widgets/ui_kit.dart';
import 'nonogram_board.dart';
import 'nonogram_widgets.dart';

class _PresetPuzzle {
  const _PresetPuzzle(this.id, this.lines);

  final String id;
  final List<String> lines;
}

const List<_PresetPuzzle> _presets = <_PresetPuzzle>[
  _PresetPuzzle('heart', <String>[
    '.#.#.',
    '#####',
    '#####',
    '.###.',
    '..#..',
  ]),
  _PresetPuzzle('arrow', <String>[
    '..#..',
    '.###.',
    '#.#.#',
    '..#..',
    '..#..',
  ]),
  _PresetPuzzle('smiley', <String>[
    '..######..',
    '.#......#.',
    '#..#..#..#',
    '#........#',
    '#.#....#.#',
    '#..#..#..#',
    '#...##...#',
    '.#......#.',
    '..######..',
    '..........',
  ]),
];

/// 数织首页：推荐谜题、自建谜题与导入分享码。
class NonogramPage extends StatefulWidget {
  const NonogramPage({super.key});

  @override
  State<NonogramPage> createState() => _NonogramPageState();
}

class _NonogramPageState extends State<NonogramPage> {
  final NonogramStore _store = NonogramStore();
  List<NonogramPuzzle> _custom = const <NonogramPuzzle>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final puzzles = await _store.load();
    if (!mounted) return;
    setState(() {
      _custom = puzzles;
      _loading = false;
    });
  }

  Future<void> _create() async {
    await Navigator.of(context).push<void>(AppRoutes.nonogramEditor());
    if (mounted) await _reload();
  }

  Future<void> _edit(NonogramPuzzle puzzle) async {
    await Navigator.of(context).push<void>(
      AppRoutes.nonogramEditor(initial: puzzle),
    );
    if (mounted) await _reload();
  }

  Future<void> _import() async {
    final puzzle = await showNonogramImportDialog(
      context,
      onScan: () =>
          Navigator.of(context).push<String>(AppRoutes.qrScanner()),
    );
    if (puzzle == null || !mounted) return;
    await _store.save(puzzle);
    if (!mounted) return;
    await _reload();
    if (!mounted) return;
    final l10n = context.l10n;
    _notify(l10n.nonogramImportSuccess(nonogramTitleText(l10n, puzzle)));
  }

  void _play(NonogramPuzzle puzzle) {
    Navigator.of(context).push<void>(AppRoutes.nonogramPlay(puzzle));
  }

  void _share(NonogramPuzzle puzzle) {
    showNonogramShareDialog(context, puzzle);
  }

  Future<void> _delete(NonogramPuzzle puzzle) async {
    final l10n = context.l10n;
    final title = nonogramTitleText(l10n, puzzle);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.nonogramDeleteTitle),
        content: Text(l10n.nonogramDeleteBody(title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _store.remove(puzzle);
    if (!mounted) return;
    await _reload();
    if (!mounted) return;
    _notify(l10n.nonogramDeleted);
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _presetTitle(AppLocalizations l10n, _PresetPuzzle preset) {
    return switch (preset.id) {
      'heart' => l10n.nonogramPresetHeart,
      'arrow' => l10n.nonogramPresetArrow,
      _ => l10n.nonogramPresetSmiley,
    };
  }

  NonogramPuzzle _presetPuzzle(AppLocalizations l10n, _PresetPuzzle preset) {
    return NonogramPuzzle.fromLines(
      title: _presetTitle(l10n, preset),
      lines: preset.lines,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final presetPuzzles = <NonogramPuzzle>[
      for (final preset in _presets) _presetPuzzle(l10n, preset),
    ];

    return ToolPage(
      title: l10n.nonogramTitle,
      subtitle: l10n.nonogramSubtitle,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                SectionCard(
                  color: scheme.secondaryContainer,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.grid_on_rounded,
                            size: 22,
                            color: scheme.onSecondaryContainer,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l10n.nonogramHowToPlay,
                              style: textTheme.bodySmall?.copyWith(
                                height: 1.5,
                                color: scheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _create,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: Text(l10n.nonogramCreate),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: _import,
                            icon: const Icon(
                              Icons.download_rounded,
                              size: 18,
                            ),
                            label: Text(l10n.nonogramImport),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _sectionTitle(context, l10n.nonogramPresets),
                SectionCard(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    children: [
                      for (var i = 0; i < presetPuzzles.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 1, indent: 16, endIndent: 16),
                        _PuzzleTile(
                          puzzle: presetPuzzles[i],
                          onTap: () => _play(presetPuzzles[i]),
                          trailing: Icon(
                            Icons.play_circle_fill_rounded,
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                _sectionTitle(context, l10n.nonogramMyPuzzles),
                if (_custom.isEmpty)
                  SectionCard(
                    child: Column(
                      children: [
                        Icon(
                          Icons.draw_outlined,
                          size: 32,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          l10n.nonogramEmptyCustom,
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall?.copyWith(
                            height: 1.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  SectionCard(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      children: [
                        for (var i = 0; i < _custom.length; i++) ...[
                          if (i > 0)
                            const Divider(
                              height: 1,
                              indent: 16,
                              endIndent: 16,
                            ),
                          _PuzzleTile(
                            puzzle: _custom[i],
                            onTap: () => _play(_custom[i]),
                            trailing: PopupMenuButton<String>(
                              tooltip: l10n.commonMore,
                              onSelected: (value) {
                                switch (value) {
                                  case 'edit':
                                    _edit(_custom[i]);
                                    break;
                                  case 'share':
                                    _share(_custom[i]);
                                    break;
                                  case 'delete':
                                    _delete(_custom[i]);
                                    break;
                                }
                              },
                              itemBuilder: (menuContext) => [
                                PopupMenuItem<String>(
                                  value: 'edit',
                                  child: Text(l10n.nonogramEdit),
                                ),
                                PopupMenuItem<String>(
                                  value: 'share',
                                  child: Text(l10n.commonShare),
                                ),
                                PopupMenuItem<String>(
                                  value: 'delete',
                                  child: Text(l10n.commonDelete),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
      child: Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _PuzzleTile extends StatelessWidget {
  const _PuzzleTile({
    required this.puzzle,
    required this.onTap,
    this.trailing,
  });

  final NonogramPuzzle puzzle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            NonogramPreview(puzzle: puzzle, size: 52),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    nonogramTitleText(l10n, puzzle),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${puzzle.rows} × ${puzzle.columns}',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) ?trailing,
          ],
        ),
      ),
    );
  }
}
