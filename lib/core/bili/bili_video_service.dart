// 视频详情接口调用与解析。

import 'bili_client.dart';
import 'bili_exceptions.dart';
import 'bili_models.dart';
import 'bili_url.dart';

class BiliVideoService {
  BiliVideoService(this.client);

  final BiliClient client;

  static const String viewPath = '/x/web-interface/view';

  /// 获取视频详情；短链会先展开再查询。
  Future<BiliVideoInfo> fetchVideo(
    BiliVideoRef ref, {
    BiliCredential? credential,
  }) async {
    var target = ref;
    if (!target.hasId && target.shortUri != null) {
      target = await resolveShortLink(client, target.shortUri!);
    }
    final hasBvid = target.bvid != null && target.bvid!.trim().isNotEmpty;
    if (!hasBvid && (target.aid == null || target.aid! <= 0)) {
      throw BiliException(
        BiliErrorType.invalidInput,
        message: '无效的 B 站视频链接或编号',
      );
    }
    final params = <String, dynamic>{
      if (hasBvid) 'bvid': target.bvid!.trim() else 'aid': target.aid,
    };
    final json = await client.getJson(
      viewPath,
      params: params,
      credential: credential,
    );
    return parseVideoInfo(json);
  }
}

/// 解析 `/x/web-interface/view` 响应。
BiliVideoInfo parseVideoInfo(Map<String, dynamic> json) {
  final rawCode = json['code'];
  if (rawCode != null) {
    final code = rawCode is int ? rawCode : int.tryParse('$rawCode');
    if (code != null && code != 0) {
      final rawMessage = json['message'];
      throw BiliException.fromApiCode(
        code,
        apiMessage: rawMessage is String ? rawMessage : null,
      );
    }
  }
  final dataRaw = json['data'];
  if (dataRaw is! Map) {
    throw BiliException(
      BiliErrorType.invalidResponse,
      message: '视频详情接口未返回数据',
    );
  }
  final data = Map<String, dynamic>.from(dataRaw);
  final bvid = _stringValue(data['bvid']);
  final aid = _intValue(data['aid']);
  final title = _stringValue(data['title']);
  final duration = _intValue(data['duration']);
  final ownerRaw = data['owner'];
  final ownerName = ownerRaw is Map ? _stringValue(ownerRaw['name']) : '';
  final coverUrl = _normalizeCoverUrl(_stringValue(data['pic']));

  final pages = <BiliPage>[];
  final rawPages = data['pages'];
  if (rawPages is List) {
    for (final item in rawPages) {
      if (item is! Map) continue;
      final cid = _intValue(item['cid']);
      if (cid <= 0) continue;
      final pageNumber = _intValue(item['page']);
      pages.add(
        BiliPage(
          cid: cid,
          page: pageNumber > 0 ? pageNumber : pages.length + 1,
          part: _stringValue(item['part']),
          duration: _intValue(item['duration']),
        ),
      );
    }
  }
  if (pages.isEmpty) {
    final fallbackCid = _intValue(data['cid']);
    if (fallbackCid > 0) {
      pages.add(
        BiliPage(
          cid: fallbackCid,
          page: 1,
          part: title,
          duration: duration,
        ),
      );
    } else {
      throw BiliException(
        BiliErrorType.invalidResponse,
        message: '视频没有可用的分 P 信息',
      );
    }
  }
  if (bvid.isEmpty && aid <= 0) {
    throw BiliException(
      BiliErrorType.invalidResponse,
      message: '视频详情缺少必要的视频标识',
    );
  }
  return BiliVideoInfo(
    bvid: bvid,
    aid: aid,
    title: title.isEmpty ? bvid : title,
    ownerName: ownerName,
    duration: duration,
    coverUrl: coverUrl,
    pages: List.unmodifiable(pages),
  );
}

int _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

String _stringValue(Object? value) => value == null ? '' : '$value'.trim();

String _normalizeCoverUrl(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '';
  if (value.startsWith('//')) return 'https:$value';
  if (value.startsWith('http://')) {
    return 'https://${value.substring(7)}';
  }
  return value;
}
