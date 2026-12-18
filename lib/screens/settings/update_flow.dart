import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/eh/eh_cookie_store.dart';
import '../../core/error_log.dart';
import '../../core/pixiv_auth.dart';
import '../../core/platform_capabilities.dart';
import '../../core/update_service.dart';
import '../../l10n/l10n.dart';

/// 应用更新流程的共享实现，设置页手动检查与启动时自动检查复用。
class UpdateFlow {
  UpdateFlow._();

  static const MethodChannel _apkInstaller = MethodChannel(
    'flupix/apk_installer',
  );

  /// 读取与应用内代理设置一致的代理地址；不支持系统代理的平台返回 null。
  static Future<String?> loadProxy() async {
    if (!AppCapabilities.supportsSystemProxy) return null;
    return await PixivProxyStore().load() ??
        await EhCookieStore.loadProxy() ??
        await readSystemProxy();
  }

  /// 读取当前安装包版本号，失败时返回空字符串。
  static Future<String> currentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      return '';
    }
  }

  /// 检查更新，网络或解析失败时抛出 [UpdateCheckException]。
  static Future<UpdateCheckResult> check({String? currentVersion}) async {
    UpdateService? service;
    try {
      service = UpdateService(proxy: await loadProxy());
      final version = currentVersion ?? await UpdateFlow.currentVersion();
      return await service.checkForUpdate(
        version.isEmpty ? '0.0.0' : version,
      );
    } finally {
      service?.close();
    }
  }

  /// 启动时静默检查；任何失败都不打扰用户，仅返回 null。
  static Future<UpdateCheckResult?> checkSilently() async {
    try {
      return await check();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      return null;
    }
  }

  /// 展示新版本弹窗，用户确认后进入下载安装流程。
  static Future<void> showUpdateDialog(
    BuildContext context, {
    required AppRelease release,
    required String currentVersion,
  }) async {
    final l10n = context.l10n;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        final textTheme = Theme.of(dialogContext).textTheme;
        final downloadPath = release.downloadUrl?.path.toLowerCase() ?? '';
        final canAutoUpdate = AppCapabilities.canInstallPackage(downloadPath);
        return AlertDialog(
          icon: const Icon(Icons.system_update_rounded),
          title: Text(l10n.settingsUpdateAvailableTitle(release.version)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.settingsUpdateCurrentVersion(
                      currentVersion.isEmpty ? '—' : currentVersion,
                    ),
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.settingsUpdateReleaseNotes,
                    style: textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  if (release.notes.isEmpty)
                    Text(
                      l10n.settingsUpdateNoNotes,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  else
                    SelectableText(release.notes, style: textTheme.bodySmall),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.commonCancel),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                if (canAutoUpdate) {
                  startUpdate(context, release);
                } else {
                  openReleaseUrl(
                    context,
                    release.downloadUrl ?? release.releaseUrl,
                  );
                }
              },
              icon: Icon(
                canAutoUpdate
                    ? Icons.system_update_alt_rounded
                    : Icons.download_rounded,
                size: 18,
              ),
              label: Text(
                canAutoUpdate
                    ? l10n.settingsUpdateInstall
                    : l10n.settingsUpdateDownload,
              ),
            ),
          ],
        );
      },
    );
  }

  /// 下载并安装更新包；Windows 安装包会直接退出应用完成安装。
  static Future<void> startUpdate(
    BuildContext context,
    AppRelease release,
  ) async {
    final url = release.downloadUrl;
    if (url == null) {
      await openReleaseUrl(context, release.releaseUrl);
      return;
    }
    final isWindowsInstaller =
        AppCapabilities.canInstallPackage(url.path) &&
        AppCapabilities.isWindows;
    final isAndroidPackage =
        AppCapabilities.canInstallPackage(url.path) &&
        AppCapabilities.isAndroid;
    if (!isWindowsInstaller && !isAndroidPackage) {
      await openReleaseUrl(context, url);
      return;
    }

    final progress = ValueNotifier<double?>(null);
    final cancelToken = DownloadCancelToken();
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => PopScope(
          canPop: false,
          child: UpdateProgressDialog(
            version: release.version,
            progress: progress,
            onCancel: cancelToken.cancel,
          ),
        ),
      ),
    );

    UpdateService? service;
    var dialogOpen = true;
    File? package;
    try {
      service = UpdateService(proxy: await loadProxy());
      final fallbackName = isWindowsInstaller
          ? 'Flupix-setup.exe'
          : 'Flupix-update.apk';
      final fileName = url.pathSegments.isEmpty
          ? fallbackName
          : url.pathSegments.last;
      final tempDir = await getTemporaryDirectory();
      final updateDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}updates',
      );
      await updateDir.create(recursive: true);
      final file = File('${updateDir.path}${Platform.pathSeparator}$fileName');
      package = file;
      await service.downloadFile(
        url,
        file,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (total != null && total > 0) {
            progress.value = received / total;
          }
        },
      );
      progress.value = 1;

      final hashUrl = release.sha256Url;
      if (hashUrl != null) {
        final text = await service.fetchText(hashUrl);
        final expected = text.trim().split(RegExp(r'\s+')).first.toLowerCase();
        final actual = await service.sha256OfFile(file);
        if (expected.isNotEmpty && actual.toLowerCase() != expected) {
          throw const UpdateCheckException('安装包校验失败，请重试');
        }
      }

      if (isWindowsInstaller) {
        await Process.start(file.path, const [
          '/VERYSILENT',
          '/SUPPRESSMSGBOXES',
          '/NORESTART',
          '/CLOSEAPPLICATIONS',
          '/RESTARTAPPLICATIONS',
        ], mode: ProcessStartMode.detached);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        exit(0);
      }

      final canInstall =
          await _apkInstaller.invokeMethod<bool>('canInstall') ?? true;
      if (!canInstall) {
        await _apkInstaller.invokeMethod<void>('openInstallSettings');
        if (dialogOpen && context.mounted) {
          Navigator.of(context, rootNavigator: true).pop();
          dialogOpen = false;
        }
        if (context.mounted) {
          notify(context, context.l10n.settingsUpdateInstallPermission);
        }
        return;
      }

      if (dialogOpen && context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogOpen = false;
      }
      await _apkInstaller.invokeMethod<void>('install', {'path': file.path});
    } on DownloadCancelledException {
      if (dialogOpen && context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogOpen = false;
      }
      final file = package;
      if (file != null) {
        try {
          if (await file.exists()) await file.delete();
        } catch (error, stack) {
          ErrorLog.instance.reportHandled(error, stack);
          // 清理半成品安装包失败不影响取消流程。
        }
      }
      if (context.mounted) {
        notify(context, context.l10n.settingsUpdateDownloadCancelled);
      }
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (dialogOpen && context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogOpen = false;
      }
      if (!context.mounted) return;
      final message = error is UpdateCheckException
          ? error.message
          : error is PlatformException
          ? error.message ?? error.code
          : '$error';
      notify(context, context.l10n.settingsUpdateFailed(message));
    } finally {
      service?.close();
    }
  }

  static void notify(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static Future<void> openReleasesPage(BuildContext context) =>
      openReleaseUrl(context, UpdateService.releasesPage);

  static Future<void> openReleaseUrl(BuildContext context, Uri url) async {
    try {
      final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!opened && context.mounted) {
        notify(context, context.l10n.settingsUpdateOpenFailed);
      }
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!context.mounted) return;
      notify(context, context.l10n.settingsUpdateOpenFailed);
    }
  }
}

class UpdateProgressDialog extends StatelessWidget {
  const UpdateProgressDialog({
    super.key,
    required this.version,
    required this.progress,
    required this.onCancel,
  });

  final String version;
  final ValueNotifier<double?> progress;

  /// 点击「取消」时回调，下载完成后按钮会禁用。
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ValueListenableBuilder<double?>(
      valueListenable: progress,
      builder: (context, value, _) {
        final installing = value != null && value >= 1;
        return AlertDialog(
          title: Text(l10n.settingsUpdateDownloading(version)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: value),
              const SizedBox(height: 12),
              Text(
                installing
                    ? l10n.settingsUpdateInstalling
                    : value == null
                    ? '—'
                    : '${(value * 100).round()}%',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: installing ? null : onCancel,
              child: Text(l10n.commonCancel),
            ),
          ],
        );
      },
    );
  }
}
