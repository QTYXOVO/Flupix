import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../eh/eh_cookie_store.dart';
import '../error_log.dart';
import '../pixiv_auth.dart';
import '../platform_capabilities.dart';
import 'bili_exceptions.dart';
import 'bili_models.dart';
import 'bili_wbi.dart';

/// 多个 Set-Cookie 被合并到同一响应头时的分隔规则：
/// 逗号后紧跟 `合法字段名=` 才视为新 Cookie，避免误切 `Expires=Wed, 21 Oct ...`。
final RegExp _setCookieSplitter = RegExp(
  r"[ \t]*,[ \t]*(?=[!#$%&'*+\-.^_`|~0-9A-Za-z]+=)",
);

/// 从响应头中提取所有原始 Set-Cookie 值（已按 Cookie 边界拆分）。
List<String> extractSetCookieHeaders(Map<String, String> headers) {
  final result = <String>[];
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() != 'set-cookie') continue;
    final raw = entry.value;
    if (raw.trim().isEmpty) continue;
    for (final part in raw.split(_setCookieSplitter)) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty) result.add(trimmed);
    }
  }
  return result;
}

/// 带响应头的 JSON 请求结果，供登录接口读取 Set-Cookie。
class BiliJsonResponse {
  const BiliJsonResponse({
    required this.json,
    required this.headers,
    required this.setCookies,
  });

  final Map<String, dynamic> json;
  final Map<String, String> headers;

  /// 已拆分的原始 Set-Cookie 列表。
  final List<String> setCookies;

  /// 按名称（不区分大小写）读取响应头。
  String? header(String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) return entry.value;
    }
    return null;
  }
}

/// 读取应用现有的代理配置；仅 Windows 生效，Android 直接使用系统网络。
Future<String?> resolveBiliProxy() async {
  if (!AppCapabilities.supportsSystemProxy) return null;
  final configured =
      await PixivProxyStore().load() ?? await EhCookieStore.loadProxy();
  if (configured != null && configured.trim().isNotEmpty) {
    return configured.trim();
  }
  return readSystemProxy();
}

/// B 站 API 客户端：统一 UA、Referer、Cookie、代理、超时、错误映射与 WBI 密钥管理。
class BiliClient {
  BiliClient({
    String? proxy,
    http.Client? httpClient,
    Duration? requestTimeout,
    Duration? wbiBackoff,
  }) : _proxy = proxy,
       _client = httpClient ?? _buildClient(proxy),
       _requestTimeout = requestTimeout ?? const Duration(seconds: 20),
       _wbiBackoff = wbiBackoff ?? const Duration(seconds: 30);

  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36';
  static const String referer = 'https://www.bilibili.com/';
  static const String apiHost = 'https://api.bilibili.com';

  final String? _proxy;
  final http.Client _client;
  final Duration _requestTimeout;
  final Duration _wbiBackoff;

  BiliWbiKeys? _wbiKeys;
  Future<BiliWbiKeys>? _wbiInFlight;
  DateTime? _wbiFailedAt;
  BiliException? _lastWbiError;

  String? get proxy => _proxy;

  BiliWbiKeys? get wbiKeys => _wbiKeys;

  /// 解析应用代理后再构造客户端，供页面或后台任务使用。
  static Future<BiliClient> create({http.Client? httpClient}) async {
    final proxy = httpClient == null ? await resolveBiliProxy() : null;
    return BiliClient(proxy: proxy, httpClient: httpClient);
  }

  static http.Client _buildClient(String? proxy) {
    final address = proxy?.trim();
    if (address == null || address.isEmpty) return http.Client();
    final inner = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..findProxy = ((_) => 'PROXY $address');
    return IOClient(inner);
  }

  /// 请求 JSON 接口并检查 B 站业务 code；出错时抛出 [BiliException]。
  Future<Map<String, dynamic>> getJson(
    String pathOrUrl, {
    Map<String, dynamic>? params,
    BiliCredential? credential,
  }) async {
    final json = await getRawJson(
      pathOrUrl,
      params: params,
      credential: credential,
    );
    _throwIfApiError(json, pathOrUrl);
    return json;
  }

  /// 与 [getJson] 相同，但不检查业务 code；适合 `nav` 等需要自行处理 -101 的接口。
  Future<Map<String, dynamic>> getRawJson(
    String pathOrUrl, {
    Map<String, dynamic>? params,
    BiliCredential? credential,
  }) async {
    final response = await _getResponse(
      pathOrUrl,
      params: params,
      credential: credential,
    );
    final decoded = _decodeJson(response);
    if (decoded == null) {
      throw _report(
        BiliException(
          BiliErrorType.invalidResponse,
          message: 'B 站接口返回了无法解析的数据',
          detail: _safePath(pathOrUrl),
        ),
      );
    }
    return decoded;
  }

  /// 请求 JSON 接口并保留响应头与 Set-Cookie，供登录接口提取凭据。
  ///
  /// 与 [getJson] 一样检查 B 站业务 code，出错时抛出 [BiliException]。
  Future<BiliJsonResponse> getJsonWithHeaders(
    String pathOrUrl, {
    Map<String, dynamic>? params,
    BiliCredential? credential,
  }) async {
    final response = await _getResponse(
      pathOrUrl,
      params: params,
      credential: credential,
    );
    final decoded = _decodeJson(response);
    if (decoded == null) {
      throw _report(
        BiliException(
          BiliErrorType.invalidResponse,
          message: 'B 站接口返回了无法解析的数据',
          detail: _safePath(pathOrUrl),
        ),
      );
    }
    _throwIfApiError(decoded, pathOrUrl);
    return BiliJsonResponse(
      json: decoded,
      headers: Map<String, String>.unmodifiable(response.headers),
      setCookies: List<String>.unmodifiable(
        extractSetCookieHeaders(response.headers),
      ),
    );
  }

  /// 请求并返回原始文本，供 passport 校验页等 HTML 接口使用。
  Future<String> getText(
    String pathOrUrl, {
    Map<String, dynamic>? params,
    BiliCredential? credential,
  }) async {
    final response = await _getResponse(
      pathOrUrl,
      params: params,
      credential: credential,
    );
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  Future<http.Response> _getResponse(
    String pathOrUrl, {
    Map<String, dynamic>? params,
    BiliCredential? credential,
  }) async {
    final uri = _buildUri(pathOrUrl, params);
    final response = await _guard(
      () => _client.get(uri, headers: buildHeaders(credential: credential)),
      path: uri.path,
    );
    if (response.statusCode >= 400) {
      throw _report(
        BiliException.fromHttpStatus(
          response.statusCode,
          detail: uri.path,
        ),
      );
    }
    return response;
  }

  /// 请求需要 WBI 签名的接口；自动补取密钥并附加 `wts` 与 `w_rid`。
  Future<Map<String, dynamic>> getWbiJson(
    String pathOrUrl, {
    Map<String, dynamic>? params,
    BiliCredential? credential,
  }) async {
    final keys = await ensureWbiKeys();
    final signed = encWbi(
      params ?? const <String, dynamic>{},
      keys.imgKey,
      keys.subKey,
    );
    return getJson(pathOrUrl, params: signed, credential: credential);
  }

  /// 从已有 nav 响应中保存 WBI 密钥，仅保存在内存。
  BiliWbiKeys? storeWbiKeysFromNav(Map<String, dynamic> json) {
    final keys = parseWbiKeysFromNav(json);
    if (keys != null) {
      _wbiKeys = keys;
      _wbiFailedAt = null;
      _lastWbiError = null;
    }
    return keys;
  }

  /// 确保内存中有可用的 WBI 密钥；缺失时补取 nav，并发请求共享同一次补取。
  Future<BiliWbiKeys> ensureWbiKeys() async {
    final cached = _wbiKeys;
    if (cached != null) return cached;

    final pending = _wbiInFlight;
    if (pending != null) return pending;

    final failedAt = _wbiFailedAt;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _wbiBackoff) {
      throw _lastWbiError ??
          BiliException(
            BiliErrorType.riskControl,
            message: '获取 WBI 签名密钥失败，请稍后重试',
          );
    }

    final future = _fetchWbiKeys();
    _wbiInFlight = future;
    try {
      final keys = await future;
      _wbiKeys = keys;
      _wbiFailedAt = null;
      _lastWbiError = null;
      return keys;
    } on BiliException catch (error) {
      _wbiFailedAt = DateTime.now();
      _lastWbiError = error;
      rethrow;
    } catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.network,
        message: '获取 WBI 签名密钥失败，请稍后重试',
        detail: '$error',
      );
      _wbiFailedAt = DateTime.now();
      _lastWbiError = wrapped;
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    } finally {
      if (identical(_wbiInFlight, future)) _wbiInFlight = null;
    }
  }

  Future<BiliWbiKeys> _fetchWbiKeys() async {
    final json = await getRawJson('/x/web-interface/nav');
    final keys = storeWbiKeysFromNav(json);
    if (keys == null) {
      throw _report(
        BiliException(
          BiliErrorType.invalidResponse,
          message: '获取 WBI 签名密钥失败：nav 接口未返回密钥',
        ),
      );
    }
    return keys;
  }

  /// 不自动跟随重定向，返回最终地址；用于 b23.tv 短链解析。
  Future<Uri> resolveRedirect(Uri uri, {int maxRedirects = 5}) async {
    var current = uri;
    for (var i = 0; i <= maxRedirects; i++) {
      final request = http.Request('GET', current)
        ..followRedirects = false
        ..headers.addAll(buildHeaders());
      final response = await _guard(
        () => _client.send(request),
        path: current.path,
      );
      await response.stream.drain<void>();
      final location = response.headers['location']?.trim() ?? '';
      if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          location.isNotEmpty) {
        current = current.resolve(location);
        continue;
      }
      if (response.statusCode >= 400) {
        throw _report(
          BiliException.fromHttpStatus(
            response.statusCode,
            detail: current.path,
          ),
        );
      }
      return current;
    }
    throw _report(
      BiliException(
        BiliErrorType.invalidResponse,
        message: '短链重定向次数过多',
        detail: uri.path,
      ),
    );
  }

  /// 构造音视频流下载请求头：复用 UA、Referer、Cookie，并接受任意媒体类型。
  Map<String, String> buildMediaHeaders({BiliCredential? credential}) {
    final headers = buildHeaders(credential: credential);
    headers['accept'] = '*/*';
    return headers;
  }

  /// 打开媒体流 GET 请求并返回可逐块读取的响应，复用客户端代理与超时。
  ///
  /// 错误细节仅保留主机与路径，不包含带签名的查询参数。
  Future<http.StreamedResponse> openStream(
    String url, {
    BiliCredential? credential,
  }) async {
    final raw = url.trim();
    if (raw.isEmpty) {
      throw _report(
        BiliException(BiliErrorType.invalidInput, message: '媒体下载地址不能为空'),
      );
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw _report(
        BiliException(
          BiliErrorType.invalidInput,
          message: '媒体下载地址无效',
          detail: raw.split('?').first,
        ),
      );
    }
    final safePath = '${uri.host}${uri.path}';
    final request = http.Request('GET', uri)
      ..headers.addAll(buildMediaHeaders(credential: credential));
    try {
      return await _client.send(request).timeout(_requestTimeout);
    } on BiliException {
      rethrow;
    } on TimeoutException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          message: '连接下载服务器超时，请检查网络后重试',
          detail: safePath,
        ),
        stack,
      );
    } on SocketException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          detail: redactBiliUrls('$safePath (${error.message})'),
        ),
        stack,
      );
    } on http.ClientException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          detail: redactBiliUrls('$safePath (${error.message})'),
        ),
        stack,
      );
    } on IOException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          detail: redactBiliUrls('$safePath ($error)'),
        ),
        stack,
      );
    }
  }

  /// 构造 API 与媒体请求共用的请求头。
  Map<String, String> buildHeaders({BiliCredential? credential}) {
    final headers = <String, String>{
      'user-agent': userAgent,
      'referer': referer,
      'origin': 'https://www.bilibili.com',
      'accept': 'application/json, text/plain, */*',
      'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
    };
    final cookie = credential?.toCookieHeader() ?? '';
    if (cookie.isNotEmpty) headers['cookie'] = cookie;
    return headers;
  }

  Uri _buildUri(String pathOrUrl, Map<String, dynamic>? params) {
    final raw = pathOrUrl.trim();
    if (raw.isEmpty) {
      throw BiliException(BiliErrorType.invalidInput, message: '请求地址不能为空');
    }
    final hasScheme =
        raw.toLowerCase().startsWith('http://') ||
        raw.toLowerCase().startsWith('https://');
    final full = hasScheme
        ? raw
        : '$apiHost${raw.startsWith('/') ? raw : '/$raw'}';
    Uri uri;
    try {
      uri = Uri.parse(full);
    } on FormatException {
      throw BiliException(
        BiliErrorType.invalidInput,
        message: '无效的请求地址',
        detail: raw.split('?').first,
      );
    }
    if (params == null || params.isEmpty) return uri;
    final query = <String, String>{
      for (final entry in uri.queryParameters.entries)
        entry.key: entry.value,
    };
    for (final entry in params.entries) {
      final value = entry.value;
      if (value == null) continue;
      query[entry.key] = '$value';
    }
    // 手动编码查询串，保证空值也保留 `=`，与 WBI 签名时的编码完全一致。
    final encoded = query.entries
        .map(
          (entry) =>
              '${Uri.encodeQueryComponent(entry.key)}='
              '${Uri.encodeQueryComponent(entry.value)}',
        )
        .join('&');
    return uri.replace(query: encoded);
  }

  Future<T> _guard<T>(
    Future<T> Function() action, {
    required String path,
  }) async {
    try {
      return await action().timeout(_requestTimeout);
    } on BiliException {
      rethrow;
    } on TimeoutException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          message: '请求超时，请检查网络后重试',
          detail: path.isEmpty ? 'timeout' : path,
        ),
        stack,
      );
    } on SocketException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          detail: path.isEmpty ? '$error' : '$path ($error)',
        ),
        stack,
      );
    } on http.ClientException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          detail: path.isEmpty ? error.message : '$path (${error.message})',
        ),
        stack,
      );
    } on IOException catch (error, stack) {
      throw _report(
        BiliException(
          BiliErrorType.network,
          detail: path.isEmpty ? '$error' : path,
        ),
        stack,
      );
    }
  }

  Map<String, dynamic>? _decodeJson(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } on FormatException {
      return null;
    }
  }

  void _throwIfApiError(Map<String, dynamic> json, String pathOrUrl) {
    final rawCode = json['code'];
    if (rawCode == null) return;
    final code = rawCode is int ? rawCode : int.tryParse('$rawCode');
    if (code == null || code == 0) return;
    final rawMessage = json['message'];
    throw _report(
      BiliException.fromApiCode(
        code,
        apiMessage: rawMessage is String ? rawMessage : null,
        detail: _safePath(pathOrUrl),
      ),
    );
  }

  BiliException _report(BiliException error, [StackTrace? stack]) {
    ErrorLog.instance.reportHandled(error, stack);
    return error;
  }

  static String _safePath(String pathOrUrl) {
    final uri = Uri.tryParse(pathOrUrl);
    if (uri != null && uri.path.isNotEmpty) return uri.path;
    return pathOrUrl.split('?').first;
  }

  void close() => _client.close();
}
