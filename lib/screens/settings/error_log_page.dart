import 'package:flutter/material.dart';

import '../../core/error_log.dart';
import '../../core/formatters.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';

/// 开发者选项中的错误信息查看页。
class ErrorLogPage extends StatefulWidget {
  const ErrorLogPage({super.key});

  @override
  State<ErrorLogPage> createState() => _ErrorLogPageState();
}

class _ErrorLogPageState extends State<ErrorLogPage> {
  /// null 表示查看全部级别。
  ErrorLogLevel? _filter;

  String _sourceLabel(BuildContext context, ErrorLogSource source) {
    final l10n = context.l10n;
    return switch (source) {
      ErrorLogSource.framework => l10n.errorLogSourceFramework,
      ErrorLogSource.async => l10n.errorLogSourceAsync,
      ErrorLogSource.platform => l10n.errorLogSourcePlatform,
      ErrorLogSource.handled => l10n.errorLogSourceHandled,
      ErrorLogSource.log => l10n.errorLogSourceLog,
    };
  }

  String _levelLabel(BuildContext context, ErrorLogLevel level) {
    final l10n = context.l10n;
    return switch (level) {
      ErrorLogLevel.error => l10n.errorLogFilterError,
      ErrorLogLevel.warning => l10n.errorLogFilterWarning,
      ErrorLogLevel.info => l10n.errorLogFilterInfo,
    };
  }

  String _composeAll(BuildContext context, List<ErrorLogEntry> entries) {
    final buffer = StringBuffer();
    for (final entry in entries) {
      buffer
        ..writeln(
          '[${formatDateTime(entry.time)}] '
          '${_levelLabel(context, entry.level)} · '
          '${_sourceLabel(context, entry.source)}',
        )
        ..writeln(entry.message);
      final stack = entry.stack;
      if (stack != null) buffer.writeln(stack);
      buffer.writeln();
    }
    return buffer.toString().trimRight();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: ErrorLog.instance,
      builder: (context, _) {
        final log = ErrorLog.instance;
        final entries = log.entriesOf(_filter);
        final total = log.countOf(null);
        return ToolPage(
          title: l10n.errorLogTitle,
          subtitle: total == 0
              ? l10n.errorLogSubtitle
              : l10n.errorLogCount(entries.length),
          actions: [
            IconButton(
              tooltip: l10n.errorLogCopyAll,
              icon: const Icon(Icons.copy_all_rounded),
              onPressed: entries.isEmpty
                  ? null
                  : () => copyText(context, _composeAll(context, entries)),
            ),
            IconButton(
              tooltip: l10n.errorLogClear,
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: total == 0
                  ? null
                  : () async {
                      await log.clear();
                    },
            ),
          ],
          child: Column(
            children: [
              _FilterBar(
                selected: _filter,
                onSelected: (level) => setState(() => _filter = level),
              ),
              Expanded(
                child: total == 0
                    ? const _ErrorLogEmpty()
                    : entries.isEmpty
                    ? _FilterEmptyHint(text: l10n.errorLogFilterEmpty)
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                        itemCount: entries.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          return _ErrorEntryTile(
                            entry: entry,
                            levelLabel: _levelLabel(context, entry.level),
                            sourceLabel: _sourceLabel(context, entry.source),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.selected, required this.onSelected});

  final ErrorLogLevel? selected;
  final ValueChanged<ErrorLogLevel?> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final options = <(ErrorLogLevel?, String)>[
      (null, l10n.errorLogFilterAll),
      (ErrorLogLevel.error, l10n.errorLogFilterError),
      (ErrorLogLevel.warning, l10n.errorLogFilterWarning),
      (ErrorLogLevel.info, l10n.errorLogFilterInfo),
    ];
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (level, label) = options[index];
          final count = ErrorLog.instance.countOf(level);
          return ChoiceChip(
            label: Text('$label $count'),
            selected: selected == level,
            onSelected: (_) => onSelected(level),
          );
        },
      ),
    );
  }
}

class _FilterEmptyHint extends StatelessWidget {
  const _FilterEmptyHint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _ErrorLogEmpty extends StatelessWidget {
  const _ErrorLogEmpty();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TonalIcon(
              icon: Icons.verified_outlined,
              size: 56,
              background: scheme.primaryContainer,
              foreground: scheme.onPrimaryContainer,
            ),
            const SizedBox(height: 16),
            Text(
              l10n.errorLogEmpty,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.errorLogEmptyHint,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorEntryTile extends StatelessWidget {
  const _ErrorEntryTile({
    required this.entry,
    required this.levelLabel,
    required this.sourceLabel,
  });

  final ErrorLogEntry entry;
  final String levelLabel;
  final String sourceLabel;

  IconData get _icon => switch (entry.source) {
    ErrorLogSource.framework => Icons.widgets_outlined,
    ErrorLogSource.async => Icons.sync_problem_outlined,
    ErrorLogSource.platform => Icons.dns_outlined,
    ErrorLogSource.handled => Icons.report_problem_outlined,
    ErrorLogSource.log => Icons.notes_rounded,
  };

  (Color, Color) _colors(ColorScheme scheme) => switch (entry.level) {
    ErrorLogLevel.error => (scheme.errorContainer, scheme.onErrorContainer),
    ErrorLogLevel.warning => (
      scheme.tertiaryContainer,
      scheme.onTertiaryContainer,
    ),
    ErrorLogLevel.info => (
      scheme.surfaceContainerHighest,
      scheme.onSurfaceVariant,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final stack = entry.stack;
    final (background, foreground) = _colors(scheme);
    return SectionCard(
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          leading: TonalIcon(
            icon: _icon,
            size: 40,
            background: background,
            foreground: foreground,
          ),
          title: Text(
            '$levelLabel · $sourceLabel',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 2),
              Text(
                entry.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                formatDateTime(entry.time),
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(entry.message, style: textTheme.bodySmall),
            if (stack != null) ...[
              const SizedBox(height: 12),
              Text(
                l10n.errorLogStackLabel,
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  stack,
                  style: textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    height: 1.45,
                  ),
                ),
              ),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => copyText(
                  context,
                  stack == null ? entry.message : '${entry.message}\n\n$stack',
                ),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: Text(l10n.commonCopy),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
