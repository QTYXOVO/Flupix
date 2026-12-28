// playurl 请求、响应解析、画质与流选择。

import 'dart:math' as math;

import '../error_log.dart';
import 'bili_client.dart';
import 'bili_exceptions.dart';
import 'bili_models.dart';

class BiliPlayUrlService {
  BiliPlayUrlService(this.client);

  final BiliClient client;

  static const String playUrlPath = '/x/player/wbi/playurl';
  static const int defaultFnval = 4048;
  static const int maxQn = 127;

  /// 请求带 WBI 签名的 playurl 并解析。
  Future<BiliPlayInfo> fetch({
    String? bvid,
    int? aid,
    required int cid,
    int qn = maxQn,
    BiliCredential? credential,
  }) async {
    final normalizedBvid = bvid?.trim() ?? '';
    final hasBvid = normalizedBvid.isNotEmpty;
    if (!hasBvid && (aid == null || aid <= 0)) {
      throw BiliException(
        BiliErrorType.invalidInput,
        message: '缺少视频标识（bvid 或 aid）',
      );
    }
    if (cid <= 0) {
      throw BiliException(
        BiliErrorType.invalidInput,
        message: '缺少有效的分 P 标识（cid）',
      );
    }
    final params = <String, dynamic>{
      if (hasBvid) 'bvid': normalizedBvid else 'aid': aid,
      'cid': cid,
      'qn': qn,
      'fnver': 0,
      'fnval': defaultFnval,
      'fourk': 1,
    };
    final json = await client.getWbiJson(
      playUrlPath,
      params: params,
      credential: credential,
    );
    return parsePlayInfo(json);
  }

  /// 指定画质 / 编码缺失时按 qn 重新请求并合并到现有 [current]；
  /// 补取失败或仍缺失时保留现有流，由选择逻辑回退。
  Future<BiliPlayInfo> ensureStreams(
    BiliPlayInfo current, {
    String? bvid,
    int? aid,
    required int cid,
    required int qn,
    BiliCodec? codec,
    BiliCredential? credential,
  }) async {
    if (current.hasVideoForQuality(qn, codec: codec)) return current;
    try {
      final patch = await fetch(
        bvid: bvid,
        aid: aid,
        cid: cid,
        qn: qn,
        credential: credential,
      );
      return mergePlayInfo(current, patch);
    } on BiliException catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      return current;
    }
  }

  /// 按用户请求选择流；缺失时自动补取，仍缺失则回退并保留实际画质/编码信息。
  Future<BiliStreamSelection> selectWithFallback(
    BiliPlayInfo info, {
    String? bvid,
    int? aid,
    required int cid,
    BiliCredential? credential,
    int? qn,
    BiliCodec? codec,
    int? audioId,
  }) async {
    var resolved = info;
    final targetQn = qn ?? info.selectedVideo?.qn;
    if (targetQn != null &&
        !resolved.hasVideoForQuality(targetQn, codec: codec)) {
      resolved = await ensureStreams(
        resolved,
        bvid: bvid,
        aid: aid,
        cid: cid,
        qn: targetQn,
        codec: codec,
        credential: credential,
      );
    }
    return selectStreams(
      resolved,
      qn: qn,
      codec: codec,
      audioId: audioId,
    );
  }
}

/// 解析 playurl 响应（支持完整响应或 data 对象）。
BiliPlayInfo parsePlayInfo(Map<String, dynamic> json) {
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
  final data = dataRaw is Map ? Map<String, dynamic>.from(dataRaw) : json;
  final dashRaw = data['dash'];
  final dash = dashRaw is Map
      ? Map<String, dynamic>.from(dashRaw)
      : const <String, dynamic>{};

  final videoStreams = <BiliVideoStream>[];
  final rawVideos = dash['video'];
  if (rawVideos is List) {
    for (final item in rawVideos) {
      if (item is! Map) continue;
      final stream = _parseVideoStream(Map<String, dynamic>.from(item));
      if (stream != null) videoStreams.add(stream);
    }
  }
  if (videoStreams.isEmpty) {
    throw BiliException(
      BiliErrorType.invalidResponse,
      message: '接口未返回可用的视频流',
    );
  }

  final audioStreams = <BiliAudioStream>[];
  final rawAudios = dash['audio'];
  if (rawAudios is List) {
    for (final item in rawAudios) {
      if (item is! Map) continue;
      final stream = _parseAudioStream(
        Map<String, dynamic>.from(item),
      );
      if (stream != null) audioStreams.add(stream);
    }
  }

  final dolbyAudio = _parseDolby(dash['dolby'] ?? data['dolby']);
  final flacAudio = _parseFlac(dash['flac'] ?? data['flac']);
  final rawQualities = _parseSupportFormats(data['support_formats']);
  final qualities = _normalizeQualities(rawQualities, videoStreams);

  return BiliPlayInfo(
    duration: _parseDuration(data, dash),
    qualities: qualities,
    videoStreams: List.unmodifiable(videoStreams),
    audioStreams: List.unmodifiable(audioStreams),
    dolbyAudio: dolbyAudio,
    flacAudio: flacAudio,
  );
}

/// 合并首次 playurl 与补取 playurl 的结果，流按画质 + 编码去重，新流覆盖旧地址。
BiliPlayInfo mergePlayInfo(BiliPlayInfo current, BiliPlayInfo patch) {
  final videos = List<BiliVideoStream>.of(current.videoStreams);
  for (final stream in patch.videoStreams) {
    final index = videos.indexWhere(
      (item) => item.qn == stream.qn && item.codecid == stream.codecid,
    );
    if (index >= 0) {
      videos[index] = stream;
    } else {
      videos.add(stream);
    }
  }

  final audios = List<BiliAudioStream>.of(current.audioStreams);
  for (final stream in patch.audioStreams) {
    final index = audios.indexWhere((item) => item.id == stream.id);
    if (index >= 0) {
      if (stream.bandwidth >= audios[index].bandwidth) {
        audios[index] = stream;
      }
    } else {
      audios.add(stream);
    }
  }

  final qualityMap = <int, BiliQuality>{
    for (final quality in current.qualities) quality.qn: quality,
    for (final quality in patch.qualities) quality.qn: quality,
  };
  final qualities = _normalizeQualities(
    qualityMap.values.toList(),
    videos,
  );

  return BiliPlayInfo(
    duration: patch.duration > 0 ? patch.duration : current.duration,
    qualities: qualities,
    videoStreams: List.unmodifiable(videos),
    audioStreams: List.unmodifiable(audios),
    dolbyAudio: patch.dolbyAudio ?? current.dolbyAudio,
    flacAudio: patch.flacAudio ?? current.flacAudio,
  );
}

/// 纯选择逻辑：未指定时选最高画质、编码 AVC > HEVC > AV1、音频优先普通音频最高码率。
BiliStreamSelection selectStreams(
  BiliPlayInfo info, {
  int? qn,
  BiliCodec? codec,
  int? audioId,
}) {
  if (info.videoStreams.isEmpty) {
    throw BiliException(
      BiliErrorType.invalidResponse,
      message: '未找到可用的视频流',
    );
  }
  final qualityQns = info.qualities.map((quality) => quality.qn).toSet();
  var qnPool = info.videoStreams
      .where(
        (stream) =>
            stream.hasUrl &&
            (qualityQns.isEmpty || qualityQns.contains(stream.qn)),
      )
      .toList();
  if (qnPool.isEmpty) {
    qnPool = info.videoStreams.where((stream) => stream.hasUrl).toList();
  }
  if (qnPool.isEmpty) {
    throw BiliException(
      BiliErrorType.invalidResponse,
      message: '未找到可用的视频流',
    );
  }

  final availableQns = qnPool.map((stream) => stream.qn).toSet();
  final maxQn = availableQns.reduce(math.max);
  int targetQn;
  if (qn != null && availableQns.contains(qn)) {
    targetQn = qn;
  } else if (qn != null) {
    final notHigher = availableQns.where((value) => value <= qn).toList();
    targetQn = notHigher.isEmpty ? maxQn : notHigher.reduce(math.max);
  } else {
    targetQn = maxQn;
  }

  final qnStreams = qnPool
      .where((stream) => stream.qn == targetQn)
      .toList();
  final selectedVideo = _pickVideoStream(qnStreams, codec);
  if (selectedVideo == null) {
    throw BiliException(
      BiliErrorType.invalidResponse,
      message: '未找到可用的视频流',
    );
  }

  BiliQuality? selectedQuality;
  for (final quality in info.qualities) {
    if (quality.qn == targetQn) {
      selectedQuality = quality;
      break;
    }
  }
  selectedQuality ??= BiliQuality(
    qn: targetQn,
    description: biliQualityName(targetQn),
  );

  BiliAudioStream? selectedAudio;
  if (audioId != null) {
    final matches = info.allAudioStreams
        .where((stream) => stream.id == audioId && stream.hasUrl)
        .toList();
    if (matches.isNotEmpty) {
      matches.sort(_compareAudioByBandwidth);
      selectedAudio = matches.first;
    }
  }
  selectedAudio ??= info.selectedAudio;
  if (selectedAudio == null || !selectedAudio.hasUrl) {
    throw BiliException(
      BiliErrorType.invalidResponse,
      message: '未找到可用的音频流',
    );
  }

  return BiliStreamSelection(
    video: selectedVideo,
    audio: selectedAudio,
    quality: selectedQuality,
    codec: selectedVideo.codec,
    requestedQn: qn,
    requestedCodec: codec,
    requestedAudioId: audioId,
  );
}

BiliVideoStream? _pickVideoStream(
  List<BiliVideoStream> streams,
  BiliCodec? requestedCodec,
) {
  if (streams.isEmpty) return null;
  if (requestedCodec != null &&
      requestedCodec != BiliCodec.unknown) {
    final matches = streams
        .where((stream) => stream.codec == requestedCodec)
        .toList();
    if (matches.isNotEmpty) {
      matches.sort(
        (a, b) => b.bandwidth.compareTo(a.bandwidth),
      );
      return matches.first;
    }
  }
  final sorted = List<BiliVideoStream>.of(streams)
    ..sort(compareVideoStreamsByPreference);
  return sorted.first;
}

int _compareAudioByBandwidth(BiliAudioStream a, BiliAudioStream b) {
  final bandwidth = b.bandwidth.compareTo(a.bandwidth);
  return bandwidth != 0 ? bandwidth : b.id.compareTo(a.id);
}

List<BiliQuality> _parseSupportFormats(Object? raw) {
  if (raw is! List) return const [];
  final result = <BiliQuality>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final qn = _intValue(item['quality'] ?? item['qn']);
    if (qn <= 0) continue;
    final description = _firstNonEmpty([
      _stringValue(item['new_description']),
      _stringValue(item['description']),
      _stringValue(item['display_desc']),
      biliQualityName(qn),
    ]);
    final display = _stringValue(item['display_desc']);
    result.add(
      BiliQuality(
        qn: qn,
        description: description,
        displayDesc: display.isEmpty ? null : display,
      ),
    );
  }
  return result;
}

List<BiliQuality> _normalizeQualities(
  List<BiliQuality> rawQualities,
  List<BiliVideoStream> videos,
) {
  final result = <int, BiliQuality>{};
  if (videos.isEmpty) {
    for (final quality in rawQualities) {
      result[quality.qn] = quality;
    }
  } else {
    final maxVideoQn = videos.map((stream) => stream.qn).reduce(math.max);
    for (final quality in rawQualities) {
      if (quality.qn <= 0 || quality.qn > maxVideoQn) continue;
      result[quality.qn] = quality;
    }
    if (result.isEmpty) {
      for (final stream in videos) {
        if (stream.qn <= 0) continue;
        result.putIfAbsent(
          stream.qn,
          () => BiliQuality(
            qn: stream.qn,
            description: biliQualityName(stream.qn),
          ),
        );
      }
    }
  }
  final list = result.values.toList()
    ..sort((a, b) => b.qn.compareTo(a.qn));
  return List.unmodifiable(list);
}

BiliVideoStream? _parseVideoStream(Map<String, dynamic> map) {
  final url = _parsePrimaryUrl(map);
  if (url.isEmpty) return null;
  final codecid = _intValue(map['codecid']);
  return BiliVideoStream(
    qn: _intValue(map['id'] ?? map['qn']),
    baseUrl: url,
    backupUrls: _parseBackupUrls(map),
    bandwidth: _intValue(map['bandwidth']),
    codecid: codecid,
    codec: BiliCodec.fromCodecid(codecid),
    width: _intValue(map['width']),
    height: _intValue(map['height']),
    frameRate: _parseFrameRate(map['frameRate'] ?? map['frame_rate']),
    mimeType: _stringValue(map['mimeType'] ?? map['mime_type']),
    codecs: _stringValue(map['codecs']),
  );
}

BiliAudioStream? _parseAudioStream(
  Map<String, dynamic> map, {
  int? fallbackId,
}) {
  final url = _parsePrimaryUrl(map);
  if (url.isEmpty) return null;
  final id = _intValue(map['id']);
  return BiliAudioStream(
    id: id > 0 ? id : (fallbackId ?? 0),
    baseUrl: url,
    backupUrls: _parseBackupUrls(map),
    bandwidth: _intValue(map['bandwidth']),
    codecs: _stringValue(map['codecs']),
    mimeType: _stringValue(map['mimeType'] ?? map['mime_type']),
  );
}

BiliAudioStream? _parseDolby(Object? raw) {
  final map = _asMap(raw);
  final audioRaw = map == null ? raw : map['audio'];
  return _pickAudioFrom(audioRaw, fallbackId: 30250);
}

BiliAudioStream? _parseFlac(Object? raw) {
  final map = _asMap(raw);
  if (map == null) return _pickAudioFrom(raw, fallbackId: 30251);
  final hasAudioKey = map.containsKey('audio');
  final audioRaw = hasAudioKey ? map['audio'] : map;
  return _pickAudioFrom(audioRaw, fallbackId: 30251);
}

BiliAudioStream? _pickAudioFrom(Object? raw, {required int fallbackId}) {
  final candidates = <BiliAudioStream>[];
  if (raw is Map) {
    final stream = _parseAudioStream(
      Map<String, dynamic>.from(raw),
      fallbackId: fallbackId,
    );
    if (stream != null) candidates.add(stream);
  } else if (raw is List) {
    for (final item in raw) {
      if (item is! Map) continue;
      final stream = _parseAudioStream(
        Map<String, dynamic>.from(item),
        fallbackId: fallbackId,
      );
      if (stream != null) candidates.add(stream);
    }
  }
  if (candidates.isEmpty) return null;
  candidates.sort(_compareAudioByBandwidth);
  return candidates.first;
}

String _parsePrimaryUrl(Map<String, dynamic> map) {
  final base = _stringValue(map['baseUrl'] ?? map['base_url']);
  if (base.isNotEmpty) return base;
  final backups = _parseBackupUrls(map);
  return backups.isEmpty ? '' : backups.first;
}

List<String> _parseBackupUrls(Map<String, dynamic> map) {
  final raw = map['backupUrl'] ?? map['backup_url'];
  if (raw is List) {
    return raw
        .map(_stringValue)
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }
  final text = _stringValue(raw);
  return text.isEmpty ? const [] : [text];
}

double _parseFrameRate(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final text = value.trim();
    if (text.contains('/')) {
      final parts = text.split('/');
      if (parts.length == 2) {
        final numerator = double.tryParse(parts[0].trim());
        final denominator = double.tryParse(parts[1].trim());
        if (numerator != null &&
            denominator != null &&
            denominator != 0) {
          return numerator / denominator;
        }
      }
    }
    return double.tryParse(text) ?? 0;
  }
  return 0;
}

int _parseDuration(Map<String, dynamic> data, Map<String, dynamic> dash) {
  final dashDuration = _intValue(dash['duration']);
  if (dashDuration > 0) return dashDuration;
  final timeLength = _intValue(data['timelength']);
  if (timeLength > 0) return (timeLength / 1000).round();
  return 0;
}

Map<String, dynamic>? _asMap(Object? value) {
  return value is Map ? Map<String, dynamic>.from(value) : null;
}

int _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

String _stringValue(Object? value) => value == null ? '' : '$value'.trim();

String _firstNonEmpty(List<String> values) {
  for (final value in values) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return '';
}
