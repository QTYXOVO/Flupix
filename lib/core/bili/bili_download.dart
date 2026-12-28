// B 站音视频分流下载、进度回调、取消、重试、FFmpeg 合并与保存服务。

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../error_log.dart';
import 'bili_client.dart';
import 'bili_download_models.dart';
import 'bili_exceptions.dart';
import 'bili_merge.dart';
import 'bili_models.dart';
import 'bili_save.dart';

/// 临时目录提供器；默认返回系统临时目录下的 `bili` 根目录。
typedef BiliTempDirectoryProvider = Future<Directory> Function();

Future<Directory> defaultBiliTempDirectory() async {
  final base = await getTemporaryDirectory();
  return Directory('${base.path}${Platform.pathSeparator}bili');
}

/// B 站下载服务：分别下载视频流与音频流，使用 FFmpeg 合并后保存到平台目录。
class BiliDownloadService {
  BiliDownloadService(
    this.client, {
    BiliMerger? merger,
    BiliFileSaver? saver,
    BiliTempDirectoryProvider? tempDirectoryProvider,
    List<Duration>? retryDelays,
    this.chunkTimeout = const Duration(seconds: 30),
    this.maxFileNameLength = 80,
  }) : merger = merger ?? const BiliFfmpegMerger(),
       saver = saver ?? const PlatformBiliFileSaver(),
       _tempDirectoryProvider =
           tempDirectoryProvider ?? defaultBiliTempDirectory,
       retryDelays = List<Duration>.unmodifiable(
         retryDelays ?? defaultRetryDelays,
       );

  /// 可重试错误默认的退避间隔；长度即最多重试次数（3 次）。
  static const List<Duration> defaultRetryDelays = <Duration>[
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  final BiliClient client;
  final BiliMerger merger;
  final BiliFileSaver saver;
  final BiliTempDirectoryProvider _tempDirectoryProvider;

  /// 每次重试前的等待时长，最后一个元素对应最后一次重试。
  final List<Duration> retryDelays;

  /// 读取单个响应块的超时时间。
  final Duration chunkTimeout;
  final int maxFileNameLength;

  static int _taskSequence = 0;

  /// 下载所选音视频流，合并并保存为 MP4。
  ///
  /// 所有异常统一为 [BiliException]（可读中文 message）；临时目录在
  /// finally 中清理，无论成功、失败或取消。
  Future<BiliSavedFile> downloadVideo({
    required BiliVideoInfo video,
    required BiliPage page,
    required BiliStreamSelection selection,
    BiliCredential? credential,
    void Function(BiliDownloadProgress)? onProgress,
    BiliCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();

    final videoUrls = _candidateUrls(
      selection.video.url,
      selection.video.backupUrls,
    );
    final audioUrls = _candidateUrls(
      selection.audio.url,
      selection.audio.backupUrls,
    );
    if (videoUrls.isEmpty) {
      final error = BiliException(
        BiliErrorType.invalidResponse,
        message: '未找到可用的视频流地址',
      );
      ErrorLog.instance.reportHandled(error);
      throw error;
    }
    if (audioUrls.isEmpty) {
      final error = BiliException(
        BiliErrorType.invalidResponse,
        message: '未找到可用的音频流地址',
      );
      ErrorLog.instance.reportHandled(error);
      throw error;
    }

    final fileName = buildBiliFileName(
      title: video.title,
      partTitle: page.part,
      multiPage: video.pages.length > 1,
      maxLength: maxFileNameLength,
    );

    Directory? taskDirectory;
    try {
      final root = await _tempDirectoryProvider();
      taskDirectory = await _createTaskDirectory(root);
      final videoFile = File(
        joinBiliPath(taskDirectory.path, 'video.m4s'),
      );
      final audioFile = File(
        joinBiliPath(taskDirectory.path, 'audio.m4s'),
      );
      final mergedFile = File(
        joinBiliPath(taskDirectory.path, 'merged.mp4'),
      );

      onProgress?.call(
        BiliDownloadProgress(stage: BiliDownloadStage.downloadingVideo),
      );
      await _downloadStream(
        urls: videoUrls,
        target: videoFile,
        credential: credential,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          onProgress?.call(
            BiliDownloadProgress(
              stage: BiliDownloadStage.downloadingVideo,
              receivedBytes: received,
              totalBytes: total,
            ),
          );
        },
      );

      cancelToken?.throwIfCancelled();
      onProgress?.call(
        BiliDownloadProgress(stage: BiliDownloadStage.downloadingAudio),
      );
      await _downloadStream(
        urls: audioUrls,
        target: audioFile,
        credential: credential,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          onProgress?.call(
            BiliDownloadProgress(
              stage: BiliDownloadStage.downloadingAudio,
              receivedBytes: received,
              totalBytes: total,
            ),
          );
        },
      );

      cancelToken?.throwIfCancelled();
      onProgress?.call(
        BiliDownloadProgress(stage: BiliDownloadStage.merging),
      );
      try {
        await merger.merge(
          videoPath: videoFile.path,
          audioPath: audioFile.path,
          outputPath: mergedFile.path,
          cancelToken: cancelToken,
        );
      } on BiliException {
        rethrow;
      } catch (error, stack) {
        throw _wrapStageError(
          error,
          stack,
          BiliErrorType.ffmpeg,
          '音视频合并失败，请检查 FFmpeg 是否可用',
        );
      }

      cancelToken?.throwIfCancelled();
      onProgress?.call(
        BiliDownloadProgress(stage: BiliDownloadStage.saving),
      );
      final saved = await saver.save(
        source: mergedFile,
        fileName: fileName,
        cancelToken: cancelToken,
      );
      onProgress?.call(
        BiliDownloadProgress(
          stage: BiliDownloadStage.completed,
          fraction: 1,
        ),
      );
      return saved;
    } on BiliException catch (error, stack) {
      if (error.type != BiliErrorType.cancelled) {
        ErrorLog.instance.reportHandled(error, stack);
      }
      rethrow;
    } catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.api,
        message: '下载失败，请稍后重试',
        detail: redactBiliUrls('$error'),
      );
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    } finally {
      final directory = taskDirectory;
      if (directory != null) {
        await _cleanupDirectory(directory);
      }
    }
  }

  BiliException _wrapStageError(
    Object error,
    StackTrace stack,
    BiliErrorType type,
    String message,
  ) {
    final wrapped = BiliException(
      type,
      message: message,
      detail: redactBiliUrls('$error'),
    );
    ErrorLog.instance.reportHandled(wrapped, stack);
    return wrapped;
  }

  Future<Directory> _createTaskDirectory(Directory root) async {
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    final name =
        'task_${DateTime.now().microsecondsSinceEpoch}_${_taskSequence++}';
    final directory = Directory(joinBiliPath(root.path, name));
    await directory.create(recursive: true);
    return directory;
  }

  Future<void> _cleanupDirectory(Directory directory) async {
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } catch (error, stack) {
      // 临时文件清理失败不影响主流程结果。
      ErrorLog.instance.reportHandled(error, stack);
    }
  }

  /// 依次尝试主地址与备用地址；单个地址按 [retryDelays] 重试。
  Future<void> _downloadStream({
    required List<String> urls,
    required File target,
    required BiliCredential? credential,
    required BiliCancelToken? cancelToken,
    required void Function(int received, int? total) onProgress,
  }) async {
    BiliException? lastError;
    for (final url in urls) {
      cancelToken?.throwIfCancelled();
      try {
        await _downloadUrlWithRetry(
          url: url,
          target: target,
          credential: credential,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        return;
      } on BiliException catch (error) {
        if (error.type == BiliErrorType.cancelled) {
          await _deleteFile(target);
          throw BiliException(BiliErrorType.cancelled);
        }
        lastError = error;
      }
    }
    throw lastError ??
        BiliException(
          BiliErrorType.invalidResponse,
          message: '下载失败：未找到可用的流地址',
        );
  }

  Future<void> _downloadUrlWithRetry({
    required String url,
    required File target,
    required BiliCredential? credential,
    required BiliCancelToken? cancelToken,
    required void Function(int received, int? total) onProgress,
  }) async {
    final totalAttempts = retryDelays.length + 1;
    BiliException? lastError;
    for (var attempt = 0; attempt < totalAttempts; attempt++) {
      cancelToken?.throwIfCancelled();
      try {
        await _downloadOnce(
          url: url,
          target: target,
          credential: credential,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        return;
      } on BiliException catch (error) {
        lastError = error;
        await _deleteFile(target);
        if (error.type == BiliErrorType.cancelled || !_isRetryable(error)) {
          rethrow;
        }
        if (attempt >= totalAttempts - 1) {
          rethrow;
        }
        await _waitBeforeRetry(retryDelays[attempt], cancelToken);
      } catch (error) {
        final wrapped = BiliException(
          BiliErrorType.network,
          message: '下载音视频流失败，请检查网络后重试',
          detail: redactBiliUrls('$error'),
        );
        lastError = wrapped;
        await _deleteFile(target);
        if (attempt >= totalAttempts - 1) {
          throw wrapped;
        }
        await _waitBeforeRetry(retryDelays[attempt], cancelToken);
      }
    }
    throw lastError ??
        BiliException(
          BiliErrorType.network,
          message: '下载音视频流失败，请检查网络后重试',
        );
  }

  /// 执行一次流下载：读取 Content-Length 回调进度，取消时中止订阅。
  Future<void> _downloadOnce({
    required String url,
    required File target,
    required BiliCredential? credential,
    required BiliCancelToken? cancelToken,
    required void Function(int received, int? total) onProgress,
  }) async {
    cancelToken?.throwIfCancelled();
    final http.StreamedResponse response = await client.openStream(
      url,
      credential: credential,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      try {
        await response.stream.drain<void>();
      } catch (_) {
        // 丢弃非 2xx 响应体失败时忽略，保留状态码错误。
      }
      throw _mediaHttpException(response.statusCode, url);
    }

    final rawLength = response.contentLength;
    final total = rawLength != null && rawLength > 0 ? rawLength : null;
    final sink = target.openWrite();
    final done = Completer<void>();
    StreamSubscription<List<int>>? subscription;
    var received = 0;

    void cancelSubscription() {
      final current = subscription;
      if (current != null) {
        unawaited(current.cancel());
      }
    }

    void onCancel() {
      cancelSubscription();
      if (!done.isCompleted) {
        done.completeError(BiliException(BiliErrorType.cancelled));
      }
    }

    try {
      subscription = response.stream.timeout(chunkTimeout).listen(
        (chunk) {
          if (chunk.isEmpty) return;
          if (cancelToken?.isCancelled ?? false) return;
          sink.add(chunk);
          received += chunk.length;
          onProgress(received, total);
        },
        onError: (Object error, StackTrace stack) {
          if (!done.isCompleted) done.completeError(error, stack);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      cancelToken?.addListener(onCancel);
      if ((cancelToken?.isCancelled ?? false) && !done.isCompleted) {
        onCancel();
      }
      await done.future;
      await sink.flush();
      await sink.close();
    } catch (error) {
      cancelSubscription();
      try {
        await sink.close();
      } catch (_) {
        // 关闭临时文件时可能因已取消而抛出，这里忽略。
      }
      await _deleteFile(target);
      if (error is BiliException) rethrow;
      if (error is TimeoutException) {
        throw BiliException(
          BiliErrorType.network,
          message: '下载超时，请检查网络后重试',
          detail: _safeMediaPath(url),
        );
      }
      if (error is FileSystemException) {
        throw BiliException(
          BiliErrorType.save,
          message: '写入临时文件失败，请检查存储空间',
          detail: redactBiliUrls(error.message),
        );
      }
      throw BiliException(
        BiliErrorType.network,
        message: '下载音视频流失败，请检查网络后重试',
        detail: redactBiliUrls('${_safeMediaPath(url)} ($error)'),
      );
    } finally {
      cancelToken?.removeListener(onCancel);
    }

    if (received <= 0) {
      await _deleteFile(target);
      throw BiliException(
        BiliErrorType.invalidResponse,
        message: '下载到的音视频流为空，请稍后重试',
        detail: _safeMediaPath(url),
      );
    }
  }

  Future<void> _waitBeforeRetry(
    Duration delay,
    BiliCancelToken? cancelToken,
  ) async {
    cancelToken?.throwIfCancelled();
    if (delay <= Duration.zero) return;
    final completer = Completer<void>();
    Timer? timer;
    void onCancel() {
      timer?.cancel();
      if (!completer.isCompleted) {
        completer.completeError(BiliException(BiliErrorType.cancelled));
      }
    }

    cancelToken?.addListener(onCancel);
    timer = Timer(delay, () {
      if (!completer.isCompleted) completer.complete();
    });
    try {
      await completer.future;
    } finally {
      timer.cancel();
      cancelToken?.removeListener(onCancel);
    }
    cancelToken?.throwIfCancelled();
  }

  Future<void> _deleteFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
    }
  }
}

/// 响应状态码映射为可读异常；5xx / 408 / 429 被视为可重试。
BiliException _mediaHttpException(int statusCode, String url) {
  final detail = _safeMediaPath(url);
  if (statusCode == 408) {
    return BiliException(
      BiliErrorType.network,
      message: '下载请求超时（HTTP 408），请检查网络后重试',
      detail: detail,
      statusCode: statusCode,
    );
  }
  if (statusCode == 429) {
    return BiliException(
      BiliErrorType.riskControl,
      message: '下载请求过于频繁（HTTP 429），请稍后重试',
      detail: detail,
      statusCode: statusCode,
    );
  }
  if (statusCode >= 500 && statusCode <= 599) {
    return BiliException(
      BiliErrorType.network,
      message: 'B 站视频服务器暂时不可用（HTTP $statusCode），请稍后重试',
      detail: detail,
      statusCode: statusCode,
    );
  }
  return BiliException.fromHttpStatus(statusCode, detail: detail);
}

bool _isRetryable(BiliException error) {
  if (error.type == BiliErrorType.cancelled) return false;
  final status = error.statusCode;
  if (status != null) {
    if (status == 408 || status == 429) return true;
    return status >= 500 && status <= 599;
  }
  return error.type == BiliErrorType.network;
}

List<String> _candidateUrls(String primary, List<String> backups) {
  final seen = <String>{};
  final result = <String>[];
  for (final item in <String>[primary, ...backups]) {
    final value = item.trim();
    if (value.isEmpty || !seen.add(value)) continue;
    result.add(value);
  }
  return result;
}

String _safeMediaPath(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return 'media';
  return '${uri.host}${uri.path}';
}
