import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flupix/core/bili/bili_client.dart';
import 'package:flupix/core/bili/bili_exceptions.dart';
import 'package:flupix/core/bili/bili_wbi.dart';
import 'package:flupix/core/error_log.dart';

void main() {
  const imgKey = '7cd084941338484aae1ad9425b84077c';
  const subKey = '4932caff0ff746eab6f01bf08b70ac45';

  group('WBI 签名', () {
    test('固定向量生成稳定的 w_rid 且格式合法', () {
      final signed = encWbi(
        {'foo': '114', 'bar': '514', 'zab': '1919810'},
        imgKey,
        subKey,
        timestamp: 1702204169,
      );
      expect(signed['wts'], '1702204169');
      expect(signed['bar'], '514');
      expect(signed['w_rid'], '8f6f2b5b3d485fe1886cec6a0be8c5d4');
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(signed['w_rid']!), isTrue);

      // 重复调用结果稳定。
      final again = encWbi(
        {'foo': '114', 'bar': '514', 'zab': '1919810'},
        imgKey,
        subKey,
        timestamp: 1702204169,
      );
      expect(again['w_rid'], signed['w_rid']);

      // 签名结果可作为合法查询串解析。
      final query = Uri(queryParameters: signed).query;
      final uri = Uri.parse(
        'https://api.bilibili.com/x/player/wbi/playurl?$query',
      );
      expect(uri.queryParameters['w_rid'], signed['w_rid']);
      expect(uri.queryParameters['wts'], '1702204169');
      expect(uri.queryParameters['foo'], '114');
    });

    test('过滤非法字符并正确编码空格', () {
      final signed = encWbi(
        {'keyword': 'hello world !x()', 'page': 1, 'search_type': 'video'},
        imgKey,
        subKey,
        timestamp: 1702204169,
      );
      expect(signed['keyword'], 'hello world x');
      expect(signed['page'], '1');
      expect(signed['w_rid'], '3a48730f17cf1f627ff4a947a29041f9');
    });

    test('mixin key 与预期一致', () {
      expect(getMixinKey(imgKey + subKey), 'ea1db124af3c7062474693fa704f4ff8');
    });

    test('缺失或长度不足的密钥抛出 BiliException 且不越界', () {
      Matcher invalidInput() => throwsA(
        isA<BiliException>()
            .having((error) => error.type, 'type', BiliErrorType.invalidInput)
            .having((error) => error.message, 'message', isNotEmpty),
      );
      expect(() => encWbi({'a': '1'}, '', subKey), invalidInput());
      expect(() => encWbi({'a': '1'}, imgKey, '   '), invalidInput());
      expect(() => encWbi({'a': '1'}, imgKey, 'short'), invalidInput());
      expect(() => encWbi({'a': '1'}, '1' * 31, '2' * 32), invalidInput());
      expect(() => getMixinKey('abc'), invalidInput());
    });

    test('从 nav 响应提取 img_key 与 sub_key', () {
      final keys = parseWbiKeysFromNav({
        'code': -101,
        'data': {
          'wbi_img': {
            'img_url': 'https://i0.hdslb.com/bfs/wbi/$imgKey.png',
            'sub_url': 'https://i0.hdslb.com/bfs/wbi/$subKey.png',
          },
        },
      });
      expect(keys?.imgKey, imgKey);
      expect(keys?.subKey, subKey);
      expect(parseWbiKeysFromNav({'code': 0, 'data': {}}), isNull);
    });
  });

  group('BiliClient 密钥管理', () {
    Map<String, dynamic> navJson() => {
      'code': -101,
      'message': 'not login',
      'data': {
        'wbi_img': {
          'img_url': 'https://i0.hdslb.com/bfs/wbi/$imgKey.png',
          'sub_url': 'https://i0.hdslb.com/bfs/wbi/$subKey.png',
        },
      },
    };

    http.Response jsonResponse(Object body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

    test('ensureWbiKeys 惰性补取并缓存到内存', () async {
      var navRequests = 0;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          navRequests++;
          return jsonResponse(navJson());
        }
        return http.Response('{"code":-404}', 404);
      });
      final client = BiliClient(httpClient: mock);
      expect(client.wbiKeys, isNull);

      final first = await client.ensureWbiKeys();
      expect(first.imgKey, imgKey);
      expect(first.subKey, subKey);
      expect(client.wbiKeys?.imgKey, imgKey);

      final second = await client.ensureWbiKeys();
      expect(identical(first, second), isTrue);
      expect(navRequests, 1);
      client.close();
    });

    test('补取失败抛出可读异常并退避', () async {
      var navRequests = 0;
      final mock = MockClient((request) async {
        navRequests++;
        return http.Response('not json', 200);
      });
      final client = BiliClient(httpClient: mock);

      await expectLater(
        client.ensureWbiKeys(),
        throwsA(
          isA<BiliException>()
              .having((error) => error.message, 'message', isNotEmpty)
              .having(
                (error) => error.type,
                'type',
                BiliErrorType.invalidResponse,
              ),
        ),
      );
      // 退避期内不再重复请求，仍返回可读异常。
      await expectLater(
        client.ensureWbiKeys(),
        throwsA(isA<BiliException>()),
      );
      expect(navRequests, 1);

      client.close();
      await ErrorLog.instance.flush();
    });

    test('getWbiJson 自动补取密钥并附加可验证的签名', () async {
      Uri? captured;
      final mock = MockClient((request) async {
        if (request.url.path == '/x/web-interface/nav') {
          return jsonResponse(navJson());
        }
        captured = request.url;
        return jsonResponse({'code': 0, 'data': {'ok': true}});
      });
      final client = BiliClient(httpClient: mock);
      final json = await client.getWbiJson(
        '/x/test',
        params: {'bvid': 'BV1xx411c7mD', 'cid': 1001, 'empty': ''},
      );
      expect(json['code'], 0);

      final query = captured!.queryParameters;
      expect(query['w_rid'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(captured!.query, contains('empty='));
      final wts = int.parse(query['wts']!);
      final expected = encWbi(
        {'bvid': 'BV1xx411c7mD', 'cid': '1001', 'empty': ''},
        imgKey,
        subKey,
        timestamp: wts,
      );
      expect(query['w_rid'], expected['w_rid']);
      client.close();
    });
  });
}
