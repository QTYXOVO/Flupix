// B 站视频链接与编号解析。

import 'bili_client.dart';
import 'bili_exceptions.dart';
import 'bili_models.dart';

final RegExp _wholeBvPattern = RegExp(r'^[Bb][Vv][0-9A-Za-z]{10}$');
final RegExp _wholeAvPattern = RegExp(r'^[Aa][Vv](\d{1,20})$');
final RegExp _bvTokenPattern = RegExp(
  r'(?<![0-9A-Za-z])[Bb][Vv][0-9A-Za-z]{10}(?![0-9A-Za-z])',
);
final RegExp _avTokenPattern = RegExp(
  r'(?<![0-9A-Za-z])[Aa][Vv](\d{1,20})(?![0-9A-Za-z])',
);
final RegExp _urlPattern = RegExp(
  r'''(?:https?://)?(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}(?::\d+)?(?:/[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]*)?''',
  caseSensitive: false,
);

/// 解析 BV 号、av 号、B 站视频链接、含 bvid 查询参数的链接以及 b23.tv 短链。
///
/// 短链仅返回 [BiliVideoRef.shortUri] 标记，需再调用 [resolveShortLink] 展开。
/// 非法输入抛出 [BiliException]（invalidInput）。
BiliVideoRef parseBiliVideoRef(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) {
    throw BiliException(
      BiliErrorType.invalidInput,
      message: '请输入 B 站视频链接或 BV/av 号',
    );
  }

  final bvid = _matchWholeBv(trimmed);
  if (bvid != null) return BiliVideoRef(bvid: bvid);
  final aid = _matchWholeAv(trimmed);
  if (aid != null) return BiliVideoRef(aid: aid);

  final urlSpans = <List<int>>[];
  for (final match in _urlPattern.allMatches(trimmed)) {
    final raw = _trimUrl(match.group(0)!);
    urlSpans.add([match.start, match.end]);
    final uri = _tryNormalizeUri(raw);
    if (uri == null) continue;
    final ref = _parseUriRef(uri);
    if (ref != null) return ref;
  }

  // 仅从链接以外的文本中提取 BV/av 号，避免把外站链接里的编号误判为 B 站视频。
  final residual = _removeSpans(trimmed, urlSpans);
  final bvMatch = _bvTokenPattern.firstMatch(residual);
  if (bvMatch != null) {
    return BiliVideoRef(bvid: _normalizeBvid(bvMatch.group(0)!));
  }
  final avMatch = _avTokenPattern.firstMatch(residual);
  if (avMatch != null) {
    final parsed = int.tryParse(avMatch.group(1)!);
    if (parsed != null && parsed > 0) return BiliVideoRef(aid: parsed);
  }

  throw BiliException(
    BiliErrorType.invalidInput,
    message: '无法识别的 B 站视频链接或编号',
  );
}

/// 通过 GET 跟随重定向展开 b23.tv 短链，并解析最终视频地址。
Future<BiliVideoRef> resolveShortLink(BiliClient client, Uri shortUri) async {
  var current = shortUri;
  for (var attempt = 0; attempt < 3; attempt++) {
    final resolved = await client.resolveRedirect(current);
    final ref = parseBiliVideoRef(resolved.toString());
    if (!ref.isShort) return ref;
    if (resolved.toString() == current.toString()) break;
    current = ref.shortUri!;
  }
  throw BiliException(
    BiliErrorType.invalidInput,
    message: '短链未能跳转到有效的 B 站视频地址',
    detail: shortUri.path,
  );
}

BiliVideoRef? _parseUriRef(Uri uri) {
  final host = uri.host.toLowerCase();
  final isBili = host == 'bilibili.com' || host.endsWith('.bilibili.com');
  final isShort =
      host == 'b23.tv' ||
      host == 'www.b23.tv' ||
      host == 'bili2233.cn' ||
      host == 'www.bili2233.cn';
  if (!isBili && !isShort) return null;

  final segments = uri.pathSegments
      .where((segment) => segment.isNotEmpty)
      .toList();
  int? page;
  final pageRaw = uri.queryParameters['p']?.trim();
  if (pageRaw != null && pageRaw.isNotEmpty) {
    final parsed = int.tryParse(pageRaw);
    if (parsed != null && parsed > 0) page = parsed;
  }

  String? bvid;
  int? aid;
  if (segments.length >= 2 && segments[0].toLowerCase() == 'video') {
    bvid = _matchWholeBv(segments[1]);
    if (bvid == null) aid = _matchWholeAv(segments[1]);
  }

  if (isShort && bvid == null && aid == null && segments.isNotEmpty) {
    bvid = _matchWholeBv(segments.first);
    if (bvid == null) aid = _matchWholeAv(segments.first);
  }

  if (bvid == null && aid == null) {
    final queryBv = uri.queryParameters['bvid']?.trim();
    if (queryBv != null && queryBv.isNotEmpty) {
      bvid = _matchWholeBv(queryBv);
    }
    if (bvid == null) {
      final queryAid = uri.queryParameters['aid']?.trim();
      if (queryAid != null && queryAid.isNotEmpty) {
        final parsed = int.tryParse(queryAid);
        if (parsed != null && parsed > 0) {
          aid = parsed;
        } else {
          aid = _matchWholeAv('av$queryAid');
        }
      }
    }
  }

  if (bvid != null || aid != null) {
    return BiliVideoRef(bvid: bvid, aid: aid, page: page);
  }
  if (isShort && segments.isNotEmpty) {
    return BiliVideoRef(shortUri: uri);
  }
  return null;
}

String _normalizeBvid(String value) => 'BV${value.substring(2)}';

String? _matchWholeBv(String value) {
  final trimmed = value.trim();
  if (!_wholeBvPattern.hasMatch(trimmed)) return null;
  return _normalizeBvid(trimmed);
}

int? _matchWholeAv(String value) {
  final match = _wholeAvPattern.firstMatch(value.trim());
  if (match == null) return null;
  final aid = int.tryParse(match.group(1)!);
  return aid != null && aid > 0 ? aid : null;
}

Uri? _tryNormalizeUri(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final lower = text.toLowerCase();
  final full = lower.startsWith('http://') || lower.startsWith('https://')
      ? text
      : 'https://$text';
  final uri = Uri.tryParse(full);
  if (uri == null || uri.host.isEmpty) return null;
  return uri;
}

String _trimUrl(String value) {
  var result = value;
  const trailing = ',;)]}\'"';
  while (result.isNotEmpty && trailing.contains(result[result.length - 1])) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

String _removeSpans(String source, List<List<int>> spans) {
  if (spans.isEmpty) return source;
  final buffer = StringBuffer();
  var cursor = 0;
  for (final span in spans) {
    if (span[0] > cursor) buffer.write(source.substring(cursor, span[0]));
    buffer.write(' ');
    cursor = span[1];
  }
  if (cursor < source.length) buffer.write(source.substring(cursor));
  return buffer.toString();
}
