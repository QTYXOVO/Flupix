// X（Twitter）媒体下载使用的数据模型。

enum XdlMediaKind { photo, video, gif }

class XdlMediaVariant {
  const XdlMediaVariant({
    required this.url,
    this.bitrate = 0,
    this.contentType,
  });

  final String url;
  final int bitrate;
  final String? contentType;
}

class XdlMedia {
  const XdlMedia({
    required this.index,
    required this.kind,
    required this.url,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.durationMs,
    this.variants = const [],
  });

  /// 在推文内的序号，从 1 开始。
  final int index;
  final XdlMediaKind kind;

  /// 图片为原图地址；视频 / 动图为封面地址。
  final String url;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
  final int? durationMs;
  final List<XdlMediaVariant> variants;

  /// 视频 / 动图的最佳变体：优先 mp4，其次码率最高。
  XdlMediaVariant? get bestVariant {
    if (variants.isEmpty) return null;
    final mp4 = variants
        .where((variant) => (variant.contentType ?? '').contains('mp4'))
        .toList();
    final candidates = mp4.isEmpty
        ? List<XdlMediaVariant>.of(variants)
        : mp4;
    candidates.sort((a, b) => b.bitrate.compareTo(a.bitrate));
    return candidates.first;
  }

  String get downloadUrl {
    if (kind == XdlMediaKind.photo) return url;
    return bestVariant?.url ?? url;
  }

  String get previewUrl {
    if (kind == XdlMediaKind.photo) return url;
    return thumbnailUrl ?? url;
  }
}

class XdlTweet {
  const XdlTweet({
    required this.id,
    required this.text,
    required this.authorName,
    required this.screenName,
    this.avatarUrl,
    this.createdAt,
    this.media = const [],
  });

  final String id;
  final String text;
  final String authorName;
  final String screenName;
  final String? avatarUrl;
  final DateTime? createdAt;
  final List<XdlMedia> media;

  bool get hasMedia => media.isNotEmpty;
}

class XdlUser {
  const XdlUser({
    required this.id,
    required this.screenName,
    required this.name,
    this.avatarUrl,
    this.mediaCount,
  });

  final String id;
  final String screenName;
  final String name;
  final String? avatarUrl;
  final int? mediaCount;
}

class XdlMediaPage {
  const XdlMediaPage({required this.tweets, this.nextCursor});

  final List<XdlTweet> tweets;
  final String? nextCursor;
}

class XdlTweetRef {
  const XdlTweetRef({required this.id, this.screenName});

  final String id;
  final String? screenName;
}

/// 用户媒体归档所需的登录凭据。
class XdlCredentials {
  const XdlCredentials({required this.authToken, required this.ct0});

  final String authToken;
  final String ct0;

  bool get isConfigured => authToken.trim().isNotEmpty && ct0.trim().isNotEmpty;
}
