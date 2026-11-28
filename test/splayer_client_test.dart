import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flupix/core/splayer/splayer_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('normalizeSPlayerBaseUrl', () {
    test('补全协议与默认端口', () {
      expect(
        normalizeSPlayerBaseUrl('127.0.0.1:14558'),
        'http://127.0.0.1:14558',
      );
      expect(
        normalizeSPlayerBaseUrl('192.168.1.5'),
        'http://192.168.1.5:14558',
      );
    });

    test('去掉多余路径与结尾斜杠', () {
      expect(
        normalizeSPlayerBaseUrl('http://127.0.0.1:14558/'),
        'http://127.0.0.1:14558',
      );
      expect(
        normalizeSPlayerBaseUrl('http://127.0.0.1:14558/api/status'),
        'http://127.0.0.1:14558',
      );
      expect(
        normalizeSPlayerBaseUrl('https://demo.local:14558/api'),
        'https://demo.local:14558',
      );
    });

    test('非法或空输入回退到默认地址', () {
      expect(normalizeSPlayerBaseUrl(''), kSPlayerDefaultEndpoint);
      expect(normalizeSPlayerBaseUrl('   '), kSPlayerDefaultEndpoint);
    });
  });

  group('SPlayerClient', () {
    test('解析播放状态', () async {
      final client = SPlayerClient(
        baseUrl: '127.0.0.1:14558',
        client: MockClient((request) async {
          expect(request.url.path, '/api/status');
          return http.Response(
            jsonEncode({
              'state': 'playing',
              'position': 12000,
              'duration': 240000,
              'volume': 0.5,
              'isFinished': false,
              'currentIndex': 3,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final status = await client.fetchStatus();
      expect(status.state, 'playing');
      expect(status.positionMs, 12000);
      expect(status.durationMs, 240000);
      expect(status.volume, 0.5);
      expect(status.currentIndex, 3);
      client.close();
    });

    test('解析当前曲目', () async {
      final client = SPlayerClient(
        baseUrl: 'http://127.0.0.1:14558',
        client: MockClient((request) async {
          expect(request.url.path, '/api/now-playing');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'track': {
                  'id': 't1',
                  'title': '夜曲',
                  'source': 'netease',
                  'duration': 240000,
                  'cover': 'https://example.com/cover.jpg',
                  'artists': [
                    {'name': '周杰伦'},
                    {'name': '方文山'},
                  ],
                  'album': {'name': '十一月的萧邦'},
                },
                'position': 5000,
                'playing': true,
                'state': 'playing',
                'speed': 1,
                'lyricAvailable': true,
                'lyricLineCount': 42,
                'sendTimestamp': 1700000000000,
              }),
            ),
            200,
          );
        }),
      );
      final nowPlaying = await client.fetchNowPlaying();
      expect(nowPlaying.track?.title, '夜曲');
      expect(nowPlaying.track?.artistLabel, '周杰伦 / 方文山');
      expect(nowPlaying.track?.album, '十一月的萧邦');
      expect(nowPlaying.playing, isTrue);
      expect(nowPlaying.lyricLineCount, 42);
      client.close();
    });

    test('无曲目时 track 为 null', () async {
      final client = SPlayerClient(
        baseUrl: '127.0.0.1:14558',
        client: MockClient((_) async {
          return http.Response(
            jsonEncode({
              'track': null,
              'position': 0,
              'playing': false,
              'state': 'idle',
              'speed': 1,
              'lyricAvailable': false,
              'lyricLineCount': 0,
              'sendTimestamp': 0,
            }),
            200,
          );
        }),
      );
      final nowPlaying = await client.fetchNowPlaying();
      expect(nowPlaying.track, isNull);
      expect(nowPlaying.state, 'idle');
      client.close();
    });

    test('控制命令使用 POST 并携带正确参数', () async {
      final requests = <http.Request>[];
      final client = SPlayerClient(
        baseUrl: '127.0.0.1:14558',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"ok":true}', 200);
        }),
      );
      await client.seek(60000);
      await client.setVolume(0.5);
      await client.play();
      expect(requests[0].method, 'POST');
      expect(requests[0].url.path, '/api/seek');
      expect(jsonDecode(requests[0].body), {'positionMs': 60000});
      expect(requests[1].url.path, '/api/volume');
      expect(jsonDecode(requests[1].body), {'volume': 0.5});
      expect(requests[2].url.path, '/api/play');
      client.close();
    });

    test('服务端错误信息映射为 server 异常', () async {
      final client = SPlayerClient(
        baseUrl: '127.0.0.1:14558',
        client: MockClient((_) async {
          return http.Response(
            '{"error":"positionMs (number, >=0) required"}',
            400,
          );
        }),
      );
      expect(
        () => client.seek(-1),
        throwsA(
          isA<SPlayerException>()
              .having((e) => e.kind, 'kind', SPlayerErrorKind.server)
              .having((e) => e.statusCode, 'statusCode', 400)
              .having(
                (e) => e.message,
                'message',
                'positionMs (number, >=0) required',
              ),
        ),
      );
      client.close();
    });

    test('无法解析的响应映射为 format 异常', () async {
      final client = SPlayerClient(
        baseUrl: '127.0.0.1:14558',
        client: MockClient((_) async => http.Response('not json', 200)),
      );
      expect(
        client.fetchStatus,
        throwsA(
          isA<SPlayerException>().having(
            (e) => e.kind,
            'kind',
            SPlayerErrorKind.format,
          ),
        ),
      );
      client.close();
    });
  });
}
