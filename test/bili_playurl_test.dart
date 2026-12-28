import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flupix/core/bili/bili_client.dart';
import 'package:flupix/core/bili/bili_models.dart';
import 'package:flupix/core/bili/bili_playurl.dart';

Map<String, dynamic> _sampleResponse({bool withSupportFormats = true}) {
  final videos = <Map<String, dynamic>>[
    {
      'id': 80,
      'baseUrl': 'https://cdn/v80_avc.m4s',
      'backupUrl': ['https://backup/v80_avc.m4s'],
      'bandwidth': 2000000,
      'mimeType': 'video/mp4',
      'codecs': 'avc1.640032',
      'width': 1920,
      'height': 1080,
      'frameRate': '16000/671',
      'codecid': 7,
    },
    {
      'id': 80,
      'baseUrl': 'https://cdn/v80_hevc.m4s',
      'bandwidth': 1500000,
      'mimeType': 'video/mp4',
      'codecs': 'hev1.1.6.L120.90',
      'width': 1920,
      'height': 1080,
      'frameRate': '25',
      'codecid': 12,
    },
    {
      'id': 80,
      'baseUrl': 'https://cdn/v80_av1.m4s',
      'bandwidth': 1200000,
      'mimeType': 'video/mp4',
      'codecs': 'av01.0.05M.08',
      'width': 1920,
      'height': 1080,
      'frameRate': 25,
      'codecid': 13,
    },
    {
      'id': 64,
      'baseUrl': '',
      'backup_url': ['', 'https://backup/v64_avc.m4s'],
      'bandwidth': 1000000,
      'mimeType': 'video/mp4',
      'codecs': 'avc1.64001F',
      'width': 1280,
      'height': 720,
      'frameRate': '25',
      'codecid': 7,
    },
    {
      'id': 32,
      'base_url': 'https://cdn/v32_avc.m4s',
      'backup_url': ['https://backup/v32_avc.m4s'],
      'bandwidth': 500000,
      'mimeType': 'video/mp4',
      'codecs': 'avc1.4D401E',
      'width': 854,
      'height': 480,
      'frameRate': '25',
      'codecid': 7,
    },
  ];
  final audios = <Map<String, dynamic>>[
    {
      'id': 30280,
      'baseUrl': 'https://cdn/a30280.m4s',
      'backupUrl': ['https://backup/a30280.m4s'],
      'bandwidth': 192000,
      'codecs': 'mp4a.40.2',
      'mimeType': 'audio/mp4',
    },
    {
      'id': 30232,
      'baseUrl': 'https://cdn/a30232.m4s',
      'bandwidth': 132000,
      'codecs': 'mp4a.40.2',
      'mimeType': 'audio/mp4',
    },
    {
      'id': 30216,
      'baseUrl': 'https://cdn/a30216.m4s',
      'bandwidth': 64000,
      'codecs': 'mp4a.40.2',
      'mimeType': 'audio/mp4',
    },
  ];
  final formats = <Map<String, dynamic>>[
    {
      'quality': 120,
      'new_description': '4K 超清',
      'display_desc': '4K',
    },
    {
      'quality': 116,
      'new_description': '1080P60 高帧率',
      'display_desc': '1080P60',
    },
    {
      'quality': 80,
      'new_description': '1080P 高清',
      'display_desc': '1080P',
    },
    {
      'quality': 64,
      'new_description': '720P 高清',
      'display_desc': '720P',
    },
    {
      'quality': 32,
      'new_description': '480P 清晰',
      'display_desc': '480P',
    },
  ];
  final dash = <String, dynamic>{
    'duration': 100,
    'minBufferTime': 1.5,
    'video': videos,
    'audio': audios,
    'dolby': {
      'type': 1,
      'audio': [
        {
          'id': 30250,
          'baseUrl': 'https://cdn/a30250.m4s',
          'bandwidth': 448000,
          'codecs': 'ec-3',
          'mimeType': 'audio/mp4',
        },
      ],
    },
    'flac': {
      'display': true,
      'audio': {
        'id': 30251,
        'baseUrl': 'https://cdn/a30251.m4s',
        'bandwidth': 900000,
        'codecs': 'fLaC',
        'mimeType': 'audio/mp4',
      },
    },
  };
  return {
    'code': 0,
    'data': {
      'quality': 80,
      'timelength': 100000,
      'support_formats': withSupportFormats ? formats : null,
      'dash': dash,
    },
  };
}

Map<String, dynamic> _patchResponse() {
  return {
    'code': 0,
    'data': {
      'support_formats': [
        {
          'quality': 116,
          'new_description': '1080P60 高帧率',
          'display_desc': '1080P60',
        },
        {
          'quality': 80,
          'new_description': '1080P 高清',
          'display_desc': '1080P',
        },
      ],
      'dash': {
        'duration': 100,
        'video': [
          {
            'id': 116,
            'baseUrl': 'https://cdn/v116_hevc.m4s',
            'bandwidth': 3000000,
            'mimeType': 'video/mp4',
            'codecs': 'hev1.1.6.L120.90',
            'width': 1920,
            'height': 1080,
            'frameRate': '60',
            'codecid': 12,
          },
        ],
      },
    },
  };
}

void main() {
  group('playurl 解析', () {
    test('以 support_formats 为准并过滤超出实际可用画质的档位', () {
      final info = parsePlayInfo(_sampleResponse());
      expect(
        info.availableQualities.map((quality) => quality.qn).toList(),
        [80, 64, 32],
      );
      expect(info.availableQualities.first.description, '1080P 高清');
      expect(info.availableQualities.last.description, '480P 清晰');
      expect(info.duration, 100);
      expect(info.videoStreams, hasLength(5));
      expect(info.audioStreams, hasLength(3));
    });

    test('support_formats 缺失时回退 dash.video 生成画质列表', () {
      final info = parsePlayInfo(_sampleResponse(withSupportFormats: false));
      expect(
        info.availableQualities.map((quality) => quality.qn).toList(),
        [80, 64, 32],
      );
      expect(
        info.availableQualities.first.description,
        biliQualityName(80),
      );
    });

    test('解析编码、帧率、杜比与 FLAC 音频', () {
      final info = parsePlayInfo(_sampleResponse());
      final avc = info.videoStreams.firstWhere(
        (stream) => stream.qn == 80 && stream.codecid == 7,
      );
      expect(avc.codec, BiliCodec.avc);
      expect(avc.width, 1920);
      expect(avc.height, 1080);
      expect(avc.frameRate, closeTo(16000 / 671, 1e-6));
      expect(avc.codecs, 'avc1.640032');
      expect(avc.mimeType, 'video/mp4');

      expect(info.dolbyAudio?.id, 30250);
      expect(info.dolbyAudio?.codecs, 'ec-3');
      expect(info.dolbyAudio?.bandwidth, 448000);
      expect(info.flacAudio?.id, 30251);
      expect(info.flacAudio?.codecs, 'fLaC');
      expect(info.allAudioStreams, hasLength(5));
    });

    test('dolby.audio 为对象时同样可以解析', () {
      final json = _sampleResponse();
      final data = json['data'] as Map<String, dynamic>;
      final dash = data['dash'] as Map<String, dynamic>;
      dash['dolby'] = {
        'type': 1,
        'audio': {
          'id': 30250,
          'baseUrl': 'https://cdn/a30250_obj.m4s',
          'bandwidth': 448000,
          'codecs': 'ec-3',
        },
      };
      final info = parsePlayInfo(json);
      expect(info.dolbyAudio?.url, 'https://cdn/a30250_obj.m4s');
      expect(info.dolbyAudio?.id, 30250);
    });
  });

  group('流选择', () {
    test('默认选择最高画质、AVC 编码与普通音频最高码率', () {
      final info = parsePlayInfo(_sampleResponse());
      final selection = selectStreams(info);
      expect(selection.video.qn, 80);
      expect(selection.video.codec, BiliCodec.avc);
      expect(selection.video.url, 'https://cdn/v80_avc.m4s');
      expect(selection.codec, BiliCodec.avc);
      expect(selection.quality.qn, 80);
      expect(selection.audio.id, 30280);
      expect(selection.audio.url, 'https://cdn/a30280.m4s');
      expect(selection.hasFallback, isFalse);

      expect(info.selectedVideo?.codec, BiliCodec.avc);
      expect(info.selectedAudio?.id, 30280);
    });

    test('指定编码可用时直接使用', () {
      final info = parsePlayInfo(_sampleResponse());
      final hevc = selectStreams(info, qn: 80, codec: BiliCodec.hevc);
      expect(hevc.video.codec, BiliCodec.hevc);
      expect(hevc.codec, BiliCodec.hevc);
      expect(hevc.codecFellBack, isFalse);
      expect(hevc.qualityFellBack, isFalse);

      final av1 = selectStreams(info, qn: 80, codec: BiliCodec.av1);
      expect(av1.video.codec, BiliCodec.av1);
      expect(av1.codecFellBack, isFalse);
    });

    test('指定编码缺失时按优先级回退并记录差异', () {
      final info = parsePlayInfo(_sampleResponse());
      final selection = selectStreams(
        info,
        qn: 64,
        codec: BiliCodec.hevc,
      );
      expect(selection.video.qn, 64);
      expect(selection.video.codec, BiliCodec.avc);
      expect(selection.quality.qn, 64);
      expect(selection.requestedCodec, BiliCodec.hevc);
      expect(selection.codecFellBack, isTrue);
      expect(selection.qualityFellBack, isFalse);
      expect(selection.hasFallback, isTrue);
    });

    test('指定画质缺失时回退到可用画质', () {
      final info = parsePlayInfo(_sampleResponse());
      final selection = selectStreams(
        info,
        qn: 116,
        codec: BiliCodec.avc,
      );
      expect(selection.video.qn, 80);
      expect(selection.quality.qn, 80);
      expect(selection.requestedQn, 116);
      expect(selection.qualityFellBack, isTrue);
      expect(selection.codecFellBack, isFalse);
    });

    test('指定音频流可用时使用并支持杜比 / FLAC', () {
      final info = parsePlayInfo(_sampleResponse());
      expect(selectStreams(info, audioId: 30216).audio.id, 30216);
      expect(selectStreams(info, audioId: 30216).audioFellBack, isFalse);

      final flac = selectStreams(info, audioId: 30251);
      expect(flac.audio.id, 30251);
      expect(flac.audio.isFlac, isTrue);

      final dolby = selectStreams(info, audioId: 30250);
      expect(dolby.audio.id, 30250);
      expect(dolby.audio.isDolby, isTrue);
    });

    test('指定音频流缺失时回退默认音频', () {
      final info = parsePlayInfo(_sampleResponse());
      final selection = selectStreams(info, audioId: 99999);
      expect(selection.audio.id, 30280);
      expect(selection.requestedAudioId, 99999);
      expect(selection.audioFellBack, isTrue);
    });

    test('普通音频缺失时回退杜比或 FLAC', () {
      final json = _sampleResponse();
      final data = json['data'] as Map<String, dynamic>;
      final dash = data['dash'] as Map<String, dynamic>;
      dash['audio'] = <Map<String, dynamic>>[];
      final info = parsePlayInfo(json);
      expect(selectStreams(info).audio.id, 30250);
    });
  });

  group('URL 回退与大小估算', () {
    test('优先 baseUrl/base_url，缺失时取第一个非空 backupUrl', () {
      final info = parsePlayInfo(_sampleResponse());

      final v64 = info.videoStreams.firstWhere(
        (stream) => stream.qn == 64 && stream.codecid == 7,
      );
      expect(v64.url, 'https://backup/v64_avc.m4s');
      expect(v64.backupUrls, ['https://backup/v64_avc.m4s']);

      final v32 = info.videoStreams.firstWhere((stream) => stream.qn == 32);
      expect(v32.url, 'https://cdn/v32_avc.m4s');
      expect(v32.backupUrls, ['https://backup/v32_avc.m4s']);

      const manual = BiliVideoStream(
        qn: 80,
        baseUrl: '',
        backupUrls: ['', 'https://backup/first.m4s', 'https://backup/second.m4s'],
        bandwidth: 1000,
        codecid: 7,
      );
      expect(manual.url, 'https://backup/first.m4s');
    });

    test('按 bandwidth * duration / 8 估算大小', () {
      final info = parsePlayInfo(_sampleResponse());
      final selection = selectStreams(info);
      expect(selection.video.estimateSizeBytes(100), 25000000);
      expect(selection.audio.estimateSizeBytes(100), 2400000);
      expect(selection.estimateSizeBytes(100), 27400000);
      expect(selection.video.estimateSizeBytes(0), 0);
    });
  });

  group('按需补取与合并', () {
    test('缺失画质时按 qn 重新请求并合并', () async {
      final initial = parsePlayInfo(_sampleResponse());
      expect(initial.hasVideoForQuality(116), isFalse);

      final service = _FakePlayUrlService(
        parsePlayInfo(_patchResponse()),
      );
      final selection = await service.selectWithFallback(
        initial,
        bvid: 'BV1xx411c7mD',
        cid: 1001,
        qn: 116,
        codec: BiliCodec.hevc,
      );
      expect(service.fetchCount, 1);
      expect(selection.video.qn, 116);
      expect(selection.video.codec, BiliCodec.hevc);
      expect(selection.video.url, 'https://cdn/v116_hevc.m4s');
      expect(selection.qualityFellBack, isFalse);
      expect(selection.codecFellBack, isFalse);

      // 已存在的流不重复补取。
      final existing = await service.selectWithFallback(
        initial,
        bvid: 'BV1xx411c7mD',
        cid: 1001,
        qn: 80,
        codec: BiliCodec.avc,
      );
      expect(service.fetchCount, 1);
      expect(existing.video.qn, 80);
    });

    test('补取后仍缺失时回退到可用画质与编码', () async {
      final initial = parsePlayInfo(_sampleResponse());
      // 补取仍没有 116 画质，回退到最高的可用画质 80，AV1 流仍可选。
      final service = _FakePlayUrlService(initial);
      final selection = await service.selectWithFallback(
        initial,
        bvid: 'BV1xx411c7mD',
        cid: 1001,
        qn: 116,
        codec: BiliCodec.av1,
      );
      expect(service.fetchCount, 1);
      expect(selection.video.qn, 80);
      expect(selection.video.codec, BiliCodec.av1);
      expect(selection.qualityFellBack, isTrue);
      expect(selection.codecFellBack, isFalse);
      expect(selection.codec, BiliCodec.av1);

      // 补取后 64 画质仍没有 AV1，编码回退到 AVC。
      final codecService = _FakePlayUrlService(initial);
      final codecFallback = await codecService.selectWithFallback(
        initial,
        bvid: 'BV1xx411c7mD',
        cid: 1001,
        qn: 64,
        codec: BiliCodec.av1,
      );
      expect(codecService.fetchCount, 1);
      expect(codecFallback.video.qn, 64);
      expect(codecFallback.video.codec, BiliCodec.avc);
      expect(codecFallback.codecFellBack, isTrue);
      expect(codecFallback.qualityFellBack, isFalse);
      expect(codecFallback.codec, BiliCodec.avc);
    });

    test('mergePlayInfo 合并新流并保留旧流', () {
      final initial = parsePlayInfo(_sampleResponse());
      final patch = parsePlayInfo(_patchResponse());
      final merged = mergePlayInfo(initial, patch);
      expect(merged.videoStreams.any((s) => s.qn == 116), isTrue);
      expect(merged.videoStreams.any((s) => s.qn == 80 && s.codecid == 7), isTrue);
      expect(
        merged.availableQualities.map((q) => q.qn).toList(),
        [116, 80, 64, 32],
      );
      expect(merged.audioStreams, hasLength(3));
    });
  });

  group('请求参数与 WBI 签名', () {
    test('fetch 发送带 WBI 签名的 playurl 请求', () async {
      final captured = <http.Request>[];
      final nav = {
        'code': -101,
        'data': {
          'wbi_img': {
            'img_url':
                'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
            'sub_url':
                'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        },
      };
      final mock = MockClient((request) async {
        captured.add(request);
        if (request.url.path == '/x/web-interface/nav') {
          return _jsonResponse(nav);
        }
        if (request.url.path == '/x/player/wbi/playurl') {
          return _jsonResponse(_sampleResponse());
        }
        return http.Response('{"code":-404,"message":"not found"}', 404);
      });
      final client = BiliClient(httpClient: mock);
      final service = BiliPlayUrlService(client);
      final info = await service.fetch(
        bvid: 'BV1xx411c7mD',
        cid: 1001,
        qn: 80,
        credential: const BiliCredential(
          sessdata: 'sess',
          biliJct: 'jct',
          dedeUserId: '42',
        ),
      );

      expect(info.videoStreams, isNotEmpty);
      final playUrlRequest = captured.firstWhere(
        (request) => request.url.path == '/x/player/wbi/playurl',
      );
      final query = playUrlRequest.url.queryParameters;
      expect(query['bvid'], 'BV1xx411c7mD');
      expect(query['cid'], '1001');
      expect(query['qn'], '80');
      expect(query['fnver'], '0');
      expect(query['fnval'], '4048');
      expect(query['fourk'], '1');
      expect(query['wts'], isNotEmpty);
      expect(query['w_rid'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(playUrlRequest.headers['cookie'], contains('SESSDATA=sess'));
      expect(playUrlRequest.headers['cookie'], contains('bili_jct=jct'));
      expect(playUrlRequest.headers['referer'], BiliClient.referer);
      expect(playUrlRequest.headers['user-agent'], BiliClient.userAgent);
      client.close();
    });
  });
}

http.Response _jsonResponse(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class _FakePlayUrlService extends BiliPlayUrlService {
  _FakePlayUrlService(this.patch)
    : super(
        BiliClient(
          httpClient: MockClient(
            (_) async => http.Response('{"code":-500}', 500),
          ),
        ),
      );

  final BiliPlayInfo patch;
  int fetchCount = 0;

  @override
  Future<BiliPlayInfo> fetch({
    String? bvid,
    int? aid,
    required int cid,
    int qn = BiliPlayUrlService.maxQn,
    BiliCredential? credential,
  }) async {
    fetchCount++;
    return patch;
  }
}
