import 'dart:async';

import '../error_log.dart';
import 'xdl_client.dart';
import 'xdl_download.dart';
import 'xdl_models.dart';
import 'xdl_store.dart';

class XdlArchiveProgress {
  const XdlArchiveProgress({
    this.pages = 0,
    this.scanned = 0,
    this.downloaded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.currentTweet,
  });

  final int pages;
  final int scanned;
  final int downloaded;
  final int skipped;
  final int failed;
  final String? currentTweet;
}

class XdlArchiveFailure {
  const XdlArchiveFailure({
    required this.tweetId,
    required this.mediaIndex,
    required this.message,
    this.kind,
  });

  final String tweetId;
  final int mediaIndex;
  final String message;
  final XdlErrorKind? kind;
}

class XdlArchiveResult {
  const XdlArchiveResult({
    required this.user,
    required this.pages,
    required this.scanned,
    required this.downloaded,
    required this.skipped,
    required this.failed,
    required this.failures,
    required this.cancelled,
  });

  final XdlUser user;
  final int pages;
  final int scanned;
  final int downloaded;
  final int skipped;
  final int failed;
  final List<XdlArchiveFailure> failures;
  final bool cancelled;
}

/// 按用户归档媒体时间线。
///
/// 已下载的媒体记录在 [XdlArchiveStore]，重复运行只补下载缺失内容；只有整轮
/// 没有失败时才推进 `lastMaxId`，保证失败项下次仍会被扫描到。
class XdlArchiver {
  XdlArchiver({required this.client, required this.downloader});

  final XdlClient client;
  final XdlDownloader downloader;

  Future<XdlArchiveResult> run({
    required String input,
    required XdlCredentials credentials,
    int maxPages = 20,
    bool ignoreHistory = false,
    void Function(XdlArchiveProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final user = await client.fetchUser(input, credentials: credentials);
    final state = ignoreHistory
        ? XdlArchiveState()
        : await XdlArchiveStore.load(user.screenName);
    final historyMaxId = ignoreHistory
        ? null
        : BigInt.tryParse(state.lastMaxId ?? '');

    var pages = 0;
    var scanned = 0;
    var downloaded = 0;
    var skipped = 0;
    var failed = 0;
    var cancelled = false;
    var reachedHistory = false;
    // 是否已确认时间线扫描完毕（游标到底），页数上限退出不算。
    var reachedEnd = false;
    String? cursor;
    BigInt? newestId;
    final failures = <XdlArchiveFailure>[];

    void report([String? current]) {
      onProgress?.call(
        XdlArchiveProgress(
          pages: pages,
          scanned: scanned,
          downloaded: downloaded,
          skipped: skipped,
          failed: failed,
          currentTweet: current,
        ),
      );
    }

    report();

    while (pages < maxPages) {
      if (isCancelled?.call() ?? false) {
        cancelled = true;
        break;
      }

      final page = await client.fetchUserMedia(
        userId: user.id,
        credentials: credentials,
        cursor: cursor,
      );
      pages++;

      for (final tweet in page.tweets) {
        if (isCancelled?.call() ?? false) {
          cancelled = true;
          break;
        }
        scanned++;
        final tweetId = BigInt.tryParse(tweet.id);
        if (tweetId != null && (newestId == null || tweetId > newestId)) {
          newestId = tweetId;
        }

        if (historyMaxId != null &&
            tweetId != null &&
            tweetId <= historyMaxId) {
          skipped += tweet.media.length;
          reachedHistory = true;
          continue;
        }

        for (final media in tweet.media) {
          if (isCancelled?.call() ?? false) {
            cancelled = true;
            break;
          }
          if (state.isDone(tweet.id, media.index)) {
            skipped++;
            continue;
          }
          report(tweet.id);
          try {
            await downloader.download(tweet, media);
            downloaded++;
            state.markDone(tweet.id, media.index);
          } on XdlException catch (error, stack) {
            ErrorLog.instance.reportHandled(error, stack);
            if (error.kind == XdlErrorKind.rateLimited) rethrow;
            failed++;
            failures.add(
              XdlArchiveFailure(
                tweetId: tweet.id,
                mediaIndex: media.index,
                message: error.kind.name,
                kind: error.kind,
              ),
            );
          } catch (error, stack) {
            ErrorLog.instance.reportHandled(error, stack);
            failed++;
            failures.add(
              XdlArchiveFailure(
                tweetId: tweet.id,
                mediaIndex: media.index,
                message: error.toString(),
              ),
            );
          }
        }
        if (cancelled) break;
      }

      await XdlArchiveStore.save(user.screenName, state);
      report();

      if (cancelled) break;
      if (reachedHistory) {
        reachedEnd = true;
        break;
      }
      cursor = page.nextCursor;
      if (cursor == null || cursor.isEmpty) {
        reachedEnd = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }

    if (!cancelled && reachedEnd && failures.isEmpty && newestId != null) {
      state.lastMaxId = newestId.toString();
      await XdlArchiveStore.save(user.screenName, state);
    }

    return XdlArchiveResult(
      user: user,
      pages: pages,
      scanned: scanned,
      downloaded: downloaded,
      skipped: skipped,
      failed: failed,
      failures: failures,
      cancelled: cancelled,
    );
  }
}
