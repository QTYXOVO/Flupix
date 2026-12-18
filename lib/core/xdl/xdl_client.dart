import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../eh/eh_cookie_store.dart';
import '../error_log.dart';
import '../pixiv_auth.dart';
import '../platform_capabilities.dart';
import 'xdl_models.dart';
import 'xdl_parser.dart';
import 'xdl_url.dart';

enum XdlErrorKind {
  network,
  unauthorized,
  forbidden,
  rateLimited,
  notFound,
  endpointChanged,
  invalidResponse,
}

class XdlException implements Exception {
  const XdlException(this.kind, {this.detail, this.statusCode});

  final XdlErrorKind kind;
  final String? detail;
  final int? statusCode;

  @override
  String toString() =>
      'XdlException(${kind.name}${statusCode == null ? '' : ': $statusCode'})';
}

/// 读取应用现有的代理配置；仅 Windows 生效，Android 依赖系统 VPN。
Future<String?> resolveXdlProxy() async {
  if (!AppCapabilities.supportsSystemProxy) return null;
  final configured =
      await PixivProxyStore().load() ?? await EhCookieStore.loadProxy();
  if (configured != null && configured.trim().isNotEmpty) {
    return configured.trim();
  }
  return readSystemProxy();
}

/// X（Twitter）请求客户端。
///
/// 单条推文走公开的 syndication 接口，无需 Cookie；用户媒体时间线走 GraphQL，
/// 需要 [XdlCredentials]。所有请求共用同一套代理设置。
class XdlClient {
  XdlClient({String? proxy, http.Client? httpClient})
    : _proxy = proxy,
      _client = httpClient ?? _buildClient(proxy);

  static const String _guestBearer =
      'AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36';
  static const String _host = 'https://x.com';
  static const Duration _requestTimeout = Duration(seconds: 30);
  static const Duration _minGraphQLInterval = Duration(milliseconds: 450);

  static const String _userByScreenNamePath =
      '/i/api/graphql/xmU6X_CKVnQ5lSrCbAmJsg/UserByScreenName';
  static const String _userByRestIdPath =
      '/i/api/graphql/CO4_gU4G_MRREoqfiTh6Hg/UserByRestId';
  static const String _userMediaPath =
      '/i/api/graphql/MOLbHrtk8Ovu7DUNOLcXiA/UserMedia';

  static const Map<String, Object> _timelineFeatures = {
    'rweb_tipjar_consumption_enabled': true,
    'responsive_web_graphql_exclude_directive_enabled': true,
    'verified_phone_label_enabled': false,
    'creator_subscriptions_tweet_preview_api_enabled': true,
    'responsive_web_graphql_timeline_navigation_enabled': true,
    'responsive_web_graphql_skip_user_profile_image_extensions_enabled': false,
    'communities_web_enable_tweet_community_results_fetch': true,
    'c9s_tweet_anatomy_moderator_badge_enabled': true,
    'articles_preview_enabled': true,
    'tweetypie_unmention_optimization_enabled': true,
    'responsive_web_edit_tweet_api_enabled': true,
    'graphql_is_translatable_rweb_tweet_is_translatable_enabled': true,
    'view_counts_everywhere_api_enabled': true,
    'longform_notetweets_consumption_enabled': true,
    'responsive_web_twitter_article_tweet_consumption_enabled': true,
    'tweet_awards_web_tipping_enabled': false,
    'creator_subscriptions_quote_tweet_preview_enabled': false,
    'freedom_of_speech_not_reach_fetch_enabled': true,
    'standardized_nudges_misinfo': true,
    'tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled':
        true,
    'rweb_video_timestamps_enabled': true,
    'longform_notetweets_rich_text_read_enabled': true,
    'longform_notetweets_inline_media_enabled': true,
    'responsive_web_enhance_cards_enabled': false,
  };

  static const Map<String, Object> _userByNameFeatures = {
    'hidden_profile_subscriptions_enabled': true,
    'rweb_tipjar_consumption_enabled': true,
    'responsive_web_graphql_exclude_directive_enabled': true,
    'verified_phone_label_enabled': false,
    'subscriptions_verification_info_is_identity_verified_enabled': true,
    'subscriptions_verification_info_verified_since_enabled': true,
    'highlights_tweets_tab_ui_enabled': true,
    'responsive_web_twitter_article_notes_tab_enabled': true,
    'subscriptions_feature_can_gift_premium': false,
    'creator_subscriptions_tweet_preview_api_enabled': true,
    'responsive_web_graphql_skip_user_profile_image_extensions_enabled': false,
    'responsive_web_graphql_timeline_navigation_enabled': true,
  };

  final String? _proxy;
  final http.Client _client;
  DateTime? _lastGraphQL;

  String? get proxy => _proxy;

  static http.Client _buildClient(String? proxy) {
    final address = proxy?.trim();
    if (address == null || address.isEmpty) return http.Client();
    final inner = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..findProxy = ((_) => 'PROXY $address');
    return IOClient(inner);
  }

  /// 下载单条公开推文；失败时抛出 [XdlException]。
  Future<XdlTweet> fetchTweet(String tweetId) async {
    final uri = Uri.https('cdn.syndication.twimg.com', '/tweet-result', {
      'id': tweetId,
      'lang': 'en',
      'token': syndicationToken(tweetId),
    });
    final response = await _send(
      () => _client.get(
        uri,
        headers: const {'accept': 'application/json', 'user-agent': _userAgent},
      ),
    );
    if (response.statusCode == 404) {
      throw const XdlException(XdlErrorKind.notFound);
    }
    if (response.statusCode >= 400) {
      throw XdlException(
        _statusKind(response.statusCode),
        statusCode: response.statusCode,
      );
    }
    final decoded = _decodeJson(response);
    if (decoded == null || decoded.isEmpty) {
      throw const XdlException(XdlErrorKind.notFound);
    }
    final tweet = XdlParser.parseSyndication(decoded);
    if (tweet.id.isEmpty) {
      throw const XdlException(XdlErrorKind.invalidResponse);
    }
    return tweet;
  }

  /// 查询用户信息（数字 ID 或 @screen_name）。
  Future<XdlUser> fetchUser(
    String input, {
    required XdlCredentials credentials,
  }) async {
    final value = input.trim().replaceFirst(RegExp(r'^@'), '');
    final isNumeric = RegExp(r'^\d{1,25}$').hasMatch(value);
    final path = isNumeric ? _userByRestIdPath : _userByScreenNamePath;
    final params = isNumeric
        ? {
            'variables': jsonEncode({
              'userId': value,
              'withSafetyModeUserFields': true,
            }),
            'features': jsonEncode(_userByNameFeatures),
          }
        : {
            'variables': jsonEncode({
              'screen_name': value,
              'withSafetyModeUserFields': true,
            }),
            'features': jsonEncode(_userByNameFeatures),
            'fieldToggles': jsonEncode({'withAuxiliaryUserLabels': false}),
          };
    final json = await _graphql(path, params, credentials);
    final user = XdlParser.parseGraphQLUser(json);
    if (user == null) {
      throw const XdlException(XdlErrorKind.notFound);
    }
    return user;
  }

  /// 抓取用户媒体时间线的一页；[cursor] 为空表示第一页。
  Future<XdlMediaPage> fetchUserMedia({
    required String userId,
    required XdlCredentials credentials,
    String? cursor,
  }) async {
    final params = {
      'variables': jsonEncode({
        'userId': userId,
        'count': 100,
        'cursor': cursor ?? '',
        'includePromotedContent': false,
        'withClientEventToken': false,
        'withBirdwatchNotes': false,
        'withVoice': true,
        'withV2Timeline': true,
      }),
      'features': jsonEncode(_timelineFeatures),
    };
    final json = await _graphql(_userMediaPath, params, credentials);
    return XdlParser.parseUserMediaPage(json);
  }

  /// 读取一张预览图。使用同一个代理，保证预览与下载行为一致。
  Future<Uint8List> fetchBytes(String url) async {
    final response = await _send(
      () => _client.get(
        Uri.parse(url),
        headers: const {
          'user-agent': _userAgent,
          'referer': 'https://x.com/',
          'accept': 'image/*,*/*',
        },
      ),
    );
    if (response.statusCode >= 400) {
      throw XdlException(
        _statusKind(response.statusCode),
        statusCode: response.statusCode,
      );
    }
    if (response.bodyBytes.isEmpty) {
      throw const XdlException(XdlErrorKind.invalidResponse);
    }
    return response.bodyBytes;
  }

  /// 下载媒体到 [target]，供后续转存到下载目录或相册。
  Future<void> downloadToFile(    String url,
    File target, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final request = http.Request('GET', Uri.parse(url))
      ..headers.addAll(const {
        'user-agent': _userAgent,
        'referer': 'https://x.com/',
        'accept': '*/*',
      });
    final response = await _send(() => _client.send(request));
    if (response.statusCode >= 400) {
      await response.stream.drain<void>();
      throw XdlException(
        _statusKind(response.statusCode),
        statusCode: response.statusCode,
      );
    }

    final total = response.contentLength;
    var received = 0;
    final sink = target.openWrite();
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      await sink.close();
      if (await target.exists()) {
        await target.delete();
      }
      if (error is XdlException) rethrow;
      throw XdlException(XdlErrorKind.network, detail: error.toString());
    }
    await sink.close();
    if (received == 0) {
      if (await target.exists()) await target.delete();
      throw const XdlException(XdlErrorKind.invalidResponse);
    }
  }

  Future<Map<String, dynamic>> _graphql(
    String path,
    Map<String, String> params,
    XdlCredentials credentials,
  ) async {
    final uri = Uri.parse('$_host$path').replace(queryParameters: params);
    await _waitGraphQLTurn();
    final response = await _send(
      () => _client.get(
        uri,
        headers: {
          'authorization': 'Bearer $_guestBearer',
          'x-csrf-token': credentials.ct0,
          'cookie': 'auth_token=${credentials.authToken}; ct0=${credentials.ct0}',
          'x-twitter-auth-type': 'OAuth2Session',
          'x-twitter-active-user': 'yes',
          'x-twitter-client-language': 'en',
          'accept': 'application/json',
          'referer': 'https://x.com/',
          'user-agent': _userAgent,
        },
      ),
    );

    if (response.statusCode == 404) {
      throw const XdlException(XdlErrorKind.endpointChanged);
    }
    if (response.statusCode >= 400) {
      throw XdlException(
        _statusKind(response.statusCode),
        statusCode: response.statusCode,
      );
    }

    final json = _decodeJson(response);
    if (json == null) {
      throw const XdlException(XdlErrorKind.invalidResponse);
    }
    final errorKind = _apiErrorKind(json);
    if (errorKind != null) {
      throw XdlException(errorKind);
    }
    return json;
  }

  Future<void> _waitGraphQLTurn() async {
    final last = _lastGraphQL;
    if (last != null) {
      final elapsed = DateTime.now().difference(last);
      if (elapsed < _minGraphQLInterval) {
        await Future<void>.delayed(_minGraphQLInterval - elapsed);
      }
    }
    _lastGraphQL = DateTime.now();
  }

  Future<T> _send<T>(Future<T> Function() request) async {
    try {
      return await request().timeout(_requestTimeout);
    } on XdlException {
      rethrow;
    } on TimeoutException {
      throw const XdlException(XdlErrorKind.network);
    } on SocketException {
      throw const XdlException(XdlErrorKind.network);
    } on http.ClientException {
      throw const XdlException(XdlErrorKind.network);
    } on IOException {
      throw const XdlException(XdlErrorKind.network);
    }
  }

  static Map<String, dynamic>? _decodeJson(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      return null;
    }
  }

  static XdlErrorKind _statusKind(int status) {
    return switch (status) {
      401 => XdlErrorKind.unauthorized,
      403 => XdlErrorKind.forbidden,
      429 => XdlErrorKind.rateLimited,
      404 => XdlErrorKind.endpointChanged,
      _ => XdlErrorKind.invalidResponse,
    };
  }

  static XdlErrorKind? _apiErrorKind(Map<String, dynamic> json) {
    final errors = json['errors'];
    if (errors is! List || errors.isEmpty) return null;
    for (final item in errors) {
      if (item is! Map) continue;
      final code = item['code'];
      final value = code is int ? code : int.tryParse('$code');
      if (value == 88 || value == 429) return XdlErrorKind.rateLimited;
      if (value == 32 || value == 89 || value == 215 || value == 326) {
        return XdlErrorKind.unauthorized;
      }
    }
    return null;
  }

  void close() => _client.close();
}
