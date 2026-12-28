// B 站登录凭据加密存储。

import 'dart:convert';

import '../error_log.dart';
import '../secure_store.dart';
import 'bili_exceptions.dart';
import 'bili_models.dart';

typedef BiliSecureRead = Future<String?> Function(String key);
typedef BiliSecureWrite = Future<void> Function(String key, String value);
typedef BiliSecureDelete = Future<void> Function(String key);

/// 将 [BiliCredential] 以 JSON 形式保存到 [SecureStore] 的单一 key 中。
///
/// 读写默认走系统安全存储，也允许注入回调，便于测试或替换底层实现。
/// 凭据内容不会写入日志；读取失败时记录脱敏后的错误并返回 null。
class BiliCredentialStore {
  BiliCredentialStore({
    BiliSecureRead? read,
    BiliSecureWrite? write,
    BiliSecureDelete? delete,
  }) : _read = read ?? SecureStore.read,
       _write = write ?? SecureStore.write,
       _delete = delete ?? SecureStore.delete;

  static const String storageKey = 'bili_credential';

  final BiliSecureRead _read;
  final BiliSecureWrite _write;
  final BiliSecureDelete _delete;

  Future<BiliCredential?> load() async {
    final raw = await _read(storageKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('credential is not an object');
      }
      final credential = BiliCredential.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      if (!credential.hasSession) {
        throw const FormatException('credential has no session');
      }
      return credential;
    } catch (error, stack) {
      // 不直接把解码异常写入日志，避免异常信息携带凭据原文。
      ErrorLog.instance.reportHandled(
        BiliException(
          BiliErrorType.invalidResponse,
          message: '读取 B 站登录凭据失败，请重新登录',
          detail: error.runtimeType.toString(),
        ),
        stack,
      );
      return null;
    }
  }

  Future<void> save(BiliCredential credential) async {
    if (!credential.hasSession) {
      throw BiliException(
        BiliErrorType.invalidInput,
        message: '登录凭据缺少 SESSDATA，无法保存',
      );
    }
    await _write(storageKey, jsonEncode(credential.toJson()));
  }

  Future<void> clear() async {
    await _delete(storageKey);
  }
}
