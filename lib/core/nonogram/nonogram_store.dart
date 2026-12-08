import 'package:shared_preferences/shared_preferences.dart';

import 'nonogram_engine.dart';

/// 自建数织谜题的本地存储，直接以分享码列表保存。
class NonogramStore {
  static const String _storageKey = 'nonogram_custom_puzzles';

  Future<List<NonogramPuzzle>> load() async {
    final preferences = await SharedPreferences.getInstance();
    final codes = preferences.getStringList(_storageKey) ?? const <String>[];
    final puzzles = <NonogramPuzzle>[];
    final seen = <String>{};
    for (final code in codes) {
      final puzzle = NonogramPuzzle.tryDecode(code);
      if (puzzle == null) continue;
      if (seen.add(puzzle.code)) puzzles.add(puzzle);
    }
    return puzzles;
  }

  Future<void> save(NonogramPuzzle puzzle) async {
    final preferences = await SharedPreferences.getInstance();
    final codes = List<String>.of(
      preferences.getStringList(_storageKey) ?? const <String>[],
    );
    if (!codes.contains(puzzle.code)) {
      codes.add(puzzle.code);
      await preferences.setStringList(_storageKey, codes);
    }
  }

  Future<void> remove(NonogramPuzzle puzzle) async {
    final preferences = await SharedPreferences.getInstance();
    final codes = List<String>.of(
      preferences.getStringList(_storageKey) ?? const <String>[],
    );
    if (codes.remove(puzzle.code)) {
      await preferences.setStringList(_storageKey, codes);
    }
  }
}
