import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flupix/core/bili/bili_client.dart';
import 'package:flupix/core/bili/bili_exceptions.dart';
import 'package:flupix/core/bili/bili_url.dart';

void main() {
  group('B 站链接解析', () {
    test('解析纯 BV 号与 av 号', () {
      final bv = parseBiliVideoRef('BV1xx411c7mD');
      expect(bv.bvid, 'BV1xx411c7mD');
      expect(bv.aid, isNull);
      expect(bv.page, isNull);
      expect(bv.isShort, isFalse);
      expect(bv.hasId, isTrue);

      final av = parseBiliVideoRef('av170001');
      expect(av.aid, 170001);
      expect(av.bvid, isNull);
      expect(parseBiliVideoRef('AV170001').aid, 170001);
      expect(parseBiliVideoRef(' bv1xx411c7mD ').bvid, 'BV1xx411c7mD');
    });

    test('解析完整链接与分 P', () {
      final ref = parseBiliVideoRef(
        'https://www.bilibili.com/video/BV1xx411c7mD/?spm_id_from=333.999&p=2',
      );
      expect(ref.bvid, 'BV1xx411c7mD');
      expect(ref.page, 2);

      final mobile = parseBiliVideoRef(
        'https://m.bilibili.com/video/av170001?p=3',
      );
      expect(mobile.aid, 170001);
      expect(mobile.page, 3);

      expect(
        parseBiliVideoRef('bilibili.com/video/BV1xx411c7mD').bvid,
        'BV1xx411c7mD',
      );
      expect(
        parseBiliVideoRef(
          '【分享】https://www.bilibili.com/video/BV1xx411c7mD?p=1 好看',
        ).bvid,
        'BV1xx411c7mD',
      );
      expect(parseBiliVideoRef('【标题】BV1xx411c7mD').bvid, 'BV1xx411c7mD');
    });

    test('解析 bvid 查询参数', () {
      final ref = parseBiliVideoRef(
        'https://www.bilibili.com/?bvid=BV1xx411c7mD&p=4',
      );
      expect(ref.bvid, 'BV1xx411c7mD');
      expect(ref.page, 4);

      expect(
        parseBiliVideoRef(
          'https://www.bilibili.com/video/BV1xx411c7mD?bvid=BV1xx411c7mD',
        ).bvid,
        'BV1xx411c7mD',
      );
      expect(
        parseBiliVideoRef('https://www.bilibili.com/?aid=170001').aid,
        170001,
      );
    });

    test('解析 b23.tv 短链返回 short 标记', () {
      final ref = parseBiliVideoRef('https://b23.tv/abc123');
      expect(ref.isShort, isTrue);
      expect(ref.shortUri?.toString(), 'https://b23.tv/abc123');
      expect(ref.hasId, isFalse);

      expect(parseBiliVideoRef('b23.tv/abc123').isShort, isTrue);
      expect(parseBiliVideoRef('【B站】https://b23.tv/abc123').isShort, isTrue);
      expect(
        parseBiliVideoRef('https://b23.tv/BV1xx411c7mD').bvid,
        'BV1xx411c7mD',
      );
    });

    test('非法输入抛出 invalidInput', () {
      const cases = [
        '',
        '   ',
        'hello',
        'https://example.com/video/BV1xx411c7mD',
        'https://www.bilibili.com.evil.com/video/BV1xx411c7mD',
        'https://www.bilibili.com/video/BV123',
        'https://www.bilibili.com/space/123',
        'https://b23.tv/',
        'av',
      ];
      for (final input in cases) {
        expect(
          () => parseBiliVideoRef(input),
          throwsA(
            isA<BiliException>().having(
              (error) => error.type,
              'type',
              BiliErrorType.invalidInput,
            ),
          ),
          reason: '输入：$input',
        );
      }
    });

    test('短链通过 GET 重定向解析为最终视频地址', () async {
      final requests = <Uri>[];
      final client = BiliClient(
        httpClient: MockClient((request) async {
          requests.add(request.url);
          if (request.url.host == 'b23.tv') {
            return http.Response(
              '',
              302,
              headers: {
                'location':
                    'https://www.bilibili.com/video/BV1xx411c7mD?p=2',
              },
            );
          }
          return http.Response('', 200);
        }),
      );
      final ref = await resolveShortLink(
        client,
        Uri.parse('https://b23.tv/abc123'),
      );
      expect(requests.first.toString(), 'https://b23.tv/abc123');
      expect(requests.last.host, 'www.bilibili.com');
      expect(ref.bvid, 'BV1xx411c7mD');
      expect(ref.page, 2);
      client.close();
    });

    test('短链未跳转时抛出 invalidInput', () async {
      final client = BiliClient(
        httpClient: MockClient((request) async => http.Response('', 200)),
      );
      await expectLater(
        resolveShortLink(client, Uri.parse('https://b23.tv/abc123')),
        throwsA(
          isA<BiliException>().having(
            (error) => error.type,
            'type',
            BiliErrorType.invalidInput,
          ),
        ),
      );
      client.close();
    });
  });
}
