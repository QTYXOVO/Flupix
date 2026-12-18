import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 记录级别，查看页按此筛选分类。
enum ErrorLogLevel {
  /// 未捕获异常与崩溃级错误。
  error,

  /// 业务代码已捕获并处理的异常。
  warning,

  /// print / debugPrint 输出等运行日志。
  info,
}

/// 错误来源，用于在查看页标注异常类型。
enum ErrorLogSource { framework, async, platform, handled, log }

/// 一条被捕获的错误或日志记录。
class ErrorLogEntry {
  const ErrorLogEntry({
    required this.time,
    required this.level,
    required this.source,
    required this.message,
    this.stack,
  });

  final DateTime time;
  final ErrorLogLevel level;
  final ErrorLogSource source;
  final String message;
  final String? stack;

  Map<String, Object?> toJson() => {
    'time': time.toIso8601String(),
    'level': level.name,
    'source': source.name,
    'message': message,
    if (stack != null) 'stack': stack,
  };

  /// 解析持久化的记录；数据损坏时返回 null 而不是抛错。
  static ErrorLogEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final time = DateTime.tryParse('${raw['time']}');
    final message = raw['message'];
    if (time == null || message is! String) return null;
    final level = ErrorLogLevel.values.firstWhere(
      (value) => value.name == raw['level'],
      orElse: () => ErrorLogLevel.error,
    );
    final source = ErrorLogSource.values.firstWhere(
      (value) => value.name == raw['source'],
      orElse: () => ErrorLogSource.framework,
    );
    final stack = raw['stack'];
    return ErrorLogEntry(
      time: time,
      level: level,
      source: source,
      message: message,
      stack: stack is String && stack.isNotEmpty ? stack : null,
    );
  }
}

/// 应用运行期间捕获的错误与日志，供设置页的开发者选项查看。
class ErrorLog extends ChangeNotifier {
  ErrorLog._();

  static final ErrorLog instance = ErrorLog._();

  /// 内存与磁盘中最多保留的记录条数。
  static const int maxEntries = 300;

  /// 日志类记录单独占用的名额，避免运行日志挤掉错误记录。
  static const int maxLogEntries = 80;

  /// 警告类记录单独占用的名额。
  static const int maxWarningEntries = 120;

  static const String _storageKey = 'error_log_entries';
  static const int _maxMessageLength = 4000;
  static const int _maxLogLength = 2000;
  static const int _maxStackLength = 16000;

  /// 同一内容在该时间窗内只记录一次，避免循环或重复提示刷屏。
  static const Duration _dedupeWindow = Duration(seconds: 1);

  /// 日志类记录的最小写盘间隔。
  static const Duration _logPersistInterval = Duration(seconds: 5);

  /// 写盘合并窗口：窗口内的多条记录只序列化一次。
  static const Duration _persistDebounce = Duration(milliseconds: 400);

  final List<ErrorLogEntry> _entries = <ErrorLogEntry>[];
  bool _installed = false;
  bool _suppressPrintCapture = false;
  bool _persistPending = false;
  Timer? _persistTimer;
  DateTime _lastLogPersist = DateTime.fromMillisecondsSinceEpoch(0);

  /// 按时间倒序排列（最新的在最前）。
  List<ErrorLogEntry> get entries => List.unmodifiable(_entries);

  bool get isEmpty => _entries.isEmpty;

  List<ErrorLogEntry> entriesOf(ErrorLogLevel? level) => level == null
      ? entries
      : List<ErrorLogEntry>.unmodifiable(
          _entries.where((entry) => entry.level == level),
        );

  int countOf(ErrorLogLevel? level) =>
      level == null ? _entries.length : entriesOf(level).length;

  /// 安装全局错误捕获钩子并载入历史记录；重复调用只生效一次。
  Future<void> install() async {
    if (_installed) return;
    _installed = true;
    FlutterError.onError = (details) {
      record(
        ErrorLogSource.framework,
        details.exceptionAsString(),
        stack: details.stack?.toString(),
      );
      // presentError 会通过 debugPrint 打印同样的内容，避免重复记录成日志。
      _suppressPrintCapture = true;
      try {
        FlutterError.presentError(details);
      } finally {
        _suppressPrintCapture = false;
      }
    };
    WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
      record(ErrorLogSource.platform, '$error', stack: stack.toString());
      // 保留默认行为，让未捕获的异步异常仍按原方式上报。
      return false;
    };
    await _load();
  }

  /// 记录被业务代码捕获并处理掉的异常（会在查看页显示为「警告」）。
  void reportHandled(Object error, [StackTrace? stack]) {
    record(
      ErrorLogSource.handled,
      '$error',
      level: ErrorLogLevel.warning,
      stack: stack?.toString(),
    );
  }

  /// 记录 print / debugPrint 输出（会在查看页显示为「日志」）。
  void recordPrint(String line) {
    if (_suppressPrintCapture) return;
    final text = line.trim();
    if (text.isEmpty) return;
    record(
      ErrorLogSource.log,
      _clip(text, _maxLogLength),
      level: ErrorLogLevel.info,
    );
  }

  void record(
    ErrorLogSource source,
    String message, {
    ErrorLogLevel level = ErrorLogLevel.error,
    String? stack,
  }) {
    final now = DateTime.now();
    final text = message.trim();
    final clipped = _clip(
      text.isEmpty ? 'Unknown error' : text,
      _maxMessageLength,
    );
    if (_isDuplicate(level, source, clipped, now)) return;
    _entries.insert(
      0,
      ErrorLogEntry(
        time: now,
        level: level,
        source: source,
        message: clipped,
        stack: stack == null || stack.trim().isEmpty
            ? null
            : _clip(stack, _maxStackLength),
      ),
    );
    _trim();
    notifyListeners();
    // 错误、警告与日志都合并写盘；日志类记录可能非常频繁，再额外限制其写盘间隔。
    if (level == ErrorLogLevel.info) {
      final last = _lastLogPersist;
      if (now.difference(last) < _logPersistInterval) return;
      _lastLogPersist = now;
    }
    _schedulePersist();
  }

  Future<void> clear() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    _persistPending = false;
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(_storageKey);
    } catch (_) {
      // 清除失败时保留内存中的空状态，避免影响页面交互。
    }
  }

  /// 立即把内存中的记录写入磁盘，供测试或需要同步落盘的场景使用。
  Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    _persistPending = false;
    await _persist();
  }

  /// 合并短时间内的多次写盘请求，避免每条记录都整表序列化一次。
  void _schedulePersist() {
    _persistPending = true;
    if (_persistTimer?.isActive ?? false) return;
    _persistTimer = Timer(_persistDebounce, () {
      _persistTimer = null;
      if (!_persistPending) return;
      _persistPending = false;
      _persist();
    });
  }

  /// 按级别裁剪：日志与警告各自限量；总数超限时依次丢弃最旧的日志、警告，最后才动错误记录。
  void _trim() {
    _trimLevel(ErrorLogLevel.info, maxLogEntries);
    _trimLevel(ErrorLogLevel.warning, maxWarningEntries);
    _trimOverflow(ErrorLogLevel.info);
    _trimOverflow(ErrorLogLevel.warning);
    _trimOverflow(ErrorLogLevel.error);
  }

  /// 保留最新的 [limit] 条该级别记录（列表按时间倒序排列）。
  void _trimLevel(ErrorLogLevel level, int limit) {
    var seen = 0;
    for (var i = 0; i < _entries.length;) {
      if (_entries[i].level != level) {
        i++;
        continue;
      }
      seen++;
      if (seen <= limit) {
        i++;
        continue;
      }
      _entries.removeAt(i);
    }
  }

  /// 总数超限时从尾部（最旧）开始丢弃该级别的记录。
  void _trimOverflow(ErrorLogLevel level) {
    for (var i = _entries.length - 1; i >= 0; i--) {
      if (_entries.length <= maxEntries) return;
      if (_entries[i].level != level) continue;
      _entries.removeAt(i);
    }
  }

  bool _isDuplicate(
    ErrorLogLevel level,
    ErrorLogSource source,
    String message,
    DateTime now,
  ) {
    if (_entries.isEmpty) return false;
    final latest = _entries.first;
    return latest.level == level &&
        latest.source == source &&
        latest.message == message &&
        now.difference(latest.time) < _dedupeWindow;
  }

  Future<void> _load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      _entries
        ..clear()
        ..addAll(
          decoded
              .map(ErrorLogEntry.tryParse)
              .whereType<ErrorLogEntry>()
              .take(maxEntries),
        );
      _trim();
      notifyListeners();
    } catch (_) {
      // 历史记录损坏时直接忽略，避免启动阶段因日志读取再次抛错。
    }
  }

  Future<void> _persist() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        _storageKey,
        jsonEncode([for (final entry in _entries) entry.toJson()]),
      );
    } catch (_) {
      // 写入失败时仅丢失磁盘副本，内存中的记录仍然可用。
    }
  }

  static String _clip(String value, int limit) =>
      value.length <= limit ? value : '${value.substring(0, limit)}…';
}
