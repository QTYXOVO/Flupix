// B 站协议层使用的数据模型。

import 'dart:math' as math;

/// 登录凭据容器；字段名与 B 站 Cookie 保持一致，仅供内存与安全存储使用。
class BiliCredential {
  const BiliCredential({
    this.sessdata,
    this.biliJct,
    this.dedeUserId,
    this.dedeUserIdCkMd5,
    this.buvid3,
    this.buvid4,
    this.acTimeValue,
    this.refreshToken,
  });

  final String? sessdata;
  final String? biliJct;
  final String? dedeUserId;
  final String? dedeUserIdCkMd5;
  final String? buvid3;
  final String? buvid4;
  final String? acTimeValue;

  /// 扫码登录返回的 refresh_token，用于刷新登录态。
  final String? refreshToken;

  bool get hasSession => (sessdata ?? '').trim().isNotEmpty;

  /// 拼接请求使用的 Cookie 头；空字段自动忽略。
  String toCookieHeader() {
    final parts = <String>[];
    void add(String name, String? value) {
      final text = value?.trim() ?? '';
      if (text.isNotEmpty) parts.add('$name=$text');
    }

    add('SESSDATA', sessdata);
    add('bili_jct', biliJct);
    add('DedeUserID', dedeUserId);
    add('DedeUserID__ckMd5', dedeUserIdCkMd5);
    add('buvid3', buvid3);
    add('buvid4', buvid4);
    add('ac_time_value', acTimeValue);
    return parts.join('; ');
  }

  Map<String, dynamic> toJson() => {
    'sessdata': sessdata ?? '',
    'biliJct': biliJct ?? '',
    'dedeUserId': dedeUserId ?? '',
    'dedeUserIdCkMd5': dedeUserIdCkMd5 ?? '',
    'buvid3': buvid3 ?? '',
    'buvid4': buvid4 ?? '',
    'acTimeValue': acTimeValue ?? '',
    'refreshToken': refreshToken ?? '',
  };

  /// 同时兼容本模型的 camelCase 字段与 B 站 Cookie 字段名。
  factory BiliCredential.fromJson(Map<String, dynamic> json) {
    String? read(String camel, List<String> aliases) {
      for (final key in [camel, ...aliases]) {
        final value = json[key];
        if (value == null) continue;
        final text = '$value'.trim();
        if (text.isNotEmpty) return text;
      }
      return null;
    }

    return BiliCredential(
      sessdata: read('sessdata', const ['SESSDATA']),
      biliJct: read('biliJct', const ['bili_jct']),
      dedeUserId: read('dedeUserId', const ['DedeUserID']),
      dedeUserIdCkMd5: read('dedeUserIdCkMd5', const ['DedeUserID__ckMd5']),
      buvid3: read('buvid3', const ['buvid3']),
      buvid4: read('buvid4', const ['buvid4']),
      acTimeValue: read('acTimeValue', const ['ac_time_value']),
      refreshToken: read('refreshToken', const ['refresh_token']),
    );
  }
}

/// 当前登录用户信息。
class BiliUser {
  const BiliUser({
    required this.mid,
    required this.uname,
    this.face,
    this.isLogin = false,
    this.vipStatus = 0,
  });

  const BiliUser.guest()
    : mid = 0,
      uname = '',
      face = null,
      isLogin = false,
      vipStatus = 0;

  final int mid;
  final String uname;
  final String? face;
  final bool isLogin;
  final int vipStatus;

  bool get isVip => vipStatus == 1;

  factory BiliUser.fromNavData(Map<String, dynamic> data) {
    int parseInt(Object? value) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse('${value ?? ''}') ?? 0;
    }

    final faceText = '${data['face'] ?? ''}'.trim();
    return BiliUser(
      mid: parseInt(data['mid']),
      uname: '${data['uname'] ?? ''}'.trim(),
      face: faceText.isEmpty ? null : faceText,
      isLogin: data['isLogin'] == true,
      vipStatus: parseInt(data['vipStatus']),
    );
  }
}

/// 视频链接解析结果；[shortUri] 非空时表示尚未展开的短链。
class BiliVideoRef {
  const BiliVideoRef({
    this.bvid,
    this.aid,
    this.page,
    this.shortUri,
  });

  final String? bvid;
  final int? aid;

  /// 链接中的分 P 参数 `p`，未提供时为 null。
  final int? page;
  final Uri? shortUri;

  bool get isShort => shortUri != null;

  bool get hasId =>
      (bvid != null && bvid!.trim().isNotEmpty) || (aid != null && aid! > 0);

  @override
  String toString() {
    if (isShort) return 'BiliVideoRef(short: $shortUri)';
    final id = bvid != null && bvid!.isNotEmpty ? bvid : 'av$aid';
    return 'BiliVideoRef($id${page == null ? '' : ', p=$page'})';
  }
}

/// 视频分 P 信息。
class BiliPage {
  const BiliPage({
    required this.cid,
    required this.page,
    required this.part,
    required this.duration,
  });

  final int cid;
  final int page;
  final String part;

  /// 分 P 时长（秒）。
  final int duration;
}

/// 视频详情。
class BiliVideoInfo {
  const BiliVideoInfo({
    required this.bvid,
    required this.aid,
    required this.title,
    required this.ownerName,
    required this.duration,
    required this.coverUrl,
    required this.pages,
  });

  final String bvid;
  final int aid;
  final String title;
  final String ownerName;

  /// 视频总时长（秒）。
  final int duration;
  final String coverUrl;
  final List<BiliPage> pages;

  BiliPage? get firstPage => pages.isEmpty ? null : pages.first;

  BiliPage? pageAt(int pageNumber) {
    for (final page in pages) {
      if (page.page == pageNumber) return page;
    }
    return null;
  }
}

/// 可选画质档位。
class BiliQuality {
  const BiliQuality({
    required this.qn,
    required this.description,
    this.displayDesc,
  });

  final int qn;
  final String description;
  final String? displayDesc;

  String get label {
    final text = description.trim();
    if (text.isNotEmpty) return text;
    final display = displayDesc?.trim() ?? '';
    if (display.isNotEmpty) return display;
    return biliQualityName(qn);
  }
}

/// 未知画质码时的兜底名称。
String biliQualityName(int qn) => switch (qn) {
  127 => '8K 超高清',
  126 => '杜比视界',
  125 => 'HDR 真彩',
  120 => '4K 超清',
  116 => '1080P60 高帧率',
  112 => '1080P+ 高码率',
  80 => '1080P 高清',
  74 => '720P60 高帧率',
  64 => '720P 高清',
  32 => '480P 清晰',
  16 => '360P 流畅',
  _ => '画质 $qn',
};

/// 视频编码类型，默认优先级为 AVC > HEVC > AV1。
enum BiliCodec {
  avc(7, 'AVC'),
  hevc(12, 'HEVC'),
  av1(13, 'AV1'),
  unknown(0, '未知编码');

  const BiliCodec(this.codecid, this.label);

  final int codecid;
  final String label;

  static BiliCodec fromCodecid(int? codecid) => switch (codecid) {
    7 => BiliCodec.avc,
    12 => BiliCodec.hevc,
    13 => BiliCodec.av1,
    _ => BiliCodec.unknown,
  };
}

const List<BiliCodec> defaultCodecPriority = [
  BiliCodec.avc,
  BiliCodec.hevc,
  BiliCodec.av1,
];

int codecPriorityIndex(BiliCodec codec) {
  final index = defaultCodecPriority.indexOf(codec);
  return index < 0 ? defaultCodecPriority.length : index;
}

/// 按默认编码优先级与码率比较视频流。
int compareVideoStreamsByPreference(BiliVideoStream a, BiliVideoStream b) {
  final priority = codecPriorityIndex(
    a.codec,
  ).compareTo(codecPriorityIndex(b.codec));
  if (priority != 0) return priority;
  return b.bandwidth.compareTo(a.bandwidth);
}

/// 单个 DASH 视频流。
class BiliVideoStream {
  const BiliVideoStream({
    required this.qn,
    required this.baseUrl,
    this.backupUrls = const [],
    required this.bandwidth,
    required this.codecid,
    this.codec = BiliCodec.unknown,
    this.width = 0,
    this.height = 0,
    this.frameRate = 0,
    this.mimeType = '',
    this.codecs = '',
  });

  /// 对应画质 id（如 80 表示 1080P）。
  final int qn;
  final String baseUrl;
  final List<String> backupUrls;
  final int bandwidth;
  final int codecid;
  final BiliCodec codec;
  final int width;
  final int height;
  final double frameRate;
  final String mimeType;
  final String codecs;

  /// 优先主地址，主地址为空时回退到第一个非空备用地址。
  String get url {
    final primary = baseUrl.trim();
    if (primary.isNotEmpty) return primary;
    for (final item in backupUrls) {
      final value = item.trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  bool get hasUrl => url.isNotEmpty;

  /// 估算下载大小（字节）：bandwidth * durationSeconds / 8。
  int estimateSizeBytes(int durationSeconds) {
    if (durationSeconds <= 0 || bandwidth <= 0) return 0;
    return (bandwidth * durationSeconds / 8).round();
  }
}

/// 单个音频流，包含普通音频与杜比 / FLAC 音频。
class BiliAudioStream {
  const BiliAudioStream({
    required this.id,
    required this.baseUrl,
    this.backupUrls = const [],
    required this.bandwidth,
    this.codecs = '',
    this.mimeType = '',
  });

  /// B 站音频流 id：30280/30232/30216 为普通音频，30250 杜比，30251 FLAC。
  final int id;
  final String baseUrl;
  final List<String> backupUrls;
  final int bandwidth;
  final String codecs;
  final String mimeType;

  String get url {
    final primary = baseUrl.trim();
    if (primary.isNotEmpty) return primary;
    for (final item in backupUrls) {
      final value = item.trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  bool get hasUrl => url.isNotEmpty;

  bool get isNormal => id == 30280 || id == 30232 || id == 30216;
  bool get isDolby => id == 30250;
  bool get isFlac => id == 30251;

  int estimateSizeBytes(int durationSeconds) {
    if (durationSeconds <= 0 || bandwidth <= 0) return 0;
    return (bandwidth * durationSeconds / 8).round();
  }
}

/// playurl 解析结果。
class BiliPlayInfo {
  const BiliPlayInfo({
    required this.duration,
    required this.qualities,
    required this.videoStreams,
    required this.audioStreams,
    this.dolbyAudio,
    this.flacAudio,
  });

  final int duration;

  /// 以 support_formats 为准、过滤掉权限外档位并按画质从高到低排序。
  final List<BiliQuality> qualities;
  final List<BiliVideoStream> videoStreams;

  /// dash.audio 中的普通音频流。
  final List<BiliAudioStream> audioStreams;
  final BiliAudioStream? dolbyAudio;
  final BiliAudioStream? flacAudio;

  List<BiliQuality> get availableQualities => qualities;

  List<BiliAudioStream> get allAudioStreams => [
    ...audioStreams,
    ?dolbyAudio,
    ?flacAudio,
  ];

  bool get hasVideo => videoStreams.any((stream) => stream.hasUrl);

  bool hasVideoForQuality(int qn, {BiliCodec? codec}) {
    return videoStreams.any(
      (stream) =>
          stream.hasUrl &&
          stream.qn == qn &&
          (codec == null ||
              codec == BiliCodec.unknown ||
              stream.codec == codec),
    );
  }

  /// 默认视频流：最高可用画质，编码优先 AVC > HEVC > AV1。
  BiliVideoStream? get selectedVideo {
    final qualityQns = qualities.map((quality) => quality.qn).toSet();
    var pool = videoStreams
        .where((stream) => stream.hasUrl && qualityQns.contains(stream.qn))
        .toList();
    if (pool.isEmpty) {
      pool = videoStreams.where((stream) => stream.hasUrl).toList();
    }
    if (pool.isEmpty) return null;
    final maxQn = pool.map((stream) => stream.qn).reduce(math.max);
    final atMax = pool.where((stream) => stream.qn == maxQn).toList()
      ..sort(compareVideoStreamsByPreference);
    return atMax.first;
  }

  /// 默认音频流：普通音频中码率最高者；普通音频缺失时回退杜比 / FLAC。
  BiliAudioStream? get selectedAudio {
    if (audioStreams.isNotEmpty) {
      final normal = audioStreams
          .where((stream) => stream.hasUrl && stream.isNormal)
          .toList();
      final pool = normal.isNotEmpty
          ? normal
          : audioStreams.where((stream) => stream.hasUrl).toList();
      if (pool.isNotEmpty) {
        pool.sort((a, b) {
          final bandwidth = b.bandwidth.compareTo(a.bandwidth);
          return bandwidth != 0 ? bandwidth : b.id.compareTo(a.id);
        });
        return pool.first;
      }
    }
    if (dolbyAudio != null && dolbyAudio!.hasUrl) return dolbyAudio;
    if (flacAudio != null && flacAudio!.hasUrl) return flacAudio;
    return null;
  }
}

/// 一次具体的流选择结果，携带请求值与实际值的差异信息。
class BiliStreamSelection {
  const BiliStreamSelection({
    required this.video,
    required this.audio,
    required this.quality,
    required this.codec,
    this.requestedQn,
    this.requestedCodec,
    this.requestedAudioId,
  });

  final BiliVideoStream video;
  final BiliAudioStream audio;
  final BiliQuality quality;
  final BiliCodec codec;
  final int? requestedQn;
  final BiliCodec? requestedCodec;
  final int? requestedAudioId;

  bool get qualityFellBack =>
      requestedQn != null && requestedQn != video.qn;

  bool get codecFellBack =>
      requestedCodec != null &&
      requestedCodec != BiliCodec.unknown &&
      requestedCodec != codec;

  bool get audioFellBack =>
      requestedAudioId != null && requestedAudioId != audio.id;

  bool get hasFallback => qualityFellBack || codecFellBack || audioFellBack;

  /// 视频流与音频流合计的估算大小（字节）。
  int estimateSizeBytes(int durationSeconds) =>
      video.estimateSizeBytes(durationSeconds) +
      audio.estimateSizeBytes(durationSeconds);
}
