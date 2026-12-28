import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flupix/core/bili/bili_client.dart';
import 'package:flupix/core/bili/bili_download.dart';
import 'package:flupix/core/bili/bili_download_models.dart';
import 'package:flupix/core/bili/bili_exceptions.dart';
import 'package:flupix/core/bili/bili_merge.dart';
import 'package:flupix/core/bili/bili_models.dart';
import 'package:flupix/core/bili/bili_save.dart';

BiliVideoInfo _videoInfo({int pageCount = 1}) {
  return BiliVideoInfo(
    bvid: 'BV1test',
    aid: 1,
    title: '测试 视频/标题',
    ownerName: '测试 UP',
    duration: 60,
    coverUrl: '',
    pages: [
      const BiliPage(cid: 100, page: 1, part: 'P1', duration: 30),
      if (pageCount > 1)
        const BiliPage(cid: 101, page: 2, part: 'P2', duration: 30),
    ],
  );
}

BiliStreamSelection _selection({
  List<String> videoBackups = const [],
  List<String> audioBackups = const [],
}) {
  return BiliStreamSelection(
    video: BiliVideoStream(
      qn: 80,
      baseUrl: 'https://cdn.example.com/video.m4s?token=secret',
      backupUrls: videoBackups,
      bandwidth: 2000000,
      codecid: 7,
      codec: BiliCodec.avc,
    ),
    audio: BiliAudioStream(
      id: 30280,
      baseUrl: 'https://cdn.example.com/audio.m4s?token=secret',
      backupUrls: audioBackups,
      bandwidth: 192000,
    ),
    quality: const BiliQuality(qn: 80, description: '1080P 高清'),
    codec: BiliCodec.avc,
  );
}

class _FakeMerger implements BiliMerger {
  int calls = 0;
  Future<void> Function()? onMerge;

  @override
  Future<void> merge({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    BiliCancelToken? cancelToken,
  }) async {
    calls++;
    expect(File(videoPath).existsSync(), isTrue);
    expect(File(audioPath).existsSync(), isTrue);
    final hook = onMerge;
    if (hook != null) await hook();
    await File(outputPath).writeAsBytes(<int>[1, 2, 3], flush: true);
  }
}

class _FakeSaver implements BiliFileSaver {
  int calls = 0;
  String? lastName;
  List<int>? lastBytes;

  @override
  Future<BiliSavedFile> save({
    required File source,
    required String fileName,
    BiliCancelToken? cancelToken,
  }) async {
    calls++;
    lastName = fileName;
    lastBytes = await source.readAsBytes();
    return BiliSavedFile(
      location: 'fake${Platform.pathSeparator}$fileName',
      displayName: fileName,
    );
  }
}

http.Response _okResponse(int size) {
  return http.Response.bytes(
    List<int>.filled(size, 7),
    200,
    headers: <String, String>{'content-length': '$size'},
  );
}

void main() {
  group('文件名清洗与重名处理', () {
    test('替换非法字符并去除控制字符', () {
      final name = buildBiliFileName(
        title: 'a/b\\c:d*e?f"g<h>i|j\r\n\t结尾',
      );
      expect(name.endsWith('.mp4'), isTrue);
      expect(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]').hasMatch(name), isFalse);
      expect(name, 'a_b_c_d_e_f_g_h_i_j_结尾.mp4');
    });

    test('去除首尾点与空格，空标题使用默认名', () {
      expect(buildBiliFileName(title: '  ..标题..  '), '标题.mp4');
      expect(buildBiliFileName(title: ' .  . '), 'bilibili_video.mp4');
      expect(buildBiliFileName(title: ''), 'bilibili_video.mp4');
    });

    test('超长标题按最大长度截断并保留扩展名', () {
      final name = buildBiliFileName(title: '长' * 200, maxLength: 30);
      expect(name.endsWith('.mp4'), isTrue);
      expect(name.length, lessThanOrEqualTo(30));
      expect(name, '${'长' * 26}.mp4');
    });

    test('多 P 命名拼接分 P 标题', () {
      expect(
        buildBiliFileName(title: '标题', partTitle: '第一集', multiPage: true),
        '标题_第一集.mp4',
      );
      // 单 P 即使传入分 P 标题也不拼接。
      expect(
        buildBiliFileName(title: '标题', partTitle: '第一集', multiPage: false),
        '标题.mp4',
      );
      // 分 P 标题与标题相同避免重复。
      expect(
        buildBiliFileName(title: '标题', partTitle: '标题', multiPage: true),
        '标题.mp4',
      );
      final emptyPart = buildBiliFileName(
        title: '标题',
        partTitle: '  ',
        multiPage: true,
      );
      expect(emptyPart, '标题.mp4');
    });

    test('重名追加序号', () {
      expect(appendDuplicateSuffix('视频.mp4', 0), '视频.mp4');
      expect(appendDuplicateSuffix('视频.mp4', 1), '视频_1.mp4');
      expect(appendDuplicateSuffix('视频.mp4', 2), '视频_2.mp4');
      expect(appendDuplicateSuffix('视频', 1), '视频_1');
      expect(appendDuplicateSuffix('a.b.mp4', 1), 'a.b_1.mp4');
    });

    test('uniqueBiliFilePath 跳过已存在文件', () {
      final dir = Directory.systemTemp.createTempSync('flupix_bili_name_');
      try {
        final target = uniqueBiliFilePath(dir.path, '视频.mp4');
        expect(File(target).existsSync(), isFalse);
        File(target).writeAsStringSync('v1');
        final second = uniqueBiliFilePath(dir.path, '视频.mp4');
        expect(second.endsWith('视频_1.mp4'), isTrue);
        File(second).writeAsStringSync('v2');
        final third = uniqueBiliFilePath(dir.path, '视频.mp4');
        expect(third.endsWith('视频_2.mp4'), isTrue);
      } finally {
        dir.deleteSync(recursive: true);
      }

      // 可注入纯存在性判断。
      final existing = <String>{'D:/out/a.mp4', 'D:/out/a_1.mp4'};
      final path = uniqueBiliFilePath(
        'D:/out',
        'a.mp4',
        exists: existing.contains,
      );
      expect(path, contains('a_2.mp4'));
    });
  });

  group('下载进度计算', () {
    test('视频与音频阶段加权映射', () {
      final videoHalf = BiliDownloadProgress(
        stage: BiliDownloadStage.downloadingVideo,
        receivedBytes: 50,
        totalBytes: 100,
      );
      expect(videoHalf.fraction, closeTo(0.5, 1e-9));
      expect(videoHalf.overallFraction, closeTo(0.225, 1e-9));

      final audioHalf = BiliDownloadProgress(
        stage: BiliDownloadStage.downloadingAudio,
        receivedBytes: 50,
        totalBytes: 100,
      );
      expect(audioHalf.fraction, closeTo(0.5, 1e-9));
      expect(audioHalf.overallFraction, closeTo(0.675, 1e-9));

      final audioDone = BiliDownloadProgress(
        stage: BiliDownloadStage.downloadingAudio,
        receivedBytes: 100,
        totalBytes: 100,
      );
      expect(audioDone.overallFraction, closeTo(0.9, 1e-9));
    });

    test('合并、保存与完成阶段映射到 90%-100%', () {
      final mergeStart = BiliDownloadProgress(stage: BiliDownloadStage.merging);
      expect(mergeStart.overallFraction, closeTo(0.9, 1e-9));

      final mergeHalf = BiliDownloadProgress(
        stage: BiliDownloadStage.merging,
        fraction: 0.5,
      );
      expect(mergeHalf.fraction, closeTo(0.5, 1e-9));
      expect(mergeHalf.overallFraction, closeTo(0.95, 1e-9));

      final mergeDone = BiliDownloadProgress(
        stage: BiliDownloadStage.merging,
        fraction: 1.5,
      );
      expect(mergeDone.fraction, 1);
      expect(mergeDone.overallFraction, 1);

      expect(
        BiliDownloadProgress(stage: BiliDownloadStage.saving).overallFraction,
        1,
      );
      expect(
        BiliDownloadProgress(stage: BiliDownloadStage.completed).overallFraction,
        1,
      );
    });

    test('未知或零总大小不除零，进度限制在 0..1', () {
      final unknown = BiliDownloadProgress(
        stage: BiliDownloadStage.downloadingVideo,
        receivedBytes: 123,
      );
      expect(unknown.fraction, 0);
      expect(unknown.overallFraction, 0);
      expect(unknown.hasKnownTotal, isFalse);

      final zero = BiliDownloadProgress(
        stage: BiliDownloadStage.downloadingAudio,
        receivedBytes: 123,
        totalBytes: 0,
      );
      expect(zero.fraction, 0);
      expect(zero.overallFraction, closeTo(0.45, 1e-9));

      final overflow = BiliDownloadProgress(
        stage: BiliDownloadStage.downloadingVideo,
        receivedBytes: 300,
        totalBytes: 100,
      );
      expect(overflow.fraction, 1);
      expect(overflow.overallFraction, closeTo(0.45, 1e-9));

      final negative = BiliDownloadProgress(
        stage: BiliDownloadStage.downloadingVideo,
        receivedBytes: -5,
        totalBytes: 100,
      );
      expect(negative.fraction, 0);
    });
  });

  test('合并参数使用流拷贝与 faststart', () {
    final args = buildBiliMergeArguments(
      videoPath: 'v.m4s',
      audioPath: 'a.m4s',
      outputPath: 'out.mp4',
    );
    expect(args, containsAllInOrder(<String>['-i', 'v.m4s']));
    expect(args, containsAllInOrder(<String>['-i', 'a.m4s']));
    expect(args, containsAllInOrder(<String>['-c:v', 'copy']));
    expect(args, containsAllInOrder(<String>['-c:a', 'copy']));
    expect(args, containsAllInOrder(<String>['-movflags', '+faststart']));
    expect(args.last, 'out.mp4');
  });

  group('下载服务', () {
    late Directory tempBase;

    setUp(() {
      tempBase = Directory.systemTemp.createTempSync('flupix_bili_download_');
    });

    tearDown(() {
      if (tempBase.existsSync()) tempBase.deleteSync(recursive: true);
    });

    BiliDownloadService buildService(
      http.Client httpClient, {
      required _FakeMerger merger,
      required _FakeSaver saver,
      List<Duration> retryDelays = const <Duration>[
        Duration.zero,
        Duration.zero,
        Duration.zero,
      ],
    }) {
      return BiliDownloadService(
        BiliClient(httpClient: httpClient),
        merger: merger,
        saver: saver,
        tempDirectoryProvider: () async => tempBase,
        retryDelays: retryDelays,
      );
    }

    test('下载成功、携带请求头、重试后合并保存并清理临时目录', () async {
      final requests = <String>[];
      final headers = <Map<String, String>>[];
      var videoAttempts = 0;
      final client = MockClient((request) async {
        requests.add(request.url.path);
        headers.add(request.headers);
        if (request.url.path.contains('video')) {
          videoAttempts += 1;
          if (videoAttempts <= 3) {
            return http.Response('busy', 503);
          }
          return _okResponse(16);
        }
        return _okResponse(8);
      });
      final merger = _FakeMerger();
      final saver = _FakeSaver();
      final service = buildService(client, merger: merger, saver: saver);
      final progress = <BiliDownloadProgress>[];

      final saved = await service.downloadVideo(
        video: _videoInfo(),
        page: _videoInfo().pages.first,
        selection: _selection(),
        credential: const BiliCredential(sessdata: 'secret-sess'),
        onProgress: progress.add,
      );

      expect(
        requests.where((path) => path.contains('video')).length,
        4,
        reason: '失败 3 次重试 3 次，共 4 次请求',
      );
      expect(requests.where((path) => path.contains('audio')).length, 1);
      for (final header in headers) {
        final referer = header['referer'] ?? header['Referer'];
        final agent = header['user-agent'] ?? header['User-Agent'];
        expect(referer, 'https://www.bilibili.com/');
        expect(agent, BiliClient.userAgent);
      }
      expect(merger.calls, 1);
      expect(saver.calls, 1);
      expect(saver.lastName, '测试 视频_标题.mp4');
      expect(saver.lastBytes, <int>[1, 2, 3]);
      expect(saved.displayName, '测试 视频_标题.mp4');
      expect(tempBase.listSync(), isEmpty);

      expect(progress.first.stage, BiliDownloadStage.downloadingVideo);
      expect(progress.last.stage, BiliDownloadStage.completed);
      expect(progress.last.overallFraction, 1);
      expect(
        progress.map((item) => item.stage).toSet(),
        containsAll(<BiliDownloadStage>[
          BiliDownloadStage.downloadingVideo,
          BiliDownloadStage.downloadingAudio,
          BiliDownloadStage.merging,
          BiliDownloadStage.saving,
          BiliDownloadStage.completed,
        ]),
      );
    });

    test('多 P 视频使用分 P 命名', () async {
      final client = MockClient((request) async => _okResponse(8));
      final merger = _FakeMerger();
      final saver = _FakeSaver();
      final service = buildService(client, merger: merger, saver: saver);
      final info = _videoInfo(pageCount: 2);

      final saved = await service.downloadVideo(
        video: info,
        page: info.pages[1],
        selection: _selection(),
      );

      expect(saver.lastName, '测试 视频_标题_P2.mp4');
      expect(saved.displayName, '测试 视频_标题_P2.mp4');
      expect(tempBase.listSync(), isEmpty);
    });

    test('不可重试的 403 直接失败且不重试', () async {
      var videoRequests = 0;
      final client = MockClient((request) async {
        if (request.url.path.contains('video')) {
          videoRequests += 1;
          return http.Response('forbidden', 403);
        }
        return _okResponse(8);
      });
      final merger = _FakeMerger();
      final saver = _FakeSaver();
      final service = buildService(client, merger: merger, saver: saver);

      await expectLater(
        service.downloadVideo(
          video: _videoInfo(),
          page: _videoInfo().pages.first,
          selection: _selection(),
        ),
        throwsA(
          isA<BiliException>()
              .having((error) => error.type, 'type', BiliErrorType.forbidden)
              .having((error) => error.statusCode, 'statusCode', 403),
        ),
      );
      expect(videoRequests, 1);
      expect(merger.calls, 0);
      expect(saver.calls, 0);
      expect(tempBase.listSync(), isEmpty);
    });

    test('重试耗尽后抛出网络错误并清理临时文件', () async {
      var videoRequests = 0;
      final client = MockClient((request) async {
        if (request.url.path.contains('video')) {
          videoRequests += 1;
          return http.Response('unavailable', 503);
        }
        return _okResponse(8);
      });
      final merger = _FakeMerger();
      final saver = _FakeSaver();
      final service = buildService(client, merger: merger, saver: saver);

      await expectLater(
        service.downloadVideo(
          video: _videoInfo(),
          page: _videoInfo().pages.first,
          selection: _selection(),
        ),
        throwsA(
          isA<BiliException>()
              .having((error) => error.type, 'type', BiliErrorType.network)
              .having((error) => error.statusCode, 'statusCode', 503),
        ),
      );
      expect(videoRequests, 4);
      expect(merger.calls, 0);
      expect(saver.calls, 0);
      expect(tempBase.listSync(), isEmpty);
    });

    test('主地址失败后尝试备用地址', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'cdn.example.com') {
          return http.Response('forbidden', 403);
        }
        return _okResponse(8);
      });
      final merger = _FakeMerger();
      final saver = _FakeSaver();
      final service = buildService(client, merger: merger, saver: saver);

      await service.downloadVideo(
        video: _videoInfo(),
        page: _videoInfo().pages.first,
        selection: _selection(
          videoBackups: const <String>['https://backup.example.com/video.m4s'],
          audioBackups: const <String>['https://backup.example.com/audio.m4s'],
        ),
      );

      expect(hosts, contains('backup.example.com'));
      expect(merger.calls, 1);
      expect(saver.calls, 1);
      expect(tempBase.listSync(), isEmpty);
    });

    test('下载中取消抛出 cancelled 并清理临时文件', () async {
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add(request.url.path);
        return _okResponse(64);
      });
      final merger = _FakeMerger();
      final saver = _FakeSaver();
      final service = buildService(client, merger: merger, saver: saver);
      final token = BiliCancelToken();

      await expectLater(
        service.downloadVideo(
          video: _videoInfo(),
          page: _videoInfo().pages.first,
          selection: _selection(),
          cancelToken: token,
          onProgress: (progress) {
            if (progress.stage == BiliDownloadStage.downloadingVideo &&
                progress.receivedBytes > 0) {
              token.cancel();
            }
          },
        ),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.cancelled,
          ),
        ),
      );

      expect(requests.length, 1);
      expect(merger.calls, 0);
      expect(saver.calls, 0);
      expect(tempBase.listSync(), isEmpty);
    });

    test('已取消令牌在开始前直接抛出 cancelled', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests += 1;
        return _okResponse(8);
      });
      final service = buildService(client, merger: _FakeMerger(), saver: _FakeSaver());
      final token = BiliCancelToken()..cancel();

      await expectLater(
        service.downloadVideo(
          video: _videoInfo(),
          page: _videoInfo().pages.first,
          selection: _selection(),
          cancelToken: token,
        ),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.cancelled,
          ),
        ),
      );
      expect(requests, 0);
      expect(tempBase.listSync(), isEmpty);
    });

    test('合并阶段取消不保存并清理临时文件', () async {
      final client = MockClient((request) async => _okResponse(8));
      final token = BiliCancelToken();
      final merger = _FakeMerger()
        ..onMerge = () async {
          token.cancel();
          token.throwIfCancelled();
        };
      final saver = _FakeSaver();
      final service = buildService(client, merger: merger, saver: saver);

      await expectLater(
        service.downloadVideo(
          video: _videoInfo(),
          page: _videoInfo().pages.first,
          selection: _selection(),
          cancelToken: token,
        ),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.cancelled,
          ),
        ),
      );

      expect(merger.calls, 1);
      expect(saver.calls, 0);
      expect(tempBase.listSync(), isEmpty);
    });
  });

  group('平台保存器', () {
    test('桌面端保存到 Flupix/Bilibili 并追加重名序号', () async {
      final base = Directory.systemTemp.createTempSync('flupix_bili_save_base_');
      final sourceDir = Directory.systemTemp.createTempSync(
        'flupix_bili_save_src_',
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final source = File(
          '${sourceDir.path}${Platform.pathSeparator}merged.mp4',
        );
        await source.writeAsBytes(<int>[1, 2, 3]);
        final saver = PlatformBiliFileSaver(
          desktopBaseDirectoryProvider: () async => base,
        );

        final first = await saver.save(source: source, fileName: '视频.mp4');
        expect(first.displayName, '视频.mp4');
        expect(File(first.location).existsSync(), isTrue);
        expect(first.location, contains('Bilibili'));
        expect(first.location, contains('Flupix'));

        final second = await saver.save(source: source, fileName: '视频.mp4');
        expect(second.displayName, '视频_1.mp4');
        expect(File(second.location).existsSync(), isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        base.deleteSync(recursive: true);
        sourceDir.deleteSync(recursive: true);
      }
    });
  });
}
