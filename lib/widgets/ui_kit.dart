import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'app_motion.dart';

/// Material You 风格的圆角卡片容器。
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: color ?? scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: double.infinity,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class TonalIcon extends StatelessWidget {
  const TonalIcon({
    super.key,
    required this.icon,
    this.size = 44,
    this.background,
    this.foreground,
  });

  final IconData icon;
  final double size;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background ?? scheme.primaryContainer,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(
        icon,
        size: size * 0.5,
        color: foreground ?? scheme.onPrimaryContainer,
      ),
    );
  }
}

/// 带复制按钮的只读数值行。
class CopyableValue extends StatelessWidget {
  const CopyableValue({
    super.key,
    required this.label,
    required this.value,
    this.monospace = true,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 3),
              SelectableText(
                value,
                style: textTheme.bodyMedium?.copyWith(
                  fontFamily: monospace ? 'monospace' : null,
                  letterSpacing: monospace ? 0.3 : null,
                ),
              ),
            ],
          ),
        ),
        CopyIconButton(tooltip: context.l10n.commonCopy, text: value, size: 18),
      ],
    );
  }
}

/// 复制按钮：复制成功后图标就地变成对勾再复原，不再弹出提示条。
class CopyIconButton extends StatefulWidget {
  const CopyIconButton({
    super.key,
    required this.text,
    this.tooltip,
    this.size = 20,
    this.icon = Icons.copy_rounded,
    this.filled = false,
    this.color,
  });

  final String text;
  final String? tooltip;
  final double size;
  final IconData icon;
  final bool filled;
  final Color? color;

  @override
  State<CopyIconButton> createState() => _CopyIconButtonState();
}

class _CopyIconButtonState extends State<CopyIconButton> {
  Timer? _resetTimer;
  bool _copied = false;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _handleCopy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = PopSwitcher(
      child: Icon(
        _copied ? Icons.check_rounded : widget.icon,
        key: ValueKey<bool>(_copied),
        size: widget.size,
        color: _copied
            ? scheme.primary
            : (widget.color ?? scheme.onSurfaceVariant),
      ),
    );
    final enabled = widget.text.isNotEmpty;
    final onPressed = enabled ? _handleCopy : null;
    final tooltip = widget.tooltip ?? context.l10n.commonCopy;
    if (widget.filled) {
      return IconButton.filled(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: icon,
      );
    }
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: icon,
    );
  }
}

/// 文字复制按钮：图标位置变为对勾做反馈，文案保持调用方传入的本地化文本。
class CopyTextButton extends StatefulWidget {
  const CopyTextButton({
    super.key,
    required this.text,
    required this.label,
    this.icon = Icons.copy_rounded,
    this.onCopied,
  });

  final String text;
  final String label;
  final IconData icon;
  final VoidCallback? onCopied;

  @override
  State<CopyTextButton> createState() => _CopyTextButtonState();
}

class _CopyTextButtonState extends State<CopyTextButton> {
  Timer? _resetTimer;
  bool _copied = false;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _handleCopy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    widget.onCopied?.call();
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextButton.icon(
      onPressed: widget.text.isEmpty ? null : _handleCopy,
      icon: PopSwitcher(
        child: Icon(
          _copied ? Icons.check_rounded : widget.icon,
          key: ValueKey<bool>(_copied),
          size: 18,
          color: _copied ? scheme.primary : null,
        ),
      ),
      label: Text(widget.label),
    );
  }
}

Future<void> copyText(
  BuildContext context,
  String text, {
  String? message,
}) async {
  final resolved = message ?? context.l10n.commonCopied;
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(resolved), duration: const Duration(seconds: 2)),
    );
}

/// 所有工具页统一的脚手架。
class ToolPage extends StatelessWidget {
  const ToolPage({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
    this.actions,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: textTheme.titleLarge),
            if (subtitle != null)
              Text(
                subtitle!,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        actions: actions,
      ),
      body: SafeArea(top: false, child: child),
    );
  }
}
