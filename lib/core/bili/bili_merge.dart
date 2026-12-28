// B 站下载后的音视频流合并：桌面端调用系统 FFmpeg，移动端使用 FFmpegKit。

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

import '../error_log.dart';
import '../platform_capabilities.dart';
import 'bili_download_models.dart';
import 'bili_exceptions.dart';

/// 音视频合并器抽象；默认使用 [BiliFfmpegMerger]，测试可注入替身。
abstract class BiliMerger {
  Future<void> merge({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    BiliCancelToken? cancelToken,
  });
}

/// 构造无损合并 MP4 的 FFmpeg 参数：视频与音频均直接拷贝，不重新编码。
List<String> buildBiliMergeArguments({
  required String videoPath,
  required String audioPath,
  required String outputPath,
}) {
  return <String>[
    '-hide_banner',
    '-loglevel',
    'error',
    '-y',
    '-i',
    videoPath,
    '-i',
    audioPath,
    '-map',
    '0:v:0',
    '-map',
    '1:a:0',
    '-c:v',
    'copy',
    '-c:a',
    'copy',
    '-movflags',
    '+faststart',
    outputPath,
  ];
}

/// 检测当前平台 FFmpeg 是否可用。
///
/// 桌面端通过 `ffmpeg -version` 探测系统 FFmpeg，移动端探测内置 FFmpegKit。
/// 供页面在发起下载前预检，避免下载完音视频流后才在合并阶段失败。
Future<bool> isBiliFfmpegAvailable() async {
  if (AppCapabilities.usesSystemAudioEngine) {
    try {
      final result = await Process.run('ffmpeg', const ['-version']);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
  try {
    final version = await FFmpegKitConfig.getFFmpegVersion();
    return version != null && version.trim().isNotEmpty;
  } catch (_) {
    return false;
  }
}

/// 从 FFmpeg 输出中提取可读的失败原因。
String describeBiliMergeFailure(String? logs) {
  if (logs == null || logs.trim().isEmpty) {
    return 'FFmpeg 未返回错误信息';
  }
  final lines = logs
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  for (final line in lines.reversed) {
    final lower = line.toLowerCase();
    if (lower.contains('error') ||
        lower.contains('invalid') ||
        lower.contains('unable') ||
        lower.contains('could not')) {
      return line.length > 180 ? '${line.substring(0, 180)}…' : line;
    }
  }
  final last = lines.isEmpty ? '' : lines.last;
  return last.length > 180 ? '${last.substring(0, 180)}…' : last;
}

/// 平台 FFmpeg 合并实现。
class BiliFfmpegMerger implements BiliMerger {
  const BiliFfmpegMerger();

  @override
  Future<void> merge({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    BiliCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    final arguments = buildBiliMergeArguments(
      videoPath: videoPath,
      audioPath: audioPath,
      outputPath: outputPath,
    );
    if (AppCapabilities.usesSystemAudioEngine) {
      await _mergeWithProcess(arguments, cancelToken);
    } else {
      await _mergeWithKit(arguments, cancelToken);
    }
  }

  /// 桌面端：启动系统 FFmpeg 进程并支持通过杀死进程取消。
  Future<void> _mergeWithProcess(
    List<String> arguments,
    BiliCancelToken? cancelToken,
  ) async {
    Process process;
    try {
      process = await Process.start('ffmpeg', arguments);
    } on ProcessException catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.ffmpeg,
        message: '未找到可用的 FFmpeg，请先安装 FFmpeg 并加入系统 PATH',
        detail: redactBiliUrls(error.message),
      );
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    } catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.ffmpeg,
        message: '无法启动 FFmpeg 进程',
        detail: redactBiliUrls('$error'),
      );
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    }

    void onCancel() {
      try {
        process.kill();
      } catch (_) {
        // 进程可能已退出，忽略取消失败。
      }
    }

    cancelToken?.addListener(onCancel);
    final errors = ListQueue<String>();
    final stderrFuture = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          final text = line.trim();
          if (text.isEmpty) return;
          errors.addLast(text);
          while (errors.length > 40) {
            errors.removeFirst();
          }
        });
    final stdoutFuture = process.stdout.drain<void>();

    int exitCode;
    try {
      exitCode = await process.exitCode;
      await Future.wait<void>([stderrFuture, stdoutFuture]);
    } finally {
      cancelToken?.removeListener(onCancel);
    }

    if (cancelToken?.isCancelled ?? false) {
      throw BiliException(BiliErrorType.cancelled);
    }
    if (exitCode != 0) {
      _throwMergeFailure(
        errors.join('\n'),
        detail: 'ffmpeg exit=$exitCode',
      );
    }
  }

  /// 移动端：使用 FFmpegKit 异步执行并支持按会话取消。
  Future<void> _mergeWithKit(
    List<String> arguments,
    BiliCancelToken? cancelToken,
  ) async {
    final completer = Completer<FFmpegSession>();
    FFmpegSession session;
    try {
      session = await FFmpegKit.executeWithArgumentsAsync(
        arguments,
        (FFmpegSession completed) {
          if (!completer.isCompleted) completer.complete(completed);
        },
      );
    } catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.ffmpeg,
        message: '无法启动 FFmpeg 合并任务',
        detail: redactBiliUrls('$error'),
      );
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    }

    final sessionId = session.getSessionId();
    void onCancel() {
      unawaited(FFmpegKit.cancel(sessionId));
    }

    cancelToken?.addListener(onCancel);
    try {
      final completed = await completer.future;
      if (cancelToken?.isCancelled ?? false) {
        throw BiliException(BiliErrorType.cancelled);
      }
      final returnCode = await completed.getReturnCode();
      if (ReturnCode.isSuccess(returnCode)) return;
      if (ReturnCode.isCancel(returnCode)) {
        throw BiliException(BiliErrorType.cancelled);
      }
      final output = await completed.getOutput();
      _throwMergeFailure(output);
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  Never _throwMergeFailure(String? logs, {String? detail}) {
    final reason = describeBiliMergeFailure(logs);
    final error = BiliException(
      BiliErrorType.ffmpeg,
      message: '音视频合并失败：$reason',
      detail: detail,
    );
    ErrorLog.instance.reportHandled(error);
    throw error;
  }
}
