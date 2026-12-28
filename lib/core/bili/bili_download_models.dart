// B 站下载服务使用的模型、进度、取消令牌与文件名工具。

import 'dart:io';

import 'bili_exceptions.dart';

/// 下载流程阶段。
enum BiliDownloadStage {
  downloadingVideo,
  downloadingAudio,
  merging,
  saving,
  completed,
  cancelled,
}

/// 下载进度快照。
///
/// [fraction] 为当前阶段进度（0..1），[overallFraction] 按阶段加权：
/// 视频 0-45%、音频 45-90%、合并 90-100%。
class BiliDownloadProgress {
  BiliDownloadProgress({
    required this.stage,
    this.receivedBytes = 0,
    this.totalBytes,
    double? fraction,
  }) : fraction = _resolveFraction(fraction, receivedBytes, totalBytes),
       overallFraction = _resolveOverall(
         stage,
         _resolveFraction(fraction, receivedBytes, totalBytes),
       );

  final BiliDownloadStage stage;
  final int receivedBytes;
  final int? totalBytes;

  /// 当前阶段进度，范围 0..1；总大小未知时为 0。
  final double fraction;

  /// 整体进度，范围 0..1。
  final double overallFraction;

  bool get hasKnownTotal => totalBytes != null && totalBytes! > 0;
}

double _resolveFraction(double? explicit, int receivedBytes, int? totalBytes) {
  double value;
  if (explicit != null) {
    value = explicit;
  } else if (totalBytes == null || totalBytes <= 0 || receivedBytes <= 0) {
    value = 0;
  } else {
    value = receivedBytes / totalBytes;
  }
  if (value.isNaN || value.isInfinite) return 0;
  if (value <= 0) return 0;
  if (value >= 1) return 1;
  return value;
}

double _resolveOverall(BiliDownloadStage stage, double fraction) {
  switch (stage) {
    case BiliDownloadStage.downloadingVideo:
      return 0.45 * fraction;
    case BiliDownloadStage.downloadingAudio:
      return 0.45 + 0.45 * fraction;
    case BiliDownloadStage.merging:
      return 0.90 + 0.10 * fraction;
    case BiliDownloadStage.saving:
    case BiliDownloadStage.completed:
      return 1.0;
    case BiliDownloadStage.cancelled:
      return fraction;
  }
}

/// 下载取消令牌：取消时通知等待中的下载、退避与 FFmpeg 任务。
class BiliCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  /// 取消任务并通知所有监听器；重复调用无效果。
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      try {
        listener();
      } catch (_) {
        // 单个监听器异常不影响其他取消回调。
      }
    }
  }

  /// 已取消时抛出 [BiliException]（cancelled）。
  void throwIfCancelled() {
    if (_cancelled) {
      throw BiliException(BiliErrorType.cancelled);
    }
  }

  /// 注册取消回调；令牌已取消时立即调用。
  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

/// 保存成功后的文件信息。
class BiliSavedFile {
  const BiliSavedFile({required this.location, required this.displayName});

  /// 平台保存位置：桌面端为完整路径，Android 为媒体库 uri 或应用目录路径。
  final String location;

  /// 实际保存的文件名。
  final String displayName;
}

const String _defaultBiliFileStem = 'bilibili_video';

final RegExp _biliIllegalFileNameChars = RegExp(
  r'[\\/:*?"<>|\x00-\x1F\x7F]+',
);
final RegExp _biliWhitespaceChars = RegExp(r'\s+');
final RegExp _biliEdgeDotsAndSpaces = RegExp(r'^[. ]+|[. ]+$');

/// 清洗单个文件名片段：替换非法字符与控制字符、合并空白、去首尾点和空格。
String sanitizeBiliFileNamePart(String raw) {
  var value = raw
      .replaceAll(_biliIllegalFileNameChars, '_')
      .replaceAll(_biliWhitespaceChars, ' ');
  value = value.replaceAll(_biliEdgeDotsAndSpaces, '');
  return value.trim();
}

String _truncateBiliStem(String value, int maxLength) {
  if (value.length <= maxLength) return value;
  var end = maxLength;
  if (end > 0 && end < value.length) {
    final code = value.codeUnitAt(end - 1);
    // 不截断代理对，避免产生非法 UTF-16 字符。
    if (code >= 0xD800 && code <= 0xDBFF) end -= 1;
  }
  return value.substring(0, end);
}

/// 生成安全的 B 站下载文件名（固定 `.mp4` 后缀）。
///
/// [maxLength] 为完整文件名（含扩展名）的最大长度；多 P 视频在 [partTitle]
/// 非空且与标题不同的时候拼接为 `标题_分P`。
String buildBiliFileName({
  required String title,
  String? partTitle,
  bool multiPage = false,
  int maxLength = 80,
}) {
  final cleanTitle = sanitizeBiliFileNamePart(title);
  final cleanPart = sanitizeBiliFileNamePart(partTitle ?? '');
  var stem = cleanTitle.isEmpty ? _defaultBiliFileStem : cleanTitle;
  if (multiPage && cleanPart.isNotEmpty && cleanPart != cleanTitle) {
    stem = '${stem}_$cleanPart';
  }
  stem = stem.replaceAll(_biliEdgeDotsAndSpaces, '');
  if (stem.isEmpty) stem = _defaultBiliFileStem;

  const extension = '.mp4';
  final limit = maxLength - extension.length;
  if (limit <= 0) return extension;
  if (stem.length > limit) {
    stem = stem.substring(0, limit).replaceAll(_biliEdgeDotsAndSpaces, '');
    if (stem.isEmpty) stem = _defaultBiliFileStem;
    stem = _truncateBiliStem(stem, limit)
        .replaceAll(_biliEdgeDotsAndSpaces, '');
    if (stem.isEmpty) stem = _defaultBiliFileStem;
  }
  return '$stem$extension';
}

/// 在扩展名前追加重名序号：`视频.mp4` + 1 → `视频_1.mp4`。
String appendDuplicateSuffix(String fileName, int index) {
  if (index <= 0) return fileName;
  final dot = fileName.lastIndexOf('.');
  if (dot <= 0 || dot == fileName.length - 1) {
    return '${fileName}_$index';
  }
  final stem = fileName.substring(0, dot);
  final extension = fileName.substring(dot);
  return '${stem}_$index$extension';
}

/// 拼接目录与文件名，避免重复分隔符；沿用目录已有的分隔符风格。
String joinBiliPath(String directoryPath, String fileName) {
  if (directoryPath.isEmpty) return fileName;
  final last = directoryPath[directoryPath.length - 1];
  if (last == '/' || last == '\\') return '$directoryPath$fileName';
  final separator =
      directoryPath.contains('/') && !directoryPath.contains('\\')
      ? '/'
      : Platform.pathSeparator;
  return '$directoryPath$separator$fileName';
}

/// 在 [directoryPath] 中为 [fileName] 生成不冲突的路径，重名依次追加 `_1`、`_2`。
///
/// [exists] 可注入自定义存在性判断，默认检查本地文件系统。
String uniqueBiliFilePath(
  String directoryPath,
  String fileName, {
  bool Function(String path)? exists,
}) {
  final check = exists ?? (path) => File(path).existsSync();
  var candidate = joinBiliPath(directoryPath, fileName);
  if (!check(candidate)) return candidate;
  var suffix = 1;
  while (true) {
    candidate = joinBiliPath(
      directoryPath,
      appendDuplicateSuffix(fileName, suffix),
    );
    if (!check(candidate)) return candidate;
    suffix += 1;
  }
}
