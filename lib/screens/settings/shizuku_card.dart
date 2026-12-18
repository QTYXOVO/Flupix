import 'package:flutter/material.dart';

import '../../core/error_log.dart';
import '../../core/platform_capabilities.dart';
import '../../core/shizuku.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';

class ShizukuCard extends StatefulWidget {
  const ShizukuCard({super.key});

  @override
  State<ShizukuCard> createState() => _ShizukuCardState();
}

class _ShizukuCardState extends State<ShizukuCard> with WidgetsBindingObserver {
  final ShizukuService _shizuku = ShizukuService();

  ShizukuStatus? _status;
  bool _loadingStatus = true;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (AppCapabilities.supportsShizuku) {
      _loadShizukuStatus();
    } else {
      _loadingStatus = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _notify(String message, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && AppCapabilities.supportsShizuku) {
      _loadShizukuStatus();
    }
  }

  Future<void> _loadShizukuStatus() async {
    try {
      final status = await _shizuku.status();
      if (!mounted) return;
      setState(() {
        _status = status;
        _loadingStatus = false;
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      setState(() {
        _status = null;
        _loadingStatus = false;
      });
    }
  }

  Future<void> _requestPermission() async {
    if (_requesting) return;
    setState(() => _requesting = true);
    try {
      final granted = await _shizuku.requestPermission();
      if (!mounted) return;
      final l10n = context.l10n;
      // 授权成功后状态卡片会就地刷新，仅在拒绝时给出提示。
      if (!granted) {
        _notify(l10n.settingsShizukuDeniedMessage, error: true);
      }
      await _loadShizukuStatus();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      _notify(context.l10n.settingsShizukuRequestFailed('$error'), error: true);
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  Future<void> _openShizuku() async {
    try {
      final opened = await _shizuku.openShizuku();
      if (!mounted) return;
      if (!opened) _notify(context.l10n.settingsShizukuNotFound, error: true);
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      _notify(context.l10n.settingsShizukuOpenFailed('$error'), error: true);
    }
  }

  String _statusLabel(ShizukuStatus status) {
    final l10n = context.l10n;
    if (!status.shizukuInstalled) return l10n.settingsShizukuNotInstalled;
    if (!status.shizukuRunning) return l10n.settingsShizukuNotRunning;
    if (!status.permissionGranted) return l10n.settingsShizukuNotGranted;
    if (!status.isRoot) {
      return status.cacheDenied
          ? l10n.settingsShizukuInsufficient('${status.uid}')
          : l10n.settingsShizukuGrantedShell('${status.uid}');
    }
    return l10n.settingsShizukuGrantedRoot;
  }

  String _statusDetail(ShizukuStatus status) {
    final l10n = context.l10n;
    if (!status.shizukuInstalled) {
      return l10n.settingsShizukuInstallHint;
    }
    if (!status.shizukuRunning) {
      return l10n.settingsShizukuRunHint;
    }
    if (!status.permissionGranted) {
      return l10n.settingsShizukuGrantHint;
    }
    if (!status.isRoot) {
      if (status.cacheDenied) return l10n.settingsShizukuRootHint;
      if (!status.cacheExists) return l10n.settingsShizukuShellNoCacheHint;
      return l10n.settingsShizukuShellReadyHint;
    }
    return l10n.settingsShizukuReadyHint;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final status = _status;
    final ready = status?.ready ?? false;
    final canGrant =
        !_loadingStatus &&
        status != null &&
        status.shizukuInstalled &&
        status.shizukuRunning &&
        !status.permissionGranted;
    final canOpen =
        !_loadingStatus &&
        status != null &&
        status.shizukuInstalled &&
        (!status.shizukuRunning || (status.permissionGranted && !status.ready));

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_loadingStatus)
            _ShizukuStatusBanner(
              loading: true,
              title: l10n.settingsShizukuChecking,
            )
          else if (status == null)
            _ShizukuStatusBanner(
              title: l10n.settingsShizukuError,
              icon: Icons.error_outline_rounded,
            )
          else
            _ShizukuStatusBanner(
              ready: ready,
              title: _statusLabel(status),
              detail: _statusDetail(status),
              icon: ready
                  ? Icons.verified_outlined
                  : Icons.warning_amber_rounded,
            ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TonalIcon(
                icon: Icons.shield_outlined,
                size: 46,
                background: scheme.tertiaryContainer,
                foreground: scheme.onTertiaryContainer,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.settingsShizukuTitle,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.settingsShizukuDescription,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (canGrant)
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: _requesting ? null : _requestPermission,
                icon: _requesting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.key, size: 18),
                label: Text(
                  _requesting
                      ? l10n.settingsShizukuGranting
                      : l10n.settingsShizukuGrant,
                ),
              ),
            ),
          if (canGrant && canOpen) const SizedBox(height: 10),
          if (canOpen)
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.tonalIcon(
                onPressed: _openShizuku,
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(l10n.settingsShizukuOpen),
              ),
            ),
          if (canGrant || canOpen) const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: OutlinedButton.icon(
              onPressed: _loadingStatus ? null : _loadShizukuStatus,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(l10n.settingsShizukuRefresh),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShizukuStatusBanner extends StatelessWidget {
  const _ShizukuStatusBanner({
    required this.title,
    this.detail,
    this.icon,
    this.ready = false,
    this.loading = false,
  });

  final String title;
  final String? detail;
  final IconData? icon;
  final bool ready;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final background = loading
        ? scheme.surfaceContainerHighest
        : ready
        ? scheme.primaryContainer
        : scheme.errorContainer;
    final foreground = loading
        ? scheme.onSurfaceVariant
        : ready
        ? scheme.onPrimaryContainer
        : scheme.onErrorContainer;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (loading)
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: foreground,
              ),
            )
          else
            Icon(icon, size: 20, color: foreground),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    detail!,
                    style: textTheme.bodySmall?.copyWith(
                      color: foreground.withValues(alpha: 0.9),
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
