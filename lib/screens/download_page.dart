// 下载整合页：统一展示 B 站 / X / E-Hentai 各工具的下载任务，
// 提供进度、来源工具、文件位置与取消 / 移除操作。

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/download_center.dart';
import '../l10n/l10n.dart';
import '../widgets/ui_kit.dart';

class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key});

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  DownloadCenter get _center => DownloadCenter.instance;

  @override
  void initState() {
    super.initState();
    _center.addListener(_refresh);
    if (!_center.loaded) unawaited(_center.load());
  }

  @override
  void dispose() {
    _center.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tasks = _center.tasks;
    final active = tasks.where((task) => task.isActive).length;
    final hasCompleted =
        tasks.any(
          (task) =>
              task.status == DownloadTaskStatus.completed ||
              task.status == DownloadTaskStatus.cancelled ||
              task.status == DownloadTaskStatus.failed,
        );
    return ToolPage(
      title: l10n.downloadsTitle,
      subtitle: l10n.downloadsSummary(tasks.length, active),
      actions: [
        if (hasCompleted)
          IconButton(
            tooltip: l10n.downloadsClearCompleted,
            onPressed: _center.clearCompleted,
            icon: const Icon(Icons.cleaning_services_rounded),
          ),
      ],
      child: _buildBody(tasks),
    );
  }

  Widget _buildBody(List<DownloadTask> tasks) {
    if (!_center.loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (tasks.isEmpty) return _buildEmpty();
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: tasks.length,
      separatorBuilder: (context, index) => const SizedBox(height: 10),
      itemBuilder: (context, index) => _buildTile(tasks[index]),
    );
  }

  Widget _buildEmpty() {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.download_outlined, size: 42, color: scheme.outline),
            const SizedBox(height: 12),
            Text(
              l10n.downloadsEmpty,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Text(
              l10n.downloadsEmptyHint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTile(DownloadTask task) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isEh = task.tool == DownloadTool.eh;
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_toolIcon(task.tool), size: 20, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  task.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _buildAction(task),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _statusBadge(task),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _statusText(task),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (task.isActive) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: task.status == DownloadTaskStatus.downloading
                    ? (task.progress > 0 ? task.progress : null)
                    : null,
                minHeight: 4,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
          ],
          if (task.location != null && task.location!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    '${l10n.downloadsLocation}：${task.location}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                CopyIconButton(
                  tooltip: l10n.commonCopy,
                  text: task.location!,
                  size: 18,
                ),
              ],
            ),
          ],
          if (task.error != null && task.error!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              task.error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          ],
          if (isEh) ...[
            const SizedBox(height: 6),
            Text(
              l10n.downloadsEhHint,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusBadge(DownloadTask task) {
    final scheme = Theme.of(context).colorScheme;
    final (color, background) = switch (task.status) {
      DownloadTaskStatus.completed => (
        scheme.primary,
        scheme.primaryContainer,
      ),
      DownloadTaskStatus.failed => (scheme.error, scheme.errorContainer),
      DownloadTaskStatus.downloading ||
      DownloadTaskStatus.queued => (
        scheme.tertiary,
        scheme.tertiaryContainer,
      ),
      DownloadTaskStatus.paused => (
        scheme.onSurfaceVariant,
        scheme.surfaceContainerHighest,
      ),
      DownloadTaskStatus.cancelled => (
        scheme.onSurfaceVariant,
        scheme.surfaceContainerHighest,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _statusLabel(task),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildAction(DownloadTask task) {
    if (task.tool == DownloadTool.eh) {
      return const SizedBox.shrink();
    }
    if (task.isActive) {
      return IconButton(
        tooltip: context.l10n.commonCancel,
        visualDensity: VisualDensity.compact,
        onPressed: () => _center.cancel(task.id),
        icon: const Icon(Icons.close_rounded, size: 20),
      );
    }
    return IconButton(
      tooltip: context.l10n.downloadsRemove,
      visualDensity: VisualDensity.compact,
      onPressed: () => _center.remove(task.id),
      icon: const Icon(Icons.delete_outline_rounded, size: 20),
    );
  }

  String _statusLabel(DownloadTask task) {
    final l10n = context.l10n;
    return switch (task.status) {
      DownloadTaskStatus.queued => l10n.downloadsStatusQueued,
      DownloadTaskStatus.downloading => l10n.downloadsStatusDownloading,
      DownloadTaskStatus.paused => l10n.downloadsStatusPaused,
      DownloadTaskStatus.completed => l10n.downloadsStatusCompleted,
      DownloadTaskStatus.failed => l10n.downloadsStatusFailed,
      DownloadTaskStatus.cancelled => l10n.downloadsStatusCancelled,
    };
  }

  String _statusText(DownloadTask task) {
    final l10n = context.l10n;
    final toolLabel = _toolLabel(l10n, task.tool);
    if (task.status == DownloadTaskStatus.downloading) {
      final percent = (task.progress * 100).round();
      final bytes = _bytesText(task.receivedBytes, task.totalBytes);
      return bytes == null
          ? '$toolLabel · $percent%'
          : '$toolLabel · $percent% · $bytes';
    }
    final message = task.message;
    if (message != null && message.isNotEmpty) {
      return '$toolLabel · $message';
    }
    return toolLabel;
  }

  String? _bytesText(int? received, int? total) {
    if (received == null) return null;
    if (total != null && total > 0) {
      return '${_formatBytes(received)} / ${_formatBytes(total)}';
    }
    return _formatBytes(received);
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    if (unit == 0) return '${value.round()} B';
    final digits = value >= 100 ? 0 : 1;
    return '${value.toStringAsFixed(digits)} ${units[unit]}';
  }
}

String _toolLabel(AppLocalizations l10n, DownloadTool tool) {
  return switch (tool) {
    DownloadTool.bili => l10n.downloadsToolBili,
    DownloadTool.xdl => l10n.downloadsToolXdl,
    DownloadTool.eh => l10n.downloadsToolEh,
    DownloadTool.other => l10n.downloadsToolOther,
  };
}

IconData _toolIcon(DownloadTool tool) {
  return switch (tool) {
    DownloadTool.bili => Icons.video_collection_rounded,
    DownloadTool.xdl => Icons.download_for_offline_rounded,
    DownloadTool.eh => Icons.collections_bookmark,
    DownloadTool.other => Icons.download_rounded,
  };
}
