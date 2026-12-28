/// 去除文本中 URL 的查询参数，避免带签名的下载地址或凭据进入日志。
String redactBiliUrls(String text) {
  return text.replaceAllMapped(
    RegExp(r"(https?://[^\s?#<>']+)\?[^\s<>']*"),
    (match) => '${match.group(1)}?<redacted>',
  );
}

/// B 站协议层统一异常类型。
enum BiliErrorType {
  network,
  invalidInput,
  notLoggedIn,
  riskControl,
  forbidden,
  notFound,
  invalidResponse,
  api,
  cancelled,
  ffmpeg,
  save,
}

/// B 站协议层统一异常，[message] 直接面向用户展示。
class BiliException implements Exception {
  BiliException(
    this.type, {
    String? message,
    this.detail,
    this.code,
    this.statusCode,
  }) : message = (message == null || message.trim().isEmpty)
           ? defaultMessageFor(type)
           : message.trim();

  final BiliErrorType type;
  final String message;

  /// 用于日志与排查的补充信息，不包含登录凭据。
  final String? detail;

  /// B 站接口返回的业务错误码。
  final int? code;

  /// HTTP 状态码。
  final int? statusCode;

  /// 根据 B 站接口 code 映射为可读异常。
  factory BiliException.fromApiCode(
    int code, {
    String? apiMessage,
    String? detail,
  }) {
    final type = switch (code) {
      -101 => BiliErrorType.notLoggedIn,
      -352 || -412 || -509 => BiliErrorType.riskControl,
      -404 => BiliErrorType.notFound,
      -400 => BiliErrorType.invalidInput,
      -403 => BiliErrorType.forbidden,
      _ => BiliErrorType.api,
    };
    final trimmed = apiMessage?.trim() ?? '';
    final message = switch (code) {
      -101 => '账号未登录或登录已过期，请重新登录',
      -352 || -412 => '请求被 B 站风控拦截，请稍后重试',
      -509 => '请求过于频繁，请稍后重试',
      -404 => '视频或资源不存在',
      -400 => '请求参数错误',
      -403 => '没有访问该资源的权限',
      _ => trimmed.isNotEmpty ? 'B 站接口错误：$trimmed' : 'B 站接口返回错误（$code）',
    };
    return BiliException(
      type,
      message: message,
      detail: detail ?? (trimmed.isEmpty ? null : trimmed),
      code: code,
    );
  }

  /// 根据 HTTP 状态码映射为可读异常。
  factory BiliException.fromHttpStatus(int statusCode, {String? detail}) {
    final type = switch (statusCode) {
      401 => BiliErrorType.notLoggedIn,
      403 => BiliErrorType.forbidden,
      404 => BiliErrorType.notFound,
      412 || 429 => BiliErrorType.riskControl,
      _ => BiliErrorType.api,
    };
    final message = switch (statusCode) {
      401 => '账号未登录或登录已过期，请重新登录',
      403 => 'B 站拒绝了此次请求（403）',
      404 => '请求的内容不存在（404）',
      412 || 429 => '请求过于频繁或触发风控，请稍后重试',
      _ => 'B 站服务请求失败（HTTP $statusCode）',
    };
    return BiliException(
      type,
      message: message,
      detail: detail,
      statusCode: statusCode,
    );
  }

  static String defaultMessageFor(BiliErrorType type) => switch (type) {
    BiliErrorType.network => '网络请求失败，请检查网络后重试',
    BiliErrorType.invalidInput => '输入内容无效',
    BiliErrorType.notLoggedIn => '账号未登录或登录已过期，请重新登录',
    BiliErrorType.riskControl => '请求被 B 站风控拦截，请稍后重试',
    BiliErrorType.forbidden => '没有访问该资源的权限',
    BiliErrorType.notFound => '请求的内容不存在',
    BiliErrorType.invalidResponse => 'B 站接口返回了无法解析的数据',
    BiliErrorType.api => 'B 站接口返回错误',
    BiliErrorType.cancelled => '操作已取消',
    BiliErrorType.ffmpeg => 'FFmpeg 执行失败',
    BiliErrorType.save => '保存文件失败',
  };

  @override
  String toString() {
    final buffer = StringBuffer('BiliException(${type.name}');
    if (code != null) buffer.write(', code=$code');
    if (statusCode != null) buffer.write(', status=$statusCode');
    buffer.write('): $message');
    final extra = detail;
    if (extra != null && extra.isNotEmpty) buffer.write(' [$extra]');
    return buffer.toString();
  }
}
