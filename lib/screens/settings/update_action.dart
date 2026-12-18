import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/error_log.dart';
import '../../core/update_service.dart';
import '../../l10n/l10n.dart';
import '../../widgets/app_motion.dart';
import 'update_flow.dart';

/// 设置页全局操作栏中的「检查更新」按钮。
class UpdateActionButton extends StatefulWidget {
  const UpdateActionButton({super.key});

  @override
  State<UpdateActionButton> createState() => _UpdateActionButtonState();
}

class _UpdateActionButtonState extends State<UpdateActionButton> {
  String? _appVersion;
  bool _checkingUpdate = false;
  String? _notice;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    super.dispose();
  }

  /// 检查结果显示在按钮下方，避免每次检查都弹提示条。
  void _showNotice(String message) {
    _noticeTimer?.cancel();
    setState(() => _notice = message);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  Future<void> _loadAppVersion() async {
    final version = await UpdateFlow.currentVersion();
    if (!mounted) return;
    setState(() => _appVersion = version);
  }

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final result = await UpdateFlow.check(currentVersion: _appVersion);
      if (!mounted) return;
      if (!result.hasUpdate) {
        _showNotice(context.l10n.settingsUpdateLatest(_appVersion ?? '—'));
        return;
      }
      await UpdateFlow.showUpdateDialog(
        context,
        release: result.release,
        currentVersion: _appVersion ?? '',
      );
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      final message = error is UpdateCheckException ? error.message : '$error';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            // 带操作按钮的 SnackBar 默认会常驻，这里强制超时后自动消失。
            persist: false,
            duration: const Duration(seconds: 5),
            content: Text(context.l10n.settingsUpdateCheckFailed(message)),
            action: SnackBarAction(
              label: context.l10n.settingsUpdateOpenReleases,
              onPressed: () => UpdateFlow.openReleasesPage(context),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final notice = _notice;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FilledButton.tonalIcon(
          onPressed: _checkingUpdate ? null : _checkForUpdate,
          icon: _checkingUpdate
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.system_update_rounded, size: 18),
          label: Text(
            _checkingUpdate
                ? l10n.settingsUpdateChecking
                : l10n.settingsUpdateCheck,
          ),
        ),
        AnimatedSwitcher(
          duration: AppMotion.normal,
          switchInCurve: AppMotion.enter,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.15),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: notice == null
              ? const SizedBox.shrink()
              : Padding(
                  key: ValueKey<String>(notice),
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 14,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          notice,
                          textAlign: TextAlign.right,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
