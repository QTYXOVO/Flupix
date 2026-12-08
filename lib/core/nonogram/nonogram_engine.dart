import 'dart:convert';
import 'dart:typed_data';

/// 数织棋盘上的一个格子坐标。
class NonogramCell {
  const NonogramCell(this.row, this.column);

  final int row;
  final int column;

  @override
  bool operator ==(Object other) =>
      other is NonogramCell && other.row == row && other.column == column;

  @override
  int get hashCode => Object.hash(row, column);

  @override
  String toString() => 'NonogramCell($row, $column)';
}

/// 数织（Nonogram）谜题与分享码编解码。
///
/// 谜题只保存最终图案（solution），行列提示均由图案实时推导，
/// 因此分享码不需要额外携带线索，解码后也不会出现线索与图案不一致的问题。
class NonogramPuzzle {
  NonogramPuzzle._({
    required this.title,
    required this.rows,
    required this.columns,
    required List<bool> cells,
  }) : _cells = List<bool>.unmodifiable(cells);

  /// 用字符画创建谜题：`#`、`1`、`X` 视为填涂，其余字符为空。
  ///
  /// 各行长度不一致时，短行右侧自动补空。
  factory NonogramPuzzle.fromLines({
    String title = '',
    required List<String> lines,
  }) {
    if (lines.isEmpty) {
      throw ArgumentError.value(lines, 'lines', '至少需要一行图案');
    }
    var columns = 0;
    for (final line in lines) {
      if (line.length > columns) columns = line.length;
    }
    if (columns == 0) {
      throw ArgumentError.value(lines, 'lines', '图案不能全部为空行');
    }
    final cells = <bool>[];
    for (final line in lines) {
      for (var column = 0; column < columns; column++) {
        if (column >= line.length) {
          cells.add(false);
        } else {
          final char = line[column];
          cells.add(char == '#' || char == '1' || char == 'X');
        }
      }
    }
    return NonogramPuzzle.fromCells(
      title: title,
      rows: lines.length,
      columns: columns,
      cells: cells,
    );
  }

  factory NonogramPuzzle.fromCells({
    required String title,
    required int rows,
    required int columns,
    required List<bool> cells,
  }) {
    if (rows < 1 || rows > maxSide) {
      throw ArgumentError.value(rows, 'rows', '行数需在 1 到 $maxSide 之间');
    }
    if (columns < 1 || columns > maxSide) {
      throw ArgumentError.value(columns, 'columns', '列数需在 1 到 $maxSide 之间');
    }
    if (cells.length != rows * columns) {
      throw ArgumentError.value(cells, 'cells', '格子数量与行列数不匹配');
    }
    final trimmed = title.trim();
    if (trimmed.length > maxTitleLength) {
      throw ArgumentError.value(title, 'title', '标题过长');
    }
    return NonogramPuzzle._(
      title: trimmed,
      rows: rows,
      columns: columns,
      cells: cells,
    );
  }

  /// 单个方向的最大边长，避免分享码异常导致绘制压力过大。
  static const int maxSide = 30;

  /// 标题最大长度，保证分享码里不会塞入过多文本。
  static const int maxTitleLength = 60;

  /// 分享码前缀，便于用户识别和未来升级格式。
  static const String codePrefix = 'FLPXNO1.';

  final String title;
  final int rows;
  final int columns;

  final List<bool> _cells;

  /// 行优先的图案数据，`true` 表示该格需要涂色。
  List<bool> get cells => _cells;

  int get cellCount => _cells.length;

  int get filledCount {
    var count = 0;
    for (final filled in _cells) {
      if (filled) count++;
    }
    return count;
  }

  bool get isEmpty => filledCount == 0;

  bool at(int row, int column) => _cells[row * columns + column];

  List<int> rowClue(int row) {
    return _lineClue(_cells.sublist(row * columns, (row + 1) * columns));
  }

  List<int> columnClue(int column) {
    final line = <bool>[];
    for (var row = 0; row < rows; row++) {
      line.add(_cells[row * columns + column]);
    }
    return _lineClue(line);
  }

  List<List<int>> get rowClues =>
      List<List<int>>.generate(rows, rowClue, growable: false);

  List<List<int>> get columnClues =>
      List<List<int>>.generate(columns, columnClue, growable: false);

  /// 判断玩家当前填涂是否构成一个合法答案。
  ///
  /// 胜负只取决于是否满足全部行列线索，并不与保存的参考答案逐格比对，
  /// 因此当谜题存在多解时，任意一种合法解都算完成。
  /// 未涂格或标记格都视为「未填涂」，因此允许玩家先做排除标记。
  bool solves(List<bool> filledCells) {
    if (filledCells.length != cellCount) return false;
    for (var row = 0; row < rows; row++) {
      final line = filledCells.sublist(row * columns, (row + 1) * columns);
      if (!nonogramLineSatisfied(rowClue(row), line)) return false;
    }
    for (var column = 0; column < columns; column++) {
      final line = <bool>[
        for (var row = 0; row < rows; row++) filledCells[row * columns + column],
      ];
      if (!nonogramLineSatisfied(columnClue(column), line)) return false;
    }
    return true;
  }

  /// 分享码即谜题的唯一标识，内容相同则视为同一谜题。
  String get code => encode();

  String encode() {
    final bytes = Uint8List((_cells.length + 7) >> 3);
    for (var i = 0; i < _cells.length; i++) {
      if (_cells[i]) bytes[i >> 3] |= 1 << (i & 7);
    }
    final payload = jsonEncode(<String, Object>{
      'v': 1,
      't': title,
      'r': rows,
      'c': columns,
      'd': _stripPadding(base64Url.encode(bytes)),
    });
    return '$codePrefix${_stripPadding(base64Url.encode(utf8.encode(payload)))}';
  }

  /// 解码分享码，格式不合法时返回 null，便于界面直接提示。
  static NonogramPuzzle? tryDecode(String input) {
    try {
      return decode(input);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  /// 解码分享码，失败时抛出 [FormatException]。
  static NonogramPuzzle decode(String input) {
    final code = input.trim();
    if (!code.startsWith(codePrefix)) {
      throw const FormatException('分享码前缀无效');
    }
    final encoded = code.substring(codePrefix.length).trim();
    if (encoded.isEmpty) {
      throw const FormatException('分享码内容为空');
    }

    final jsonText = utf8.decode(base64Url.decode(_withPadding(encoded)));
    final data = jsonDecode(jsonText);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('分享码结构无效');
    }
    if (data['v'] != 1) {
      throw const FormatException('分享码版本不支持');
    }
    final rows = data['r'];
    final columns = data['c'];
    final bits = data['d'];
    final rawTitle = data['t'];
    if (rows is! int || columns is! int || bits is! String) {
      throw const FormatException('分享码字段缺失');
    }
    if (rows < 1 || rows > maxSide || columns < 1 || columns > maxSide) {
      throw const FormatException('分享码尺寸超出范围');
    }

    final bytes = base64Url.decode(_withPadding(bits));
    if (bytes.length * 8 < rows * columns) {
      throw const FormatException('分享码图案数据不完整');
    }
    final cells = List<bool>.generate(
      rows * columns,
      (index) => (bytes[index >> 3] >> (index & 7)) & 1 == 1,
      growable: false,
    );
    return NonogramPuzzle.fromCells(
      title: rawTitle is String ? rawTitle : '',
      rows: rows,
      columns: columns,
      cells: cells,
    );
  }

  static List<int> _lineClue(List<bool> line) => nonogramLineClues(line);

  static String _stripPadding(String value) => value.replaceAll('=', '');

  static String _withPadding(String value) {
    final normalized = value.replaceAll(RegExp(r'\s'), '');
    final remainder = normalized.length % 4;
    return remainder == 0 ? normalized : normalized + '=' * (4 - remainder);
  }
}

/// 计算一行/列中连续涂色段的长度；空线返回 `[0]`。
List<int> nonogramLineClues(Iterable<bool> line) {
  final clues = <int>[];
  var run = 0;
  for (final filled in line) {
    if (filled) {
      run++;
    } else if (run > 0) {
      clues.add(run);
      run = 0;
    }
  }
  if (run > 0) clues.add(run);
  return clues.isEmpty ? const <int>[0] : List<int>.unmodifiable(clues);
}

/// 当前填涂是否已经满足该行/列的线索。
///
/// 只比较连续涂色段的长度，不校验涂色位置是否与答案一致，
/// 因此玩家即使把整行平移到别的列，只要段长匹配也会判定为满足。
bool nonogramLineSatisfied(Iterable<int> clues, Iterable<bool> filled) {
  final expected = clues.toList(growable: false);
  final actual = nonogramLineClues(filled);
  if (expected.length != actual.length) return false;
  for (var i = 0; i < expected.length; i++) {
    if (expected[i] != actual[i]) return false;
  }
  return true;
}
