import 'package:flutter/material.dart';

import '../../core/update_service.dart';
import '../../l10n/l10n.dart';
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

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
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
        UpdateFlow.notify(
          context,
          context.l10n.settingsUpdateLatest(_appVersion ?? '—'),
        );
        return;
      }
      await UpdateFlow.showUpdateDialog(
        context,
        release: result.release,
        currentVersion: _appVersion ?? '',
      );
    } catch (error) {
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
    return FilledButton.tonalIcon(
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
    );
  }
}
