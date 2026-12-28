// 全局下载中心：汇总各工具（B 站 / X / E-Hentai）的下载任务，统一进度、位置、
// 来源工具与后台下载生命周期，并持久化任务记录。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/l10n.dart';
import 'eh/eh_download.dart';
import 'error_log.dart';

/// 统一下载任务状态。
enum DownloadTaskStatus {
  queued,
  downloading,
  paused,
  completed,
  failed,
  cancelled,
}

/// 下载来源工具标识。
enum DownloadTool { bili, xdl, eh, other }

DownloadTool downloadToolFromId(String id) {
  return DownloadTool.values.firstWhere(
    (tool) => tool.name == id,
    orElse: () => DownloadTool.other,
  );
}

/// 单个下载任务：字段可变，由下载中心在后台更新。
class DownloadTask {
  DownloadTask({
    required this.id,
    required this.toolId,
    required this.title,
    this.subtitle,
    this.location,
    this.status = DownloadTaskStatus.queued,
    this.progress = 0,
    this.receivedBytes,
    this.totalBytes,
    this.message,
    this.error,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  final String id;

  /// 来源工具：`DownloadTool.name`。
  final String toolId;

  String title;
  String? subtitle;

  /// 最终保存位置（桌面端为完整路径，Android 为媒体库 uri 或应用目录）。
  String? location;

  DownloadTaskStatus status;
  double progress;
  int? receivedBytes;
  int? totalBytes;

  /// 当前阶段或附加说明（本地化文案）。
  String? message;

  String? error;
  DateTime createdAt;
  DateTime updatedAt;

  /// 取消回调，由后台 runner 注入；不参与持久化。
  void Function()? onCancel;

  DownloadTool get tool => downloadToolFromId(toolId);

  bool get isActive =>
      status == DownloadTaskStatus.queued ||
      status == DownloadTaskStatus.downloading;

  Map<String, Object?> toJson() => {
    'id': id,
    'tool': toolId,
    'title': title,
    if (subtitle != null) 'subtitle': subtitle,
    if (location != null) 'location': location,
    'status': status.name,
    'progress': progress,
    if (receivedBytes != null) 'received': receivedBytes,
    if (totalBytes != null) 'total': totalBytes,
    if (message != null) 'message': message,
    if (error != null) 'error': error,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static DownloadTask? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final tool = raw['tool'];
    final title = raw['title'];
    if (id is! String || tool is! String || title is! String) return null;

    var status = DownloadTaskStatus.values.firstWhere(
      (value) => value.name == raw['status'],
      orElse: () => DownloadTaskStatus.failed,
    );
    // 上次进程退出时可能仍停留在进行中，统一恢复为已取消（下载已中断）。
    if (status == DownloadTaskStatus.downloading ||
        status == DownloadTaskStatus.queued) {
      status = DownloadTaskStatus.cancelled;
    }

    return DownloadTask(
      id: id,
      toolId: tool,
      title: title,
      subtitle: raw['subtitle']?.toString(),
      location: raw['location']?.toString(),
      status: status,
      progress: (raw['progress'] is num ? (raw['progress'] as num) : 0)
          .toDouble()
          .clamp(0.0, 1.0),
      receivedBytes: raw['received'] is int ? raw['received'] as int : null,
      totalBytes: raw['total'] is int ? raw['total'] as int : null,
      message: raw['message']?.toString(),
      error: raw['error']?.toString(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        raw['createdAt'] is int ? raw['createdAt'] as int : 0,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        raw['updatedAt'] is int ? raw['updatedAt'] as int : 0,
      ),
    );
  }
}

/// 下载中心根目录提供器，测试可注入。
typedef DownloadCenterRootProvider = Future<Directory> Function();

Future<Directory> _defaultRoot() async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory(
    '${support.path}${Platform.pathSeparator}downloads',
  );
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// 全局下载中心单例：统一持有 B 站 / X 任务，并桥接 E-Hentai 的下载管理。
class DownloadCenter extends ChangeNotifier {
  DownloadCenter._({DownloadCenterRootProvider? rootProvider})
    : _rootProvider = rootProvider ?? _defaultRoot;

  factory DownloadCenter.create({DownloadCenterRootProvider? rootProvider}) {
    return DownloadCenter._(rootProvider: rootProvider);
  }

  static final DownloadCenter instance = DownloadCenter._();

  static const String _indexName = 'index.json';
  static int _taskSequence = 0;

  final DownloadCenterRootProvider _rootProvider;

  final List<DownloadTask> _tasks = [];
  Directory? _root;
  bool _loaded = false;
  Future<void>? _loadFuture;
  Future<void> _persistFuture = Future<void>.value();

  EhDownloadManager? _ehManager;
  List<DownloadTask> _ehSnapshot = const [];
  String? _ehBase;

  bool get loaded => _loaded;

  /// 自身持有的任务（B 站 / X），不含 EH 桥接条目。
  List<DownloadTask> get ownTasks => List<DownloadTask>.unmodifiable(_tasks);

  /// 全部任务：自身任务 + EH 桥接条目。
  List<DownloadTask> get tasks {
    final eh = _ehManager != null ? _mapEh(_ehManager!.downloads) : _ehSnapshot;
    return List<DownloadTask>.unmodifiable([..._tasks, ...eh]);
  }

  DownloadTask? find(String id) {
    for (final task in _tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  Future<void> load() {
    if (_loaded) return Future<void>.value();
    final existing = _loadFuture;
    if (existing != null) return existing;
    final future = _load();
    _loadFuture = future;
    return future;
  }

  Future<void> _load() async {
    try {
      final root = await _rootProvider();
      _root = root;
      final file = File(
        '${root.path}${Platform.pathSeparator}$_indexName',
      );
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          final loaded = <DownloadTask>[];
          for (final entry in decoded) {
            final task = DownloadTask.fromJson(entry);
            if (task != null) loaded.add(task);
          }
          _tasks
            ..clear()
            ..addAll(loaded);
        }
      }
      await _refreshEhSnapshot();
      _loaded = true;
      notifyListeners();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      _loaded = true;
      notifyListeners();
    }
  }

  /// 新增任务并立即入库展示。
  DownloadTask add({
    required String toolId,
    required String title,
    String? subtitle,
  }) {
    final task = DownloadTask(
      id: '${toolId}_${DateTime.now().microsecondsSinceEpoch}_${_taskSequence++}',
      toolId: toolId,
      title: title,
      subtitle: subtitle,
    );
    _tasks.insert(0, task);
    unawaited(_persist());
    notifyListeners();
    return task;
  }

  void update(
    String id, {
    double? progress,
    int? receivedBytes,
    int? totalBytes,
    String? message,
  }) {
    final task = find(id);
    if (task == null) return;
    if (progress != null) task.progress = progress.clamp(0.0, 1.0);
    if (receivedBytes != null) task.receivedBytes = receivedBytes;
    if (totalBytes != null) task.totalBytes = totalBytes;
    if (message != null) task.message = message;
    task.updatedAt = DateTime.now();
    notifyListeners();
  }

  void complete(String id, {required String location, String? title}) {
    final task = find(id);
    if (task == null) return;
    task.status = DownloadTaskStatus.completed;
    task.progress = 1;
    task.location = location;
    if (title != null && title.isNotEmpty) task.title = title;
    task.error = null;
    task.onCancel = null;
    task.updatedAt = DateTime.now();
    unawaited(_persist());
    notifyListeners();
  }

  void fail(String id, String error) {
    final task = find(id);
    if (task == null) return;
    task.status = DownloadTaskStatus.failed;
    task.error = error;
    task.onCancel = null;
    task.updatedAt = DateTime.now();
    unawaited(_persist());
    notifyListeners();
  }

  void markCancelled(String id) {
    final task = find(id);
    if (task == null) return;
    task.status = DownloadTaskStatus.cancelled;
    task.onCancel = null;
    task.updatedAt = DateTime.now();
    unawaited(_persist());
    notifyListeners();
  }

  /// 取消任务：触发后台取消回调并标记为已取消。
  void cancel(String id) {
    final task = find(id);
    if (task == null) return;
    task.onCancel?.call();
    markCancelled(id);
  }

  /// 移除一条任务记录（含已持久化条目）。
  void remove(String id) {
    final before = _tasks.length;
    _tasks.removeWhere((task) => task.id == id);
    if (_tasks.length != before) {
      unawaited(_persist());
      notifyListeners();
    }
  }

  void clearCompleted() {
    final before = _tasks.length;
    _tasks.removeWhere(
      (task) =>
          task.status == DownloadTaskStatus.completed ||
          task.status == DownloadTaskStatus.cancelled ||
          task.status == DownloadTaskStatus.failed,
    );
    if (_tasks.length != before) {
      unawaited(_persist());
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // E-Hentai 桥接
  // ---------------------------------------------------------------------------

  /// 注册 / 解除 E-Hentai 下载管理器，让 EH 下载实时出现在整合页。
  void attachEhManager(EhDownloadManager? manager) {
    if (identical(_ehManager, manager)) return;
    _ehManager?.removeListener(_onEhChanged);
    _ehManager = manager;
    _ehManager?.addListener(_onEhChanged);
    notifyListeners();
  }

  void _onEhChanged() {
    notifyListeners();
  }

  Future<void> _refreshEhSnapshot() async {
    try {
      final root = await EhDownloadStore.rootDir();
      _ehBase = root.path;
      _ehSnapshot = _mapEh(await EhDownloadStore.load(root));
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      _ehSnapshot = const [];
    }
  }

  List<DownloadTask> _mapEh(List<EhDownload> downloads) {
    return [
      for (final download in downloads)
        _ehToTask(download),
    ];
  }

  DownloadTask _ehToTask(EhDownload download) {
    final status = switch (download.status) {
      EhDownloadStatus.queued => DownloadTaskStatus.queued,
      EhDownloadStatus.downloading => DownloadTaskStatus.downloading,
      EhDownloadStatus.paused => DownloadTaskStatus.paused,
      EhDownloadStatus.completed => DownloadTaskStatus.completed,
      EhDownloadStatus.failed => DownloadTaskStatus.failed,
    };
    final task = DownloadTask(
      id: 'eh-${download.gid}',
      toolId: DownloadTool.eh.name,
      title: download.item.title,
      status: status,
      progress: download.progress,
      updatedAt: download.updatedAt,
    );
    task.message = _ehMessage(download);
    task.error = download.error;
    // 位置指向图库目录；能拿到支持目录时给出完整路径。
    final base = _ehBase;
    task.location = base == null
        ? 'eh_downloads/${download.gid}'
        : '$base${Platform.pathSeparator}${download.gid}';
    return task;
  }

  String _ehMessage(EhDownload download) {
    final l10n = AppL10n.current;
    final done = download.done.length;
    return l10n.ehDownloadPagesProgress(done, download.totalPages);
  }

  Future<void> _persist() {
    final root = _root;
    if (root == null) return Future<void>.value();
    final snapshot = [for (final task in _tasks) task.toJson()];
    _persistFuture = _persistFuture.then((_) async {
      final file = File('${root.path}${Platform.pathSeparator}$_indexName');
      await file.writeAsString(jsonEncode(snapshot), flush: true);
    }).catchError((Object _) {});
    return _persistFuture;
  }
}
