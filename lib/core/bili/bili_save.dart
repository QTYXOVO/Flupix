// B 站下载文件保存：Android 复用现有 MediaStore 通道，桌面端写入下载目录。

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../error_log.dart';
import '../platform_capabilities.dart';
import 'bili_download_models.dart';
import 'bili_exceptions.dart';

/// 文件保存器抽象；默认使用 [PlatformBiliFileSaver]，测试可注入替身。
abstract class BiliFileSaver {
  Future<BiliSavedFile> save({
    required File source,
    required String fileName,
    BiliCancelToken? cancelToken,
  });
}

/// 平台文件保存实现。
///
/// Android 复用 `flupix/xdl_save` 通道的 `saveMediaFile`，把视频保存到
/// `Movies/Flupix/Bilibili`；桌面端保存到 `下载/Flupix/Bilibili`，重名追加序号。
class PlatformBiliFileSaver implements BiliFileSaver {
  const PlatformBiliFileSaver({this.desktopBaseDirectoryProvider});

  /// 测试时可注入桌面端基础目录；默认使用系统下载目录或应用文档目录。
  final Future<Directory> Function()? desktopBaseDirectoryProvider;

  static const MethodChannel _channel = MethodChannel('flupix/xdl_save');
  static const String androidFolder = 'Flupix/Bilibili';
  static const String videoMimeType = 'video/mp4';

  @override
  Future<BiliSavedFile> save({
    required File source,
    required String fileName,
    BiliCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    try {
      if (AppCapabilities.savesFilesToMediaStore) {
        final saved = await _channel.invokeMethod<String>('saveMediaFile', {
          'path': source.path,
          'displayName': fileName,
          'mimeType': videoMimeType,
          'folder': androidFolder,
        });
        final location = saved?.trim() ?? '';
        if (location.isEmpty) {
          throw BiliException(
            BiliErrorType.save,
            message: '保存到系统媒体库失败：未返回保存位置',
          );
        }
        return BiliSavedFile(location: location, displayName: fileName);
      }

      final base = await _resolveDesktopBaseDirectory();
      final directory = Directory(
        '${base.path}${Platform.pathSeparator}Flupix'
        '${Platform.pathSeparator}Bilibili',
      );
      await directory.create(recursive: true);
      cancelToken?.throwIfCancelled();
      final targetPath = uniqueBiliFilePath(directory.path, fileName);
      final target = File(targetPath);
      await source.copy(target.path);
      final savedName = targetPath.split(RegExp(r'[\\/]')).last;
      return BiliSavedFile(location: targetPath, displayName: savedName);
    } on BiliException {
      rethrow;
    } on PlatformException catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.save,
        message: '保存视频失败：${error.message ?? '系统拒绝写入'}',
        detail: error.code,
      );
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    } on FileSystemException catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.save,
        message: '保存视频失败：无法写入目标文件',
        detail: redactBiliUrls(
          '${error.message} ${error.path ?? ''}'.trim(),
        ),
      );
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    } catch (error, stack) {
      final wrapped = BiliException(
        BiliErrorType.save,
        message: '保存视频失败，请检查存储空间或权限',
        detail: redactBiliUrls('$error'),
      );
      ErrorLog.instance.reportHandled(wrapped, stack);
      throw wrapped;
    }
  }

  Future<Directory> _resolveDesktopBaseDirectory() async {
    final provider = desktopBaseDirectoryProvider;
    if (provider != null) return provider();
    return await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
  }
}
