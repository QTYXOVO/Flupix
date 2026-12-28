// B 站 WBI 签名纯函数与密钥解析。

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'bili_exceptions.dart';

/// WBI mixin key 重排表。
const List<int> mixinKeyEncTab = [
  46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
  33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40,
  61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11,
  36, 20, 34, 44, 52,
];

final RegExp _wbiForbiddenChars = RegExp(r"[!'()*]");

/// 仅保存在内存中的 WBI 密钥。
class BiliWbiKeys {
  const BiliWbiKeys({required this.imgKey, required this.subKey});

  final String imgKey;
  final String subKey;
}

/// 将 img_key + sub_key 重排并截取前 32 位得到 mixin_key。
String getMixinKey(String orig) {
  if (orig.length < 64) {
    throw BiliException(
      BiliErrorType.invalidInput,
      message: 'WBI 签名密钥长度不足，无法生成签名',
    );
  }
  final buffer = StringBuffer();
  for (final index in mixinKeyEncTab) {
    buffer.write(orig[index]);
  }
  final value = buffer.toString();
  return value.length > 32 ? value.substring(0, 32) : value;
}

/// 生成 WBI 签名参数：加入 wts、按 key 排序、过滤 `!'()*`、URL 编码后求 MD5。
///
/// 返回包含原参数、`wts` 与 `w_rid` 的字符串映射，可直接作为查询参数发送。
Map<String, String> encWbi(
  Map<String, dynamic> params,
  String imgKey,
  String subKey, {
  int? timestamp,
}) {
  if (imgKey.trim().isEmpty || subKey.trim().isEmpty) {
    throw BiliException(
      BiliErrorType.invalidInput,
      message: 'WBI 签名密钥缺失，无法生成签名',
    );
  }
  final mixinKey = getMixinKey(imgKey + subKey);
  final wts =
      timestamp ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);

  final entries = <MapEntry<String, String>>[];
  for (final entry in params.entries) {
    if (entry.key == 'wts' || entry.key == 'w_rid') continue;
    final raw = entry.value == null ? '' : '${entry.value}';
    entries.add(MapEntry(entry.key, raw.replaceAll(_wbiForbiddenChars, '')));
  }
  entries.add(MapEntry('wts', '$wts'));
  entries.sort((a, b) => a.key.compareTo(b.key));

  final query = entries
      .map(
        (entry) =>
            '${Uri.encodeQueryComponent(entry.key)}='
            '${Uri.encodeQueryComponent(entry.value)}',
      )
      .join('&');
  final wRid = md5.convert(utf8.encode('$query$mixinKey')).toString();

  final result = <String, String>{};
  for (final entry in entries) {
    result[entry.key] = entry.value;
  }
  result['w_rid'] = wRid;
  return result;
}

/// 从 nav 接口响应 `data.wbi_img.img_url/sub_url` 提取文件名作为密钥。
BiliWbiKeys? parseWbiKeysFromNav(Map<String, dynamic> json) {
  final dataRaw = json['data'];
  final data = dataRaw is Map
      ? Map<String, dynamic>.from(dataRaw)
      : json;
  final wbiRaw = data['wbi_img'];
  if (wbiRaw is! Map) return null;
  final imgKey = _extractWbiKey(wbiRaw['img_url']);
  final subKey = _extractWbiKey(wbiRaw['sub_url']);
  if (imgKey == null || subKey == null) return null;
  return BiliWbiKeys(imgKey: imgKey, subKey: subKey);
}

String? _extractWbiKey(Object? rawUrl) {
  final value = rawUrl?.toString().trim() ?? '';
  if (value.isEmpty) return null;
  var path = value;
  final uri = Uri.tryParse(value);
  if (uri != null && uri.path.isNotEmpty) path = uri.path;
  final segment = path.split('/').last.split('?').first;
  final dot = segment.indexOf('.');
  final name = dot >= 0 ? segment.substring(0, dot) : segment;
  return name.isEmpty ? null : name;
}
