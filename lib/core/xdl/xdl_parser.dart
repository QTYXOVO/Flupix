import 'xdl_models.dart';
import 'xdl_url.dart';

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

List<Map<String, dynamic>> _asMapList(Object? value) {
  if (value is! List) return const [];
  return value.map(_asMap).whereType<Map<String, dynamic>>().toList();
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

String _asString(Object? value) => value is String ? value : '';

/// 去掉图片地址上已有的 `name` 参数，交给下载器统一取原图。
String _originalPhotoUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  if (!uri.queryParameters.containsKey('name')) return url;
  final index = url.indexOf('?');
  return index < 0 ? url : url.substring(0, index);
}

/// 解析 X / Twitter 返回的 JSON 结构。所有解析失败都以空值返回，由上层提示。
abstract final class XdlParser {
  /// 解析 cdn.syndication.twimg.com 的单条推文响应。
  static XdlTweet parseSyndication(Map<String, dynamic> json) {
    final user = _asMap(json['user']);
    final id = _asString(json['id_str']);
    final media = <XdlMedia>[];

    final details = _asMapList(json['mediaDetails']);
    for (var i = 0; i < details.length; i++) {
      final parsed = _parseMediaEntry(details[i], i + 1);
      if (parsed != null) media.add(parsed);
    }

    if (media.isEmpty) {
      final photos = _asMapList(json['photos']);
      for (var i = 0; i < photos.length; i++) {
        final url = _asString(photos[i]['url']);
        if (url.isEmpty) continue;
        media.add(
          XdlMedia(
            index: i + 1,
            kind: XdlMediaKind.photo,
            url: _originalPhotoUrl(url),
            width: _asInt(photos[i]['width']),
            height: _asInt(photos[i]['height']),
          ),
        );
      }
    }

    return XdlTweet(
      id: id,
      text: _asString(json['text']),
      authorName: _asString(user?['name']),
      screenName: _asString(user?['screen_name']),
      avatarUrl: _asString(user?['profile_image_url_https']).isEmpty
          ? null
          : _asString(user?['profile_image_url_https']),
      createdAt: parseTwitterTime(_asString(json['created_at'])),
      media: media,
    );
  }

  /// 解析 GraphQL UserByScreenName / UserByRestId 的用户信息。
  static XdlUser? parseGraphQLUser(Map<String, dynamic> json) {
    final result = _asMap(_asMap(_asMap(json['data'])?['user'])?['result']);
    if (result == null) return null;
    final core = _asMap(result['core']);
    final legacy = _asMap(result['legacy']);
    final avatar = _asMap(result['avatar']);
    final screenName = _asString(core?['screen_name']).isNotEmpty
        ? _asString(core?['screen_name'])
        : _asString(legacy?['screen_name']);
    final id = _asString(result['rest_id']).isNotEmpty
        ? _asString(result['rest_id'])
        : _asString(legacy?['id_str']);
    if (id.isEmpty || screenName.isEmpty) return null;
    return XdlUser(
      id: id,
      screenName: screenName,
      name: _asString(core?['name']).isNotEmpty
          ? _asString(core?['name'])
          : _asString(legacy?['name']),
      avatarUrl: _asString(avatar?['image_url']).isNotEmpty
          ? _asString(avatar?['image_url'])
          : _asString(legacy?['profile_image_url_https']),
      mediaCount: _asInt(legacy?['media_count']),
    );
  }

  /// 解析 GraphQL UserMedia 时间线的一页。
  static XdlMediaPage parseUserMediaPage(Map<String, dynamic> json) {
    final userResult = _asMap(_asMap(_asMap(json['data'])?['user'])?['result']);
    if (userResult == null) return const XdlMediaPage(tweets: []);

    final timeline =
        _asMap(_asMap(userResult['timeline_v2'])?['timeline']) ??
        _asMap(userResult['timeline']);
    final instructions = _asMapList(timeline?['instructions']);

    final tweets = <XdlTweet>[];
    final seen = <String>{};
    String? cursor;

    void addResult(Object? raw) {
      final tweet = _parseTweetResult(raw);
      if (tweet == null) return;
      if (tweet.id.isEmpty || !seen.add(tweet.id)) return;
      tweets.add(tweet);
    }

    void collectItem(Map<String, dynamic> item) {
      final content = _asMap(item['item']);
      final results = _asMap(_asMap(content?['itemContent'])?['tweet_results']);
      if (results != null) addResult(results['result']);
    }

    for (final instruction in instructions) {
      for (final entry in _asMapList(instruction['entries'])) {
        final content = _asMap(entry['content']);
        if (content == null) continue;
        final type =
            _asString(content['__typename']).isNotEmpty
            ? _asString(content['__typename'])
            : _asString(content['entryType']);
        if (type.contains('Cursor')) {
          if (_asString(content['cursorType']) == 'Bottom') {
            cursor = _asString(content['value']);
          }
          continue;
        }
        final results = _asMap(_asMap(content['itemContent'])?['tweet_results']);
        if (results != null) addResult(results['result']);
        for (final module in _asMapList(content['items'])) {
          collectItem(module);
        }
      }
      for (final item in _asMapList(instruction['moduleItems'])) {
        collectItem(item);
      }
      for (final item in _asMapList(instruction['items'])) {
        collectItem(item);
      }
    }

    return XdlMediaPage(
      tweets: tweets,
      nextCursor: cursor == null || cursor.isEmpty ? null : cursor,
    );
  }

  static XdlTweet? _parseTweetResult(Object? raw) {
    var result = _asMap(raw);
    if (result == null) return null;
    final typename = _asString(result['__typename']);
    if (typename == 'TweetTombstone') return null;
    if (typename == 'TweetWithVisibilityResults') {
      result = _asMap(result['tweet']);
      if (result == null) return null;
    }

    final legacy = _asMap(result['legacy']);
    final id = _asString(result['rest_id']).isNotEmpty
        ? _asString(result['rest_id'])
        : _asString(legacy?['id_str']);
    if (id.isEmpty) return null;

    final noteResult = _asMap(
      _asMap(_asMap(result['note_tweet'])?['note_tweet_results'])?['result'],
    );
    final text = _asString(noteResult?['text']).isNotEmpty
        ? _asString(noteResult?['text'])
        : _asString(legacy?['full_text']);

    final userResult = _asMap(
      _asMap(result['core'])?['user_results'],
    )?['result'];
    final user = _asMap(userResult);
    final core = _asMap(user?['core']);
    final userLegacy = _asMap(user?['legacy']);
    final avatar = _asMap(user?['avatar']);

    final mediaEntries =
        _asMapList(_asMap(legacy?['extended_entities'])?['media']).isNotEmpty
        ? _asMapList(_asMap(legacy?['extended_entities'])?['media'])
        : _asMapList(_asMap(legacy?['entities'])?['media']);
    final media = <XdlMedia>[];
    for (var i = 0; i < mediaEntries.length; i++) {
      final parsed = _parseMediaEntry(mediaEntries[i], i + 1);
      if (parsed != null) media.add(parsed);
    }

    return XdlTweet(
      id: id,
      text: text,
      authorName: _asString(core?['name']).isNotEmpty
          ? _asString(core?['name'])
          : _asString(userLegacy?['name']),
      screenName: _asString(core?['screen_name']).isNotEmpty
          ? _asString(core?['screen_name'])
          : _asString(userLegacy?['screen_name']),
      avatarUrl: _asString(avatar?['image_url']).isNotEmpty
          ? _asString(avatar?['image_url'])
          : _asString(userLegacy?['profile_image_url_https']),
      createdAt: parseTwitterTime(_asString(legacy?['created_at'])),
      media: media,
    );
  }

  static XdlMedia? _parseMediaEntry(Map<String, dynamic> entry, int index) {
    final type = _asString(entry['type']);
    final rawUrl = _asString(entry['media_url_https']).isNotEmpty
        ? _asString(entry['media_url_https'])
        : _asString(entry['media_url']);
    if (rawUrl.isEmpty) return null;

    final kind = switch (type) {
      'video' => XdlMediaKind.video,
      'animated_gif' => XdlMediaKind.gif,
      _ => XdlMediaKind.photo,
    };

    final original = _asMap(entry['original_info']);
    final large = _asMap(_asMap(entry['sizes'])?['large']);
    final width = _asInt(original?['width'] ?? large?['w'] ?? entry['width']);
    final height = _asInt(original?['height'] ?? large?['h'] ?? entry['height']);

    final videoInfo = _asMap(entry['video_info']) ?? _asMap(entry['video']);
    final variants = <XdlMediaVariant>[];
    for (final variant in _asMapList(videoInfo?['variants'])) {
      final url = _asString(variant['url']);
      if (url.isEmpty) continue;
      variants.add(
        XdlMediaVariant(
          url: url,
          bitrate: _asInt(variant['bitrate']) ?? 0,
          contentType: _asString(variant['content_type']).isEmpty
              ? null
              : _asString(variant['content_type']),
        ),
      );
    }

    return XdlMedia(
      index: index,
      kind: kind,
      url: kind == XdlMediaKind.photo ? _originalPhotoUrl(rawUrl) : rawUrl,
      thumbnailUrl: kind == XdlMediaKind.photo ? null : rawUrl,
      width: width,
      height: height,
      durationMs: _asInt(videoInfo?['duration_millis']),
      variants: variants,
    );
  }
}
