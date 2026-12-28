// 各工具的后台下载 runner：把 B 站 / X 下载交给全局下载中心托管，
// 客户端由 center 独立创建，脱离页面生命周期，离开工具页后继续下载。

import 'dart:async';

import '../l10n/l10n.dart';
import 'bili/bili_client.dart';
import 'bili/bili_download.dart';
import 'bili/bili_download_models.dart';
import 'bili/bili_exceptions.dart';
import 'bili/bili_models.dart';
import 'download_center.dart';
import 'error_log.dart';
import 'xdl/xdl_client.dart';
import 'xdl/xdl_download.dart';
import 'xdl/xdl_models.dart';

/// 将 B 站下载加入下载中心，后台执行；返回任务句柄供页面展示 / 取消。
DownloadTask enqueueBiliDownload({
  required BiliVideoInfo video,
  required BiliPage page,
  required BiliStreamSelection selection,
  required BiliCredential? credential,
  required String fileName,
}) {
  final center = DownloadCenter.instance;
  final task = center.add(
    toolId: DownloadTool.bili.name,
    title: fileName,
    subtitle: video.title,
  );
  final token = BiliCancelToken();
  task.onCancel = token.cancel;
  unawaited(_runBili(center, task, token, video, page, selection, credential));
  return task;
}

Future<void> _runBili(
  DownloadCenter center,
  DownloadTask task,
  BiliCancelToken token,
  BiliVideoInfo video,
  BiliPage page,
  BiliStreamSelection selection,
  BiliCredential? credential,
) async {
  BiliClient? client;
  try {
    client = await BiliClient.create();
    final service = BiliDownloadService(client);
    final saved = await service.downloadVideo(
      video: video,
      page: page,
      selection: selection,
      credential: credential,
      cancelToken: token,
      onProgress: (progress) {
        center.update(
          task.id,
          progress: progress.overallFraction,
          receivedBytes: progress.receivedBytes,
          totalBytes: progress.totalBytes,
          message: _biliStageLabel(progress.stage),
        );
      },
    );
    center.complete(
      task.id,
      location: saved.location,
      title: saved.displayName,
    );
  } on BiliException catch (error) {
    if (error.type == BiliErrorType.cancelled) {
      center.markCancelled(task.id);
    } else {
      center.fail(task.id, error.message.trim().isEmpty ? '$error' : error.message);
    }
  } catch (error, stack) {
    ErrorLog.instance.reportHandled(error, stack);
    center.fail(task.id, '$error');
  } finally {
    client?.close();
    task.onCancel = null;
  }
}

String _biliStageLabel(BiliDownloadStage stage) {
  final l10n = AppL10n.current;
  return switch (stage) {
    BiliDownloadStage.downloadingVideo => l10n.biliStageVideo,
    BiliDownloadStage.downloadingAudio => l10n.biliStageAudio,
    BiliDownloadStage.merging => l10n.biliStageMerging,
    BiliDownloadStage.saving => l10n.biliStageSaving,
    BiliDownloadStage.completed => l10n.biliStageCompleted,
    BiliDownloadStage.cancelled => l10n.biliStageCancelled,
  };
}

/// 将单条 X 媒体下载加入下载中心，后台执行。
DownloadTask enqueueXdlDownload({
  required XdlTweet tweet,
  required XdlMedia media,
}) {
  final center = DownloadCenter.instance;
  final url = media.kind == XdlMediaKind.photo
      ? photoDownloadUrl(media.downloadUrl)
      : media.downloadUrl;
  final extension = mediaExtension(media, url);
  final fileName = buildMediaFileName(tweet, media, extension);
  final task = center.add(
    toolId: DownloadTool.xdl.name,
    title: fileName,
    subtitle: tweet.screenName.isEmpty ? null : '@${tweet.screenName}',
  );
  unawaited(_runXdl(center, task, tweet, media));
  return task;
}

Future<void> _runXdl(
  DownloadCenter center,
  DownloadTask task,
  XdlTweet tweet,
  XdlMedia media,
) async {
  XdlClient? client;
  try {
    final proxy = await resolveXdlProxy();
    client = XdlClient(proxy: proxy);
    final downloader = XdlDownloader(client);
    final saved = await downloader.download(
      tweet,
      media,
      onProgress: (received, total) {
        center.update(
          task.id,
          receivedBytes: received,
          totalBytes: total,
        );
      },
    );
    center.complete(
      task.id,
      location: saved.location,
      title: saved.displayName,
    );
  } catch (error, stack) {
    if (error is! XdlException) {
      ErrorLog.instance.reportHandled(error, stack);
    }
    center.fail(task.id, _xdlErrorMessage(error));
  } finally {
    client?.close();
    task.onCancel = null;
  }
}

String _xdlErrorMessage(Object error) {
  final l10n = AppL10n.current;
  if (error is! XdlException) return error.toString();
  return switch (error.kind) {
    XdlErrorKind.network => l10n.xdlErrorNetwork,
    XdlErrorKind.unauthorized => l10n.xdlErrorUnauthorized,
    XdlErrorKind.forbidden => l10n.xdlErrorForbidden,
    XdlErrorKind.rateLimited => l10n.xdlErrorRateLimited,
    XdlErrorKind.notFound => l10n.xdlErrorNotFound,
    XdlErrorKind.endpointChanged => l10n.xdlErrorEndpointChanged,
    XdlErrorKind.invalidResponse => l10n.xdlErrorInvalidResponse,
  };
}
