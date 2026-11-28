import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// SPlayer-Next 本地 HTTP API 的默认端口。
const int kSPlayerDefaultPort = 14558;

/// SPlayer-Next 本地 HTTP API 的默认地址。
const String kSPlayerDefaultEndpoint = 'http://127.0.0.1:$kSPlayerDefaultPort';

/// 归一化用户输入的服务地址。
///
/// 允许只填写 `127.0.0.1:14558`、带结尾斜杠或误粘贴 `/api` 路径，
/// 最终统一为 `scheme://host:port` 形式。
String normalizeSPlayerBaseUrl(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return kSPlayerDefaultEndpoint;
  if (!text.contains('://')) text = 'http://$text';

  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) return kSPlayerDefaultEndpoint;

  final scheme = uri.scheme == 'https' ? 'https' : 'http';
  final port = uri.hasPort ? uri.port : kSPlayerDefaultPort;
  return Uri(scheme: scheme, host: uri.host, port: port).toString();
}

/// 调用 SPlayer-Next 接口失败的原因，便于界面按类型给出本地化提示。
enum SPlayerErrorKind {
  /// 请求超时。
  timeout,

  /// 无法建立连接（服务未开启、地址错误等）。
  connection,

  /// 非 2xx 的 HTTP 响应。
  http,

  /// 返回内容无法解析。
  format,

  /// SPlayer 返回了明确的错误信息。
  server,
}

class SPlayerException implements Exception {
  const SPlayerException(this.kind, {this.statusCode, this.message});

  final SPlayerErrorKind kind;
  final int? statusCode;

  /// SPlayer 返回的错误原因，仅 [SPlayerErrorKind.server] 时有值。
  final String? message;

  @override
  String toString() =>
      message ??
      'SPlayerException(${kind.name}${statusCode == null ? '' : ', $statusCode'})';
}

/// 应用与连接信息。
class SPlayerInfo {
  const SPlayerInfo({
    required this.name,
    required this.version,
    required this.wsClients,
  });

  final String name;
  final String version;
  final int wsClients;

  factory SPlayerInfo.fromJson(Map<String, dynamic> json) {
    return SPlayerInfo(
      name: _asString(json['name'], fallback: 'SPlayer-Next'),
      version: _asString(json['version'], fallback: '—'),
      wsClients: _asInt(json['wsClients']),
    );
  }
}

/// 播放状态快照。
class SPlayerStatus {
  const SPlayerStatus({
    required this.state,
    required this.positionMs,
    required this.durationMs,
    required this.volume,
    required this.isFinished,
    required this.currentIndex,
  });

  final String state;
  final int positionMs;
  final int durationMs;

  /// 0 ~ 1。
  final double volume;
  final bool isFinished;
  final int currentIndex;

  factory SPlayerStatus.fromJson(Map<String, dynamic> json) {
    return SPlayerStatus(
      state: _asString(json['state'], fallback: 'idle'),
      positionMs: _asInt(json['position']),
      durationMs: _asInt(json['duration']),
      volume: _asDouble(json['volume']).clamp(0, 1).toDouble(),
      isFinished: _asBool(json['isFinished']),
      currentIndex: _asInt(json['currentIndex'], fallback: -1),
    );
  }
}

/// 当前曲目。
class SPlayerTrack {
  const SPlayerTrack({
    required this.id,
    required this.title,
    required this.artists,
    required this.album,
    required this.durationMs,
    required this.cover,
    required this.source,
  });

  final String id;
  final String title;
  final List<String> artists;
  final String? album;
  final int durationMs;
  final String? cover;
  final String source;

  String get artistLabel => artists.join(' / ');

  factory SPlayerTrack.fromJson(Map<String, dynamic> json) {
    final artists = <String>[];
    final rawArtists = json['artists'];
    if (rawArtists is List) {
      for (final item in rawArtists) {
        if (item is Map) {
          final name = _asString(item['name']);
          if (name.isNotEmpty) artists.add(name);
        } else if (item is String && item.isNotEmpty) {
          artists.add(item);
        }
      }
    }

    String? album;
    final rawAlbum = json['album'];
    if (rawAlbum is Map) {
      final name = _asString(rawAlbum['name']);
      if (name.isNotEmpty) album = name;
    } else if (rawAlbum is String && rawAlbum.isNotEmpty) {
      album = rawAlbum;
    }

    return SPlayerTrack(
      id: _asString(json['id']),
      title: _asString(json['title'], fallback: '—'),
      artists: artists,
      album: album,
      durationMs: _asInt(json['duration']),
      cover: _asNullableString(json['cover']),
      source: _asString(json['source']),
    );
  }
}

/// 当前播放轻量快照（不含歌词正文）。
class SPlayerNowPlaying {
  const SPlayerNowPlaying({
    required this.track,
    required this.positionMs,
    required this.playing,
    required this.state,
    required this.speed,
    required this.lyricAvailable,
    required this.lyricLineCount,
    required this.sendTimestamp,
  });

  final SPlayerTrack? track;
  final int positionMs;
  final bool playing;
  final String state;
  final double speed;
  final bool lyricAvailable;
  final int lyricLineCount;

  /// SPlayer 主进程记录该位置时的墙钟时间（毫秒）。
  final int sendTimestamp;

  factory SPlayerNowPlaying.fromJson(Map<String, dynamic> json) {
    final rawTrack = json['track'];
    return SPlayerNowPlaying(
      track: rawTrack is Map ? SPlayerTrack.fromJson(_asMap(rawTrack)) : null,
      positionMs: _asInt(json['position']),
      playing: _asBool(json['playing']),
      state: _asString(
        json['state'],
        fallback: _asBool(json['playing']) ? 'playing' : 'paused',
      ),
      speed: _asDouble(json['speed'], fallback: 1),
      lyricAvailable: _asBool(json['lyricAvailable']),
      lyricLineCount: _asInt(json['lyricLineCount']),
      sendTimestamp: _asInt(json['sendTimestamp']),
    );
  }
}

/// SPlayer-Next 本地 HTTP API 客户端。
class SPlayerClient {
  SPlayerClient({
    required String baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 4),
  }) : baseUri = Uri.parse(normalizeSPlayerBaseUrl(baseUrl)),
       _client = client ?? http.Client();

  final Uri baseUri;
  final Duration timeout;
  final http.Client _client;

  Uri _endpoint(String path) => baseUri.replace(path: '/api/$path');

  Future<SPlayerInfo> fetchInfo() async {
    return SPlayerInfo.fromJson(await _getJson('info'));
  }

  Future<SPlayerStatus> fetchStatus() async {
    return SPlayerStatus.fromJson(await _getJson('status'));
  }

  Future<SPlayerNowPlaying> fetchNowPlaying() async {
    return SPlayerNowPlaying.fromJson(await _getJson('now-playing'));
  }

  Future<void> play() => _post('play');

  Future<void> pause() => _post('pause');

  Future<void> stop() => _post('stop');

  Future<void> next() => _post('next');

  Future<void> previous() => _post('prev');

  Future<void> seek(int positionMs) =>
      _post('seek', {'positionMs': positionMs});

  Future<void> setVolume(double volume) =>
      _post('volume', {'volume': volume.clamp(0, 1).toDouble()});

  Future<Map<String, dynamic>> _getJson(String path) async {
    final response = await _send(() => _client.get(_endpoint(path)));
    return _decodeMap(response);
  }

  Future<void> _post(String path, [Map<String, Object?>? body]) async {
    final response = await _send(
      () => _client.post(
        _endpoint(path),
        headers: const {'Content-Type': 'application/json'},
        body: body == null ? null : jsonEncode(body),
      ),
    );
    if (response.bodyBytes.isEmpty) return;
    final decoded = _tryDecode(response);
    if (decoded is Map) {
      final error = _asNullableString(decoded['error']);
      if (error != null && error.isNotEmpty) {
        throw SPlayerException(
          SPlayerErrorKind.server,
          statusCode: response.statusCode,
          message: error,
        );
      }
    }
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    final http.Response response;
    try {
      response = await request().timeout(timeout);
    } on TimeoutException {
      throw const SPlayerException(SPlayerErrorKind.timeout);
    } on http.ClientException {
      throw const SPlayerException(SPlayerErrorKind.connection);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final decoded = _tryDecode(response);
      if (decoded is Map) {
        final error = _asNullableString(decoded['error']);
        if (error != null && error.isNotEmpty) {
          throw SPlayerException(
            SPlayerErrorKind.server,
            statusCode: response.statusCode,
            message: error,
          );
        }
      }
      throw SPlayerException(
        SPlayerErrorKind.http,
        statusCode: response.statusCode,
      );
    }
    return response;
  }

  Map<String, dynamic> _decodeMap(http.Response response) {
    final decoded = _tryDecode(response);
    if (decoded is Map) return _asMap(decoded);
    throw const SPlayerException(SPlayerErrorKind.format);
  }

  Object? _tryDecode(http.Response response) {
    if (response.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      return null;
    }
  }

  void close() => _client.close();
}

Map<String, dynamic> _asMap(Map<dynamic, dynamic> value) =>
    value.map((key, item) => MapEntry(key.toString(), item));

String _asString(Object? value, {String fallback = ''}) {
  if (value is String) return value;
  if (value == null) return fallback;
  return value.toString();
}

String? _asNullableString(Object? value) {
  if (value is String && value.isNotEmpty) return value;
  return null;
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

double _asDouble(Object? value, {double fallback = 0}) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

bool _asBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value == 'true';
  return false;
}
