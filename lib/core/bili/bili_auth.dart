// B 站登录与凭据管理：扫码登录、Cookie 登录、nav 校验、登录态刷新与退出。

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../error_log.dart';
import 'bili_client.dart';
import 'bili_credential_store.dart';
import 'bili_exceptions.dart';
import 'bili_models.dart';

/// 允许从 Cookie / JSON 中读取的合法字段名。
const List<String> biliCredentialCookieNames = [
  'SESSDATA',
  'bili_jct',
  'DedeUserID',
  'DedeUserID__ckMd5',
  'buvid3',
  'buvid4',
  'ac_time_value',
];

final Map<String, String> _cookieNameLookup = {
  for (final name in biliCredentialCookieNames) name.toLowerCase(): name,
};

final RegExp _cookiePrefixPattern = RegExp(
  r'^[ \t]*cookie[ \t]*:[ \t]*',
  caseSensitive: false,
  multiLine: true,
);

/// 用户粘贴的多条 Set-Cookie 可能以逗号合并，这里只在合法字段名前断开。
final RegExp _joinedCookieCommaPattern = RegExp(
  r',\s*(?=(?:SESSDATA|bili_jct|DedeUserID|DedeUserID__ckMd5|buvid3|buvid4|ac_time_value)\s*=)',
  caseSensitive: false,
);

final RegExp _cookieSeparatorPattern = RegExp(r'[;\r\n]+');

/// 解析用户粘贴的 Cookie 文本或 JSON 对象为 [BiliCredential]。
///
/// 支持 `Cookie:` 前缀、分号 / 换行分隔的 `k=v` 以及 JSON 对象；
/// 仅接受已知字段名，并要求包含非空的 SESSDATA，否则抛出 [BiliException]。
BiliCredential parseCookieInput(String text) {
  final input = text.trim();
  if (input.isEmpty) {
    throw BiliException(
      BiliErrorType.invalidInput,
      message: '请输入 B 站 Cookie 或包含 SESSDATA 的 JSON',
    );
  }
  final Map<String, String> values;
  if (input.startsWith('{') || input.startsWith('[')) {
    values = _parseJsonCookieInput(input);
  } else {
    values = _parseTextCookieInput(input);
  }
  if (values.isEmpty) {
    throw BiliException(
      BiliErrorType.invalidInput,
      message: '未识别到有效的 B 站 Cookie 字段，请检查输入格式',
    );
  }
  final credential = _buildCredential(values: values);
  if (!credential.hasSession) {
    throw BiliException(
      BiliErrorType.notLoggedIn,
      message: 'Cookie 中缺少 SESSDATA，请粘贴包含 SESSDATA 的完整登录 Cookie',
    );
  }
  return credential;
}

Map<String, String> _parseJsonCookieInput(String input) {
  Object? decoded;
  try {
    decoded = jsonDecode(input);
  } on FormatException {
    throw BiliException(
      BiliErrorType.invalidInput,
      message: 'Cookie JSON 格式无效，请检查后重试',
    );
  }
  if (decoded is! Map) {
    throw BiliException(
      BiliErrorType.invalidInput,
      message: 'Cookie JSON 需为对象格式，例如 {"SESSDATA":"..."}',
    );
  }
  final values = <String, String>{};
  decoded.forEach((key, value) {
    final canonical = _cookieNameLookup['$key'.trim().toLowerCase()];
    if (canonical == null) return;
    if (value == null || value is Map || value is List) return;
    final text = _cleanCookieValue('$value');
    if (text.isNotEmpty) values[canonical] = text;
  });
  return values;
}

Map<String, String> _parseTextCookieInput(String input) {
  final normalized = input
      .replaceAll(_cookiePrefixPattern, '')
      .replaceAll(_joinedCookieCommaPattern, '; ');
  final values = <String, String>{};
  for (final segment in normalized.split(_cookieSeparatorPattern)) {
    final item = segment.trim();
    if (item.isEmpty) continue;
    final index = item.indexOf('=');
    if (index <= 0) continue;
    final name = item.substring(0, index).trim();
    final canonical = _cookieNameLookup[name.toLowerCase()];
    if (canonical == null) continue;
    final value = _cleanCookieValue(item.substring(index + 1));
    if (value.isEmpty) continue;
    values[canonical] = value;
  }
  return values;
}

String _cleanCookieValue(String raw) {
  var text = raw.trim();
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
    text = text.substring(1, text.length - 1).trim();
  }
  return text;
}

Map<String, String> _parseSetCookieValues(Iterable<String> setCookies) {
  final values = <String, String>{};
  for (final raw in setCookies) {
    final first = raw.split(';').first.trim();
    final index = first.indexOf('=');
    if (index <= 0) continue;
    final name = first.substring(0, index).trim();
    final canonical = _cookieNameLookup[name.toLowerCase()];
    if (canonical == null) continue;
    final value = _cleanCookieValue(first.substring(index + 1));
    if (value.isNotEmpty) values[canonical] = value;
  }
  return values;
}

/// 从 data.url 查询串中提取凭据；保留原始编码，避免破坏 SESSDATA 中的 `%2C`。
Map<String, String> _parseUrlCookieValues(String url) {
  final values = <String, String>{};
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return values;
  final query = uri.query;
  if (query.isEmpty) return values;
  for (final pair in query.split('&')) {
    final index = pair.indexOf('=');
    if (index <= 0) continue;
    final rawName = pair.substring(0, index);
    String name;
    try {
      name = Uri.decodeQueryComponent(rawName);
    } catch (_) {
      name = rawName;
    }
    final canonical = _cookieNameLookup[name.trim().toLowerCase()];
    if (canonical == null) continue;
    final value = pair.substring(index + 1).trim();
    if (value.isNotEmpty) values[canonical] = value;
  }
  return values;
}

/// 以 [base] 为底，用新 Cookie 值覆盖对应字段。
BiliCredential _buildCredential({
  BiliCredential? base,
  Map<String, String>? values,
  String? refreshToken,
}) {
  String? pick(String name, String? current) {
    final next = values?[name]?.trim() ?? '';
    return next.isNotEmpty ? next : current;
  }

  final nextRefresh = refreshToken?.trim() ?? '';
  return BiliCredential(
    sessdata: pick('SESSDATA', base?.sessdata),
    biliJct: pick('bili_jct', base?.biliJct),
    dedeUserId: pick('DedeUserID', base?.dedeUserId),
    dedeUserIdCkMd5: pick('DedeUserID__ckMd5', base?.dedeUserIdCkMd5),
    buvid3: pick('buvid3', base?.buvid3),
    buvid4: pick('buvid4', base?.buvid4),
    acTimeValue: pick('ac_time_value', base?.acTimeValue),
    refreshToken: nextRefresh.isNotEmpty ? nextRefresh : base?.refreshToken,
  );
}

/// 扫码登录二维码信息。
class BiliQrCode {
  const BiliQrCode({required this.url, required this.qrcodeKey});

  final String url;
  final String qrcodeKey;
}

/// 扫码登录轮询状态。
enum BiliQrStatus { waiting, scanned, expired, success }

/// 扫码轮询结果，成功时携带用户信息与凭据。
class BiliQrPollResult {
  const BiliQrPollResult({
    required this.status,
    this.message,
    this.user,
    this.credential,
  });

  final BiliQrStatus status;
  final String? message;
  final BiliUser? user;
  final BiliCredential? credential;

  bool get isWaiting => status == BiliQrStatus.waiting;
  bool get isScanned => status == BiliQrStatus.scanned;
  bool get isExpired => status == BiliQrStatus.expired;
  bool get isSuccess => status == BiliQrStatus.success;
}

/// B 站登录服务：持有客户端与加密凭据存储，维护当前登录态。
class BiliAuthService extends ChangeNotifier {
  BiliAuthService({BiliClient? client, BiliCredentialStore? store})
    : client = client ?? BiliClient(),
      store = store ?? BiliCredentialStore();

  final BiliClient client;
  final BiliCredentialStore store;

  static const String passportHost = 'https://passport.bilibili.com';
  static const String navPath = '/x/web-interface/nav';
  static const String qrGenerateUrl =
      '$passportHost/x/passport-login/web/qrcode/generate';
  static const String qrPollUrl =
      '$passportHost/x/passport-login/web/qrcode/poll';
  static const String cookieInfoUrl =
      '$passportHost/x/passport-login/web/cookie/info';
  static const String cookieRefreshUrl =
      '$passportHost/x/passport-login/web/cookie/refresh';
  static const String confirmRefreshUrl =
      '$passportHost/x/passport-login/web/confirm/refresh';
  static const String correspondUrlPrefix =
      'https://www.bilibili.com/correspond/1/';

  BiliCredential? _credential;
  BiliUser? _currentUser;

  BiliCredential? get credential => _credential;
  BiliUser? get currentUser => _currentUser;
  bool get isLoggedIn => (_credential?.hasSession ?? false);

  /// 请求登录二维码。
  Future<BiliQrCode> createQrCode() async {
    try {
      final json = await client.getJson(
        qrGenerateUrl,
        params: const {
          'source': 'main-fe-header',
          'go_url': 'https://www.bilibili.com/',
          'web_location': '333.1007',
        },
      );
      final data = _asMap(json['data']);
      final url = _stringValue(data?['url']);
      final key = _stringValue(data?['qrcode_key']);
      if (url.isEmpty || key.isEmpty) {
        throw BiliException(
          BiliErrorType.invalidResponse,
          message: '获取登录二维码失败：接口未返回二维码信息',
        );
      }
      return BiliQrCode(
        url: url.startsWith('//') ? 'https:$url' : url,
        qrcodeKey: key,
      );
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      rethrow;
    } catch (error, stack) {
      throw _reportUnknown(error, stack, '获取登录二维码失败，请稍后重试');
    }
  }

  /// 轮询二维码状态；成功时提取并校验凭据后保存到安全存储。
  Future<BiliQrPollResult> pollQrCode(String qrcodeKey) async {
    final key = qrcodeKey.trim();
    if (key.isEmpty) {
      final error = BiliException(
        BiliErrorType.invalidInput,
        message: '二维码标识不能为空',
      );
      ErrorLog.instance.reportHandled(error);
      throw error;
    }
    try {
      final response = await client.getJsonWithHeaders(
        qrPollUrl,
        params: {'qrcode_key': key},
      );
      final data = _asMap(response.json['data']);
      if (data == null || !data.containsKey('code')) {
        throw BiliException(
          BiliErrorType.invalidResponse,
          message: '二维码状态接口未返回有效数据',
        );
      }
      final statusCode = _intValue(data['code']);
      final serverMessage = _stringValue(data['message']);
      switch (statusCode) {
        case 86101:
          return BiliQrPollResult(
            status: BiliQrStatus.waiting,
            message: serverMessage.isEmpty ? '请使用哔哩哔哩客户端扫码登录' : serverMessage,
          );
        case 86090:
          return BiliQrPollResult(
            status: BiliQrStatus.scanned,
            message: serverMessage.isEmpty ? '已扫码，请在手机上确认登录' : serverMessage,
          );
        case 86038:
          return BiliQrPollResult(
            status: BiliQrStatus.expired,
            message: serverMessage.isEmpty ? '二维码已过期，请刷新后重新扫码' : serverMessage,
          );
        case 0:
          final candidate = _credentialFromQrSuccess(response, data);
          if (!candidate.hasSession) {
            throw BiliException(
              BiliErrorType.invalidResponse,
              message: '扫码登录成功但未获取到 SESSDATA，请重试',
            );
          }
          final user = await verifyCredential(candidate);
          await store.save(candidate);
          _credential = candidate;
          _currentUser = user;
          notifyListeners();
          return BiliQrPollResult(
            status: BiliQrStatus.success,
            message: serverMessage.isEmpty ? '登录成功' : serverMessage,
            user: user,
            credential: candidate,
          );
        default:
          throw BiliException(
            BiliErrorType.api,
            message: '二维码状态异常，请刷新二维码后重试',
            detail: 'qr_status=$statusCode',
          );
      }
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      rethrow;
    } catch (error, stack) {
      throw _reportUnknown(error, stack, '扫码登录失败，请稍后重试');
    }
  }

  /// Cookie / JSON 登录：先校验 nav，成功后才覆盖现有凭据；失败保持原状态不变。
  Future<BiliUser> loginWithCookie(String text) async {
    final BiliCredential candidate;
    try {
      candidate = parseCookieInput(text);
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      rethrow;
    }
    return _loginWithCredential(candidate, fallbackMessage: 'Cookie 登录失败，请稍后重试');
  }

  /// 使用从 WebView 读取到的 Cookie 字典登录（网页账号密码登录）。
  ///
  /// [cookies] 的键为 B 站 Cookie 字段名（如 `SESSDATA`、`bili_jct`）；
  /// 内部复用与 [loginWithCookie] 相同的校验与保存流程。
  Future<BiliUser> loginWithCookies(Map<String, String> cookies) async {
    final credential = _buildCredential(values: cookies);
    if (!credential.hasSession) {
      final error = BiliException(
        BiliErrorType.notLoggedIn,
        message: '未获取到有效的 SESSDATA，请在网页中完成登录后重试',
      );
      ErrorLog.instance.reportHandled(error);
      throw error;
    }
    return _loginWithCredential(credential, fallbackMessage: '网页登录失败，请稍后重试');
  }

  Future<BiliUser> _loginWithCredential(
    BiliCredential candidate, {
    required String fallbackMessage,
  }) async {
    try {
      final user = await verifyCredential(candidate);
      await store.save(candidate);
      _credential = candidate;
      _currentUser = user;
      notifyListeners();
      return user;
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      rethrow;
    } catch (error, stack) {
      throw _reportUnknown(error, stack, fallbackMessage);
    }
  }

  /// 校验凭据并返回用户信息；同时刷新内存中的 WBI 密钥。
  ///
  /// 校验失败时抛出 [BiliException]。
  Future<BiliUser> verifyCredential(BiliCredential credential) async {
    if (!credential.hasSession) {
      final error = BiliException(
        BiliErrorType.notLoggedIn,
        message: '登录凭据缺少 SESSDATA，请重新登录',
      );
      ErrorLog.instance.reportHandled(error);
      throw error;
    }
    try {
      final json = await client.getRawJson(navPath, credential: credential);
      client.storeWbiKeysFromNav(json);
      final rawCode = json['code'];
      final code = rawCode == null ? 0 : _intValue(rawCode);
      if (code != 0) {
        final message = json['message'];
        throw BiliException.fromApiCode(
          code,
          apiMessage: message is String ? message : null,
          detail: navPath,
        );
      }
      final data = _asMap(json['data']);
      if (data == null) {
        throw BiliException(
          BiliErrorType.invalidResponse,
          message: '校验 B 站登录状态失败：nav 接口未返回用户信息',
        );
      }
      final user = BiliUser.fromNavData(data);
      if (!user.isLogin) {
        throw BiliException(
          BiliErrorType.notLoggedIn,
          message: '账号未登录或登录已过期，请重新登录',
        );
      }
      return user;
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      rethrow;
    } catch (error, stack) {
      throw _reportUnknown(error, stack, '校验 B 站登录状态失败，请稍后重试');
    }
  }

  /// 从安全存储恢复登录态；失效时尝试基于 ac_time_value 刷新，失败则清除凭据。
  Future<BiliCredential?> restoreSession() async {
    final saved = await store.load();
    if (saved == null || !saved.hasSession) {
      _clearMemory();
      return null;
    }
    try {
      final user = await verifyCredential(saved);
      _credential = saved;
      _currentUser = user;
      notifyListeners();
      return saved;
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (error.type != BiliErrorType.notLoggedIn) {
        // 网络、风控等临时错误不破坏本地保存的凭据，等待下次重试。
        _clearMemory();
        return null;
      }
      final refreshed = await _refreshCredential(saved);
      if (refreshed == null) {
        await store.clear();
        _clearMemory();
        return null;
      }
      try {
        final user = await verifyCredential(refreshed);
        await store.save(refreshed);
        _credential = refreshed;
        _currentUser = user;
        notifyListeners();
        return refreshed;
      } catch (refreshError, refreshStack) {
        final wrapped = _wrapUnknown(refreshError, '刷新 B 站登录状态失败，请重新登录');
        ErrorLog.instance.reportHandled(wrapped, refreshStack);
        await store.clear();
        _clearMemory();
        return null;
      }
    } catch (error, stack) {
      final wrapped = _wrapUnknown(error, '恢复 B 站登录状态失败，请重新登录');
      ErrorLog.instance.reportHandled(wrapped, stack);
      _clearMemory();
      return null;
    }
  }

  /// 退出登录：清除内存状态与安全存储中的凭据。
  Future<void> logout() async {
    _clearMemory();
    await store.clear();
  }

  BiliCredential _credentialFromQrSuccess(
    BiliJsonResponse response,
    Map<String, dynamic> data,
  ) {
    final values = <String, String>{};
    values.addAll(_parseSetCookieValues(response.setCookies));
    final dataUrl = _stringValue(data['url']);
    if (dataUrl.isNotEmpty) {
      for (final entry in _parseUrlCookieValues(dataUrl).entries) {
        values.putIfAbsent(entry.key, () => entry.value);
      }
    }
    final refreshToken = _stringValue(data['refresh_token']);
    return _buildCredential(
      values: values,
      refreshToken: refreshToken.isEmpty ? null : refreshToken,
    );
  }

  /// 基于 ac_time_value 检查并刷新 Cookie；任一步失败返回 null。
  Future<BiliCredential?> _refreshCredential(BiliCredential saved) async {
    final biliJct = saved.biliJct?.trim() ?? '';
    final acTimeValue = saved.acTimeValue?.trim() ?? '';
    if (biliJct.isEmpty || acTimeValue.isEmpty) return null;
    try {
      final info = await client.getJson(
        cookieInfoUrl,
        params: {'csrf': biliJct},
        credential: saved,
      );
      final infoData = _asMap(info['data']);
      if (infoData == null || infoData['refresh'] != true) return null;
      final timestamp = _intValue(infoData['timestamp']);
      final refreshCsrf = await _fetchRefreshCsrf(
        saved,
        acTimeValue,
        timestamp,
      );
      if (refreshCsrf.isEmpty) return null;

      final oldRefreshToken = saved.refreshToken?.trim() ?? '';
      final refreshResponse = await client.getJsonWithHeaders(
        cookieRefreshUrl,
        params: {
          'csrf': biliJct,
          'refresh_csrf': refreshCsrf,
          'source': 'main_web',
          'refresh_token': oldRefreshToken,
          'web_location': '333.1007',
        },
        credential: saved,
      );
      final refreshData = _asMap(refreshResponse.json['data']);
      if (refreshData != null) {
        final rawStatus = refreshData['status'];
        if (rawStatus != null && _intValue(rawStatus) != 0) return null;
      }
      final values = _parseSetCookieValues(refreshResponse.setCookies);
      if (values.isEmpty) return null;
      final newRefreshToken = refreshData == null
          ? ''
          : _stringValue(refreshData['refresh_token']);
      final updated = _buildCredential(
        base: saved,
        values: values,
        refreshToken: newRefreshToken.isEmpty ? null : newRefreshToken,
      );
      if (!updated.hasSession) return null;
      await _confirmRefresh(updated, oldRefreshToken);
      return updated;
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      return null;
    } catch (error, stack) {
      final wrapped = _wrapUnknown(error, '刷新 B 站登录状态失败');
      ErrorLog.instance.reportHandled(wrapped, stack);
      return null;
    }
  }

  Future<String> _fetchRefreshCsrf(
    BiliCredential credential,
    String acTimeValue,
    int timestamp,
  ) async {
    final ts = timestamp > 0
        ? timestamp
        : DateTime.now().millisecondsSinceEpoch;
    final correspondPath = md5
        .convert(utf8.encode('$ts$acTimeValue'))
        .toString();
    final html = await client.getText(
      '$correspondUrlPrefix$correspondPath',
      credential: credential,
    );
    final patterns = <RegExp>[
      RegExp(r'''id\s*=\s*["']1-name["'][^>]*>\s*([^<]+?)\s*<'''),
      RegExp(r'''refresh_csrf["']?\s*[:=]\s*["']?([^"';\s<]+)'''),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(html);
      final value = match?.group(1)?.trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  Future<void> _confirmRefresh(
    BiliCredential credential,
    String oldRefreshToken,
  ) async {
    try {
      await client.getJson(
        confirmRefreshUrl,
        params: {
          'csrf': credential.biliJct ?? '',
          'refresh_token': oldRefreshToken,
        },
        credential: credential,
      );
    } on BiliException catch (error, stack) {
      // 确认刷新失败不影响已通过 nav 校验的新凭据。
      ErrorLog.instance.reportHandled(error, stack);
    }
  }

  void _clearMemory() {
    final changed = _credential != null || _currentUser != null;
    _credential = null;
    _currentUser = null;
    if (changed) notifyListeners();
  }
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String _stringValue(Object? value) => value == null ? '' : '$value'.trim();

int _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

BiliException _wrapUnknown(Object error, String message) {
  if (error is BiliException) return error;
  return BiliException(
    BiliErrorType.invalidResponse,
    message: message,
    detail: error.runtimeType.toString(),
  );
}

Never _reportUnknown(Object error, StackTrace stack, String message) {
  final wrapped = _wrapUnknown(error, message);
  ErrorLog.instance.reportHandled(wrapped, stack);
  throw wrapped;
}
