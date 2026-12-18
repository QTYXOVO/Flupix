import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../error_log.dart';
import '../secure_store.dart';
import 'xdl_models.dart';

/// 登录凭据加密保存在本机。
abstract final class XdlCredentialStore {
  static const String _authTokenKey = 'xdl_auth_token';
  static const String _ct0Key = 'xdl_ct0';

  static Future<XdlCredentials?> load() async {
    final token = (await SecureStore.read(_authTokenKey))?.trim();
    final ct0 = (await SecureStore.read(_ct0Key))?.trim();
    if (token == null ||
        token.isEmpty ||
        ct0 == null ||
        ct0.isEmpty) {
      return null;
    }
    return XdlCredentials(authToken: token, ct0: ct0);
  }

  static Future<void> save(XdlCredentials credentials) async {
    await SecureStore.write(_authTokenKey, credentials.authToken.trim());
    await SecureStore.write(_ct0Key, credentials.ct0.trim());
  }

  static Future<void> clear() async {
    await SecureStore.delete(_authTokenKey);
    await SecureStore.delete(_ct0Key);
  }
}

/// 单个用户的归档进度：已下载的媒体与最新推文 ID。
class XdlArchiveState {
  XdlArchiveState({this.lastMaxId, Set<String>? done}) : done = done ?? {};

  String? lastMaxId;
  final Set<String> done;

  bool isDone(String tweetId, int mediaIndex) =>
      done.contains('${tweetId}_$mediaIndex');

  void markDone(String tweetId, int mediaIndex) {
    done.add('${tweetId}_$mediaIndex');
  }

  Map<String, Object?> toJson() => {
    'lastMaxId': lastMaxId,
    'done': done.toList(),
  };

  static XdlArchiveState fromJson(Map<String, dynamic> json) {
    final done = <String>{};
    final rawDone = json['done'];
    if (rawDone is List) {
      for (final item in rawDone) {
        if (item is String && item.isNotEmpty) done.add(item);
      }
    }
    return XdlArchiveState(
      lastMaxId: json['lastMaxId'] is String ? json['lastMaxId'] as String : null,
      done: done,
    );
  }
}

/// 归档进度以 JSON 文件保存在应用支持目录，避免为单个工具引入数据库。
abstract final class XdlArchiveStore {
  static const String _fileName = 'archive_progress.json';

  static Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(
      '${support.path}${Platform.pathSeparator}xdl',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}$_fileName');
  }

  static Future<Map<String, dynamic>> _loadAll() async {
    try {
      final file = await _file();
      if (!await file.exists()) return {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      // 数据损坏时按空进度处理，不影响重新归档。
    }
    return {};
  }

  static String _key(String screenName) => screenName.trim().toLowerCase();

  static Future<XdlArchiveState> load(String screenName) async {
    final all = await _loadAll();
    final raw = all[_key(screenName)];
    if (raw is Map<String, dynamic>) return XdlArchiveState.fromJson(raw);
    if (raw is Map) {
      return XdlArchiveState.fromJson(Map<String, dynamic>.from(raw));
    }
    return XdlArchiveState();
  }

  static Future<void> save(String screenName, XdlArchiveState state) async {
    final all = await _loadAll();
    all[_key(screenName)] = state.toJson();
    try {
      final file = await _file();
      await file.writeAsString(jsonEncode(all));
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      // 进度写入失败不阻断下载。
    }
  }

  /// 返回是否确实移除了该用户的进度记录。
  static Future<bool> clear(String screenName) async {
    final all = await _loadAll();
    if (all.remove(_key(screenName)) == null) return false;
    try {
      final file = await _file();
      await file.writeAsString(jsonEncode(all));
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      // 忽略写入失败。
    }
    return true;
  }
}
