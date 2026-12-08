import 'dart:math' as math;

import 'xdl_models.dart';

final RegExp _tweetLinkPattern = RegExp(
  r'(?<![A-Za-z0-9._-])(?:https?://)?(?:www\.)?(?:mobile\.)?(?:twitter|x)\.com/([A-Za-z0-9_]+)/status(?:es)?/(\d+)',
  caseSensitive: false,
);

final RegExp _plainTweetIdPattern = RegExp(r'^\d{10,25}$');
final RegExp _screenNamePattern = RegExp(r'^[A-Za-z0-9_]{1,15}$');
final RegExp _numericIdPattern = RegExp(r'^\d{1,25}$');

const Set<String> _reservedNames = {
  'home',
  'explore',
  'search',
  'settings',
  'notifications',
  'messages',
  'compose',
  'login',
  'logout',
  'signup',
  'intent',
  'share',
  'hashtag',
  'tos',
  'privacy',
  'about',
  'download',
  'jobs',
  'communities',
  'premium',
  'verified',
  'account',
  'i',
};

/// 从粘贴内容中解析推文链接；支持完整链接与纯数字推文 ID。
XdlTweetRef? parseTweetLink(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final match = _tweetLinkPattern.firstMatch(value);
  if (match != null) {
    return XdlTweetRef(id: match.group(2)!, screenName: match.group(1));
  }
  if (_plainTweetIdPattern.hasMatch(value)) {
    return XdlTweetRef(id: value);
  }
  return null;
}

/// 解析用户输入：`@name`、`name`、用户主页链接或数字用户 ID。
///
/// 无法识别时返回 null。
String? parseUserInput(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;

  final linkMatch = RegExp(
    r'(?<![A-Za-z0-9._-])(?:https?://)?(?:www\.)?(?:mobile\.)?(?:twitter|x)\.com/([A-Za-z0-9_]{1,15})(?:[/?#]|$)',
    caseSensitive: false,
  ).firstMatch(value);
  if (linkMatch != null) {
    value = linkMatch.group(1)!;
  }

  value = value.replaceFirst(RegExp(r'^@'), '').trim();
  if (value.isEmpty) return null;
  if (_numericIdPattern.hasMatch(value)) return value;
  if (!_screenNamePattern.hasMatch(value)) return null;
  if (_reservedNames.contains(value.toLowerCase())) return null;
  return value;
}

/// 生成 cdn.syndication.twimg.com 所需的 token。
///
/// 近似前端常见的 `((id / 1e15) * Math.PI).toString(36)`：先取最短的 36 进制
/// 小数表示，再去掉 `0` 与小数点。该接口目前只校验 token 非空。
String syndicationToken(String tweetId) {
  final value = (double.tryParse(tweetId) ?? 0) / 1e15 * math.pi;
  final integer = value.floor();
  var rest = value - integer;
  final digits = <int>[];
  for (var i = 0; i < 24; i++) {
    rest *= 36;
    final digit = rest.floor();
    digits.add(digit);
    rest -= digit;
    if (rest <= 0) break;
  }

  double reconstruct(int length) {
    var fraction = 0.0;
    for (var i = length - 1; i >= 0; i--) {
      fraction = (fraction + digits[i]) / 36;
    }
    return integer + fraction;
  }

  while (digits.length > 1 && reconstruct(digits.length - 1) == value) {
    digits.removeLast();
  }

  const alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';
  final text =
      '${integer.toRadixString(36)}.'
      '${digits.map((digit) => alphabet[digit]).join()}';
  final token = text.replaceAll(RegExp(r'[0.]'), '');
  return token.isEmpty ? tweetId : token;
}

/// 解析 X 返回的时间：同时兼容 ISO8601 与 `Wed Oct 10 20:19:24 +0000 2018`。
DateTime? parseTwitterTime(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;

  final iso = DateTime.tryParse(value);
  if (iso != null) return iso.toUtc();

  final match = RegExp(
    r'^[A-Za-z]{3} ([A-Za-z]{3})\s+(\d{1,2}) (\d{2}):(\d{2}):(\d{2}) ([+-])(\d{2})(\d{2}) (\d{4})$',
  ).firstMatch(value);
  if (match == null) return null;

  const months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };
  final month = months[match.group(1)!.toLowerCase()];
  if (month == null) return null;

  final sign = match.group(6) == '-' ? -1 : 1;
  final offset = Duration(
    hours: sign * int.parse(match.group(7)!),
    minutes: sign * int.parse(match.group(8)!),
  );
  return DateTime.utc(
    int.parse(match.group(9)!),
    month,
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
  ).subtract(offset);
}
