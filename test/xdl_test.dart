import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flupix/core/error_log.dart';
import 'package:flupix/core/xdl/xdl_archive.dart';
import 'package:flupix/core/xdl/xdl_client.dart';
import 'package:flupix/core/xdl/xdl_download.dart';
import 'package:flupix/core/xdl/xdl_models.dart';
import 'package:flupix/core/xdl/xdl_parser.dart';
import 'package:flupix/core/xdl/xdl_store.dart';
import 'package:flupix/core/xdl/xdl_url.dart';
import 'package:flupix/l10n/l10n.dart';
import 'package:flupix/tools/xdl/xdl_page.dart';
import 'package:flupix/tools/xdl/xdl_user_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() {
  group('链接与用户解析', () {
    test('解析推文链接', () {
      final ref = parseTweetLink(
        'https://x.com/NASA/status/2130037478379663637?s=20',
      );
      expect(ref?.id, '2130037478379663637');
      expect(ref?.screenName, 'NASA');

      expect(
        parseTweetLink('https://twitter.com/foo/status/123456789012345678')?.id,
        '123456789012345678',
      );
      expect(
        parseTweetLink('https://mobile.twitter.com/a/statuses/987654321012345')?.id,
        '987654321012345',
      );
      expect(parseTweetLink('  2130037478379663637 ')?.id, '2130037478379663637');
      expect(parseTweetLink('https://x.com/NASA'), isNull);
      expect(parseTweetLink('not a link'), isNull);
      expect(
        parseTweetLink('https://www.x.com/NASA/status/2130037478379663637')?.id,
        '2130037478379663637',
      );
      expect(
        parseTweetLink('https://mobile.x.com/a/status/2130037478379663637')?.id,
        '2130037478379663637',
      );
      // 相似域名不能被当作 X 链接。
      expect(parseTweetLink('https://myx.com/a/status/2130037478379663637'), isNull);
      expect(
        parseTweetLink('https://notwitter.com/a/status/2130037478379663637'),
        isNull,
      );
      expect(
        parseTweetLink('https://x.com.evil.com/a/status/2130037478379663637'),
        isNull,
      );
    });

    test('解析用户输入', () {
      expect(parseUserInput('@NASA'), 'NASA');
      expect(parseUserInput('https://x.com/NASA'), 'NASA');
      expect(parseUserInput('https://x.com/NASA/'), 'NASA');
      expect(parseUserInput('https://www.x.com/NASA'), 'NASA');
      expect(parseUserInput('NASA_123'), 'NASA_123');
      expect(parseUserInput('12345'), '12345');
      expect(parseUserInput('home'), isNull);
      expect(parseUserInput('bad name!'), isNull);
      expect(parseUserInput('  '), isNull);
      expect(parseUserInput('https://myx.com/NASA'), isNull);
      expect(parseUserInput('https://notwitter.com/NASA'), isNull);
    });

    test('生成 syndication token', () {
      // 与前端 ((id / 1e15) * Math.PI).toString(36) 的结果一致。
      expect(syndicationToken('20'), '6dq1a2xwd93');
      expect(syndicationToken('2130037478379663637'), isNotEmpty);
    });
  });

  group('时间解析', () {
    test('解析 ISO8601', () {
      expect(
        parseTwitterTime('2026-12-07T20:31:23Z'),
        DateTime.utc(2026, 12, 7, 20, 31, 23),
      );
    });

    test('解析 Ruby 时间', () {
      expect(
        parseTwitterTime('Wed Oct 10 20:19:24 +0000 2018'),
        DateTime.utc(2018, 10, 10, 20, 19, 24),
      );
      expect(
        parseTwitterTime('Wed Oct 10 20:19:24 +0800 2018'),
        DateTime.utc(2018, 10, 10, 12, 19, 24),
      );
      // Twitter 对单位数日期使用双空格补位。
      expect(
        parseTwitterTime('Mon Oct  8 12:19:24 +0800 2018'),
        DateTime.utc(2018, 10, 8, 4, 19, 24),
      );
      expect(
        parseTwitterTime('Thu Nov  1 00:00:00 +0000 2023'),
        DateTime.utc(2023, 11, 1),
      );
      expect(parseTwitterTime('not a date'), isNull);
    });
  });

  group('syndication 解析', () {
    test('解析图片、视频与动图', () {
      final tweet = XdlParser.parseSyndication({
        'id_str': '100',
        'text': 'hello world',
        'created_at': '2026-12-07T20:31:23Z',
        'user': {
          'name': 'NASA',
          'screen_name': 'NASA',
          'profile_image_url_https': 'https://pbs.twimg.com/p.jpg',
        },
        'mediaDetails': [
          {
            'type': 'photo',
            'media_url_https': 'https://pbs.twimg.com/media/a.jpg?name=small',
            'original_info': {'width': 1080, 'height': 1350},
          },
          {
            'type': 'video',
            'media_url_https': 'https://pbs.twimg.com/media/b.jpg',
            'video_info': {
              'duration_millis': 12000,
              'variants': [
                {
                  'url': 'https://video.twimg.com/x.m3u8',
                  'content_type': 'application/x-mpegURL',
                },
                {
                  'url': 'https://video.twimg.com/x_low.mp4',
                  'bitrate': 256000,
                  'content_type': 'video/mp4',
                },
                {
                  'url': 'https://video.twimg.com/x_high.mp4',
                  'bitrate': 2176000,
                  'content_type': 'video/mp4',
                },
              ],
            },
          },
          {
            'type': 'animated_gif',
            'media_url_https': 'https://pbs.twimg.com/media/c.jpg',
            'video_info': {
              'variants': [
                {
                  'url': 'https://video.twimg.com/c.mp4',
                  'content_type': 'video/mp4',
                },
              ],
            },
          },
        ],
      });

      expect(tweet.id, '100');
      expect(tweet.text, 'hello world');
      expect(tweet.authorName, 'NASA');
      expect(tweet.screenName, 'NASA');
      expect(tweet.createdAt, DateTime.utc(2026, 12, 7, 20, 31, 23));
      expect(tweet.media, hasLength(3));

      final photo = tweet.media[0];
      expect(photo.kind, XdlMediaKind.photo);
      expect(photo.url, 'https://pbs.twimg.com/media/a.jpg');
      expect(photo.width, 1080);
      expect(photo.height, 1350);

      final video = tweet.media[1];
      expect(video.kind, XdlMediaKind.video);
      expect(video.durationMs, 12000);
      expect(video.downloadUrl, 'https://video.twimg.com/x_high.mp4');

      final gif = tweet.media[2];
      expect(gif.kind, XdlMediaKind.gif);
      expect(gif.downloadUrl, 'https://video.twimg.com/c.mp4');
    });

    test('mediaDetails 缺失时回退到 photos', () {
      final tweet = XdlParser.parseSyndication({
        'id_str': '101',
        'text': 'photos',
        'user': {'name': 'A', 'screen_name': 'a'},
        'photos': [
          {
            'url': 'https://pbs.twimg.com/media/x.jpg?name=small',
            'width': 100,
            'height': 200,
          },
        ],
      });
      expect(tweet.media, hasLength(1));
      expect(tweet.media.first.url, 'https://pbs.twimg.com/media/x.jpg');
    });
  });

  group('GraphQL 解析', () {
    test('解析用户信息', () {
      final user = XdlParser.parseGraphQLUser({
        'data': {
          'user': {
            'result': {
              'rest_id': '12',
              'core': {'name': 'Jack', 'screen_name': 'jack'},
              'avatar': {'image_url': 'https://pbs.twimg.com/a.jpg'},
              'legacy': {'media_count': 42},
            },
          },
        },
      });
      expect(user?.id, '12');
      expect(user?.screenName, 'jack');
      expect(user?.name, 'Jack');
      expect(user?.mediaCount, 42);
    });

    test('解析用户媒体分页', () {
      final page = XdlParser.parseUserMediaPage({
        'data': {
          'user': {
            'result': {
              'timeline_v2': {
                'timeline': {
                  'instructions': [
                    {
                      'type': 'TimelineAddEntries',
                      'entries': [
                        {
                          'content': {
                            'entryType': 'TimelineTimelineItem',
                            'itemContent': {
                              'tweet_results': {
                                'result': {
                                  '__typename': 'TweetWithVisibilityResults',
                                  'tweet': {
                                    'rest_id': '999',
                                    'core': {
                                      'user_results': {
                                        'result': {
                                          'core': {
                                            'name': 'Alice',
                                            'screen_name': 'alice',
                                          },
                                        },
                                      },
                                    },
                                    'legacy': {
                                      'full_text': 'hello',
                                      'created_at':
                                          'Wed Oct 10 20:19:24 +0000 2018',
                                      'extended_entities': {
                                        'media': [
                                          {
                                            'type': 'photo',
                                            'media_url_https':
                                                'https://pbs.twimg.com/media/x.jpg',
                                            'original_info': {
                                              'width': 100,
                                              'height': 200,
                                            },
                                          },
                                        ],
                                      },
                                    },
                                  },
                                },
                              },
                            },
                          },
                        },
                        {
                          'content': {
                            'entryType': 'TimelineTimelineCursor',
                            'cursorType': 'Bottom',
                            'value': 'CURSOR123',
                          },
                        },
                        {
                          'content': {
                            'entryType': 'TimelineTimelineItem',
                            'itemContent': {
                              'tweet_results': {
                                'result': {
                                  '__typename': 'TweetTombstone',
                                  'rest_id': '1',
                                },
                              },
                            },
                          },
                        },
                      ],
                    },
                  ],
                },
              },
            },
          },
        },
      });

      expect(page.nextCursor, 'CURSOR123');
      expect(page.tweets, hasLength(1));
      final tweet = page.tweets.first;
      expect(tweet.id, '999');
      expect(tweet.text, 'hello');
      expect(tweet.screenName, 'alice');
      expect(tweet.media, hasLength(1));
      expect(tweet.media.first.width, 100);
    });

    test('优先使用 note_tweet 长文', () {
      final page = XdlParser.parseUserMediaPage({
        'data': {
          'user': {
            'result': {
              'timeline': {
                'instructions': [
                  {
                    'entries': [
                      {
                        'content': {
                          'itemContent': {
                            'tweet_results': {
                              'result': {
                                'rest_id': '5',
                                'legacy': {'full_text': 'short'},
                                'note_tweet': {
                                  'note_tweet_results': {
                                    'result': {'text': 'long text'},
                                  },
                                },
                              },
                            },
                          },
                        },
                      },
                    ],
                  },
                ],
              },
            },
          },
        },
      });
      expect(page.tweets.single.text, 'long text');
    });
  });

  group('文件命名与地址处理', () {
    test('清理文件名', () {
      expect(sanitizeFileName('a/b:c*?"<>|d'), 'a_b_c______d');
      expect(sanitizeFileName('  .hello.  '), 'hello');
      expect(
        sanitizeFileName(List.filled(100, 'x').join(), maxLength: 10),
        List.filled(10, 'x').join(),
      );    });

    test('生成媒体文件名', () {
      const tweet = XdlTweet(
        id: '123',
        text: 'hello world',
        authorName: 'A',
        screenName: 'a',
      );
      const media = XdlMedia(index: 2, kind: XdlMediaKind.photo, url: 'x');
      expect(buildMediaFileName(tweet, media, 'jpg'), 'hello world_123_2.jpg');

      const empty = XdlTweet(
        id: '456',
        text: '',
        authorName: 'A',
        screenName: 'a',
      );
      expect(buildMediaFileName(empty, media, 'mp4'), '456_2.mp4');
    });

    test('图片地址追加原图参数', () {
      expect(
        photoDownloadUrl('https://pbs.twimg.com/media/a.jpg'),
        'https://pbs.twimg.com/media/a.jpg?name=4096x4096',
      );
      expect(
        photoDownloadUrl('https://pbs.twimg.com/media/a.jpg?name=small'),
        'https://pbs.twimg.com/media/a.jpg?name=small',
      );
      expect(
        thumbnailUrl('https://pbs.twimg.com/media/a.jpg'),
        'https://pbs.twimg.com/media/a.jpg?name=small',
      );
    });

    test('推断扩展名', () {
      const photo = XdlMedia(index: 1, kind: XdlMediaKind.photo, url: 'x');
      const video = XdlMedia(index: 1, kind: XdlMediaKind.video, url: 'x');
      expect(mediaExtension(photo, 'https://pbs.twimg.com/a.jpg?name=orig'), 'jpg');
      expect(mediaExtension(video, 'https://video.twimg.com/a.mp4?a=1'), 'mp4');
      expect(mediaExtension(video, 'https://video.twimg.com/playlist.m3u8'), 'mp4');
    });
  });

  group('页面初始化异常处理', () {
    const prefsChannel = MethodChannel('plugins.flutter.io/shared_preferences');
    const secureChannel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );

    setUp(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      // 安全存储读取回空值，使其继续走 SharedPreferences 迁移路径。
      messenger.setMockMethodCallHandler(secureChannel, (call) async => null);
      // 让 SharedPreferences 抛异常，模拟平台插件不可用导致初始化失败。
      messenger.setMockMethodCallHandler(
        prefsChannel,
        (call) async => throw PlatformException(code: 'unavailable'),
      );
    });

    tearDown(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(secureChannel, null);
      messenger.setMockMethodCallHandler(prefsChannel, null);
    });

    testWidgets('初始化失败时结束加载并展示重试入口', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const XdlPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('初始化失败'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '重试'), findsOneWidget);

      // 初始化失败会写入错误日志，写盘由合并窗口触发，结束前清掉挂起的定时器。
      await ErrorLog.instance.flush();
    });
  });

  group('归档历史水位线', () {
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    const credentials = XdlCredentials(authToken: 'a', ct0: 'b');
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('xdl_archive_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathChannel, (call) async => tempDir.path);
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathChannel, null);
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {
        // Windows 偶发句柄占用，忽略临时目录清理失败。
      }
    });

    Future<XdlArchiveResult> runArchive(
      XdlClient client, {
      int maxPages = 20,
    }) {
      return XdlArchiver(
        client: client,
        downloader: _FakeXdlDownloader(client),
      ).run(
        input: 'alice',
        credentials: credentials,
        maxPages: maxPages,
      );
    }

    test('达到页数上限退出时不推进历史水位线', () async {
      final client = _FakeXdlClient({
        null: XdlMediaPage(tweets: [_tweet('300')], nextCursor: 'next'),
      });

      final result = await runArchive(client, maxPages: 1);

      expect(result.downloaded, 1);
      expect(result.cancelled, isFalse);
      final state = await XdlArchiveStore.load('alice');
      expect(state.isDone('300', 1), isTrue);
      expect(state.lastMaxId, isNull);
    });

    test('时间线到底时推进历史水位线', () async {
      final client = _FakeXdlClient({
        null: XdlMediaPage(tweets: [_tweet('300')]),
      });

      await runArchive(client);

      final state = await XdlArchiveStore.load('alice');
      expect(state.lastMaxId, '300');
    });

    test('命中历史水位线时仍推进到最新推文', () async {
      await XdlArchiveStore.save('alice', XdlArchiveState(lastMaxId: '100'));
      final client = _FakeXdlClient({
        null: XdlMediaPage(
          tweets: [_tweet('300'), _tweet('100')],
          nextCursor: 'more',
        ),
      });

      final result = await runArchive(client);

      expect(result.downloaded, 1);
      final state = await XdlArchiveStore.load('alice');
      expect(state.lastMaxId, '300');
    });

    test('清除进度按用户名生效，缺失时返回 false', () async {
      await XdlArchiveStore.save('Alice', XdlArchiveState(lastMaxId: '100'));

      expect(await XdlArchiveStore.clear('alice'), isTrue);
      expect((await XdlArchiveStore.load('Alice')).lastMaxId, isNull);
      expect(await XdlArchiveStore.clear('alice'), isFalse);
    });

    testWidgets('输入数字用户 ID 时按真实用户名清除进度', (tester) async {
      await tester.runAsync(
        () => XdlArchiveStore.save('alice', XdlArchiveState(lastMaxId: '100')),
      );
      final client = _FakeXdlClient({});
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(
            body: XdlUserTab(
              client: client,
              downloader: _FakeXdlDownloader(client),
              credentials: credentials,
              onConfigureAccount: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '12345');
      await tester.tap(find.text('清除归档进度'));
      // 进度文件使用真实 I/O，交替刷新界面与真实事件循环直到流程结束。
      for (var i = 0; i < 20; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pumpAndSettle();

      final state = await tester.runAsync(
        () => XdlArchiveStore.load('alice'),
      );
      expect(state?.lastMaxId, isNull);
      // 成功清除后不再弹出提示条，界面结果即反馈。
      expect(find.text('归档进度已清除'), findsNothing);
    });
  });
}

XdlTweet _tweet(String id) {
  return XdlTweet(
    id: id,
    text: 'tweet $id',
    authorName: 'Alice',
    screenName: 'alice',
    media: const [
      XdlMedia(index: 1, kind: XdlMediaKind.photo, url: 'https://pbs.twimg.com/a.jpg'),
    ],
  );
}

class _FakeXdlClient extends XdlClient {
  _FakeXdlClient(this.pages) : super(proxy: null);

  final Map<String?, XdlMediaPage> pages;

  @override
  Future<XdlUser> fetchUser(
    String input, {
    required XdlCredentials credentials,
  }) async {
    return const XdlUser(id: '1', screenName: 'alice', name: 'Alice');
  }

  @override
  Future<XdlMediaPage> fetchUserMedia({
    required String userId,
    required XdlCredentials credentials,
    String? cursor,
  }) async {
    return pages[cursor] ?? const XdlMediaPage(tweets: []);
  }
}

class _FakeXdlDownloader extends XdlDownloader {
  _FakeXdlDownloader(super.client);

  @override
  Future<XdlSavedMedia> download(
    XdlTweet tweet,
    XdlMedia media, {
    void Function(int received, int? total)? onProgress,
  }) async {
    return const XdlSavedMedia(location: '/tmp/xdl', displayName: 'xdl');
  }
}
