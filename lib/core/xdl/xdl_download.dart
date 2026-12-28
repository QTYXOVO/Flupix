import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../error_log.dart';
import '../platform_capabilities.dart';
import 'xdl_client.dart';
import 'xdl_models.dart';

class XdlSavedMedia {
  const XdlSavedMedia({required this.location, required this.displayName});

  final String location;
  final String displayName;
}

/// 清理文件名中的非法字符并限制长度。
String sanitizeFileName(String raw, {int maxLength = 60}) {
  var value = raw
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  value = value.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (value.length > maxLength) {
    value = value.substring(0, maxLength).trim();
  }
  return value;
}

/// 图片统一请求原图尺寸。
String photoDownloadUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  if (!uri.host.contains('twimg.com')) return url;
  if (uri.queryParameters.containsKey('name')) return url;
  return uri
      .replace(queryParameters: {...uri.queryParameters, 'name': '4096x4096'})
      .toString();
}

/// 缩略图地址，用于界面预览，避免为网格加载原图。
String thumbnailUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  if (!uri.host.contains('twimg.com')) return url;
  return uri
      .replace(queryParameters: {...uri.queryParameters, 'name': 'small'})
      .toString();
}

const Set<String> _allowedExtensions = {
  'jpg',
  'jpeg',
  'png',
  'webp',
  'gif',
  'mp4',
  'm4v',
  'mov',
};

String mediaExtension(XdlMedia media, String url) {
  final path = Uri.tryParse(url)?.path ?? '';
  final match = RegExp(r'\.([A-Za-z0-9]{2,5})$').firstMatch(path);
  final extension = match?.group(1)?.toLowerCase();
  if (extension != null && _allowedExtensions.contains(extension)) {
    return extension == 'jpeg' ? 'jpg' : extension;
  }
  return media.kind == XdlMediaKind.photo ? 'jpg' : 'mp4';
}

String mediaMimeType(String extension) {
  return switch (extension) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'mp4' => 'video/mp4',
    'm4v' => 'video/mp4',
    'mov' => 'video/quicktime',
    _ => 'image/jpeg',
  };
}

String buildMediaFileName(XdlTweet tweet, XdlMedia media, String extension) {
  final snippet = sanitizeFileName(
    tweet.text.replaceAll(RegExp(r'\s+'), ' ').trim(),
    maxLength: 50,
  );
  final base = snippet.isEmpty ? tweet.id : '${snippet}_${tweet.id}';
  return sanitizeFileName(
    '${base}_${media.index}.$extension',
    maxLength: 120,
  );
}

/// 下载媒体并转存到系统下载目录（Windows）或相册（Android）。
class XdlDownloader {
  XdlDownloader(this.client);

  static const MethodChannel _channel = MethodChannel('flupix/xdl_save');

  final XdlClient client;

  Future<XdlSavedMedia> download(
    XdlTweet tweet,
    XdlMedia media, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final url = media.kind == XdlMediaKind.photo
        ? photoDownloadUrl(media.downloadUrl)
        : media.downloadUrl;
    final extension = mediaExtension(media, url);
    final mimeType = mediaMimeType(extension);
    final fileName = buildMediaFileName(tweet, media, extension);

    final tempDirectory = await getTemporaryDirectory();
    final tempFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}'
      'xdl_${tweet.id}_${media.index}.$extension',
    );
    try {
      await client.downloadToFile(url, tempFile, onProgress: onProgress);
      return await _persist(
        source: tempFile,
        screenName: tweet.screenName.isEmpty ? 'unknown' : tweet.screenName,
        fileName: fileName,
        mimeType: mimeType,
      );
    } finally {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (error, stack) {
          ErrorLog.instance.reportHandled(error, stack);
          // 临时文件清理失败不影响下载结果。
        }
      }
    }
  }

  Future<XdlSavedMedia> _persist({
    required File source,
    required String screenName,
    required String fileName,
    required String mimeType,
  }) async {
    final folder = sanitizeFileName(screenName, maxLength: 40);
    if (AppCapabilities.isAndroid) {
      final saved = await _channel.invokeMethod<String>('saveMediaFile', {
        'path': source.path,
        'displayName': fileName,
        'mimeType': mimeType,
        'folder': 'Flupix/X/$folder',
      });
      return XdlSavedMedia(location: saved ?? '', displayName: fileName);
    }

    final base =
        await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    final directory = Directory(
      '${base.path}${Platform.pathSeparator}Flupix'
      '${Platform.pathSeparator}X${Platform.pathSeparator}$folder',
    );
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }

    var target = File('${directory.path}${Platform.pathSeparator}$fileName');
    var suffix = 1;
    while (await target.exists()) {
      final dot = fileName.lastIndexOf('.');
      final stem = dot <= 0 ? fileName : fileName.substring(0, dot);
      final extension = dot <= 0 ? '' : fileName.substring(dot);
      target = File(
        '${directory.path}${Platform.pathSeparator}'
        '${stem}_${suffix++}$extension',
      );
    }
    await source.copy(target.path);
    return XdlSavedMedia(location: target.path, displayName: fileName);
  }
}
