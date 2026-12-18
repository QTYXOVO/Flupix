import 'package:flutter/material.dart';

import '../../data/tool_registry.dart';
import '../../l10n/l10n.dart';
import '../../models/tool_item.dart';
import '../../widgets/app_motion.dart';
import '../../widgets/ui_kit.dart';

/// 移动端两列网格中的紧凑卡片。
class MobileToolCard extends StatelessWidget {
  const MobileToolCard({
    super.key,
    required this.tool,
    required this.favorite,
    required this.onTap,
    required this.onShowActions,
  });

  final ToolItem tool;
  final bool favorite;

  /// 为 null 表示当前系统不可用，卡片置灰且不可点击。
  final VoidCallback? onTap;
  final VoidCallback onShowActions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final enabled = onTap != null;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onShowActions,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Opacity(
              opacity: enabled ? 1 : 0.45,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        TonalIcon(
                          icon: tool.icon,
                          size: 38,
                          background: categoryContainer(tool.category, scheme),
                          foreground: categoryOnContainer(
                            tool.category,
                            scheme,
                          ),
                        ),
                        const Spacer(),
                        PopSwitcher(
                          child: favorite
                              ? const _PinMark()
                              : const SizedBox.shrink(),
                        ),
                        if (tool.requiresShizuku) ...[
                          const SizedBox(width: 4),
                          const _ShizukuBadge(),
                        ],
                      ],
                    ),
                    const Spacer(),
                    Text(
                      tool.title(context.l10n),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      tool.subtitle(context.l10n),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!enabled)
              const Positioned(top: 10, right: 10, child: _DisabledBadge()),
          ],
        ),
      ),
    );
  }
}

/// 桌面端横向卡片：左侧图标、右侧标题与描述，悬停时加深阴影。
class DesktopToolCard extends StatefulWidget {
  const DesktopToolCard({
    super.key,
    required this.tool,
    required this.favorite,
    required this.onTap,
    required this.onShowActions,
    required this.onToggleFavorite,
  });

  final ToolItem tool;
  final bool favorite;
  final VoidCallback? onTap;
  final VoidCallback onShowActions;
  final VoidCallback onToggleFavorite;

  @override
  State<DesktopToolCard> createState() => _DesktopToolCardState();
}

class _DesktopToolCardState extends State<DesktopToolCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = context.l10n;
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1, end: _hovering && enabled ? 6 : 1),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        builder: (context, elevation, child) => Material(
          elevation: elevation,
          shadowColor: scheme.shadow.withValues(alpha: 0.35),
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onShowActions,
          onSecondaryTap: widget.onShowActions,
          hoverColor: scheme.primary.withValues(alpha: 0.06),
          focusColor: scheme.primary.withValues(alpha: 0.10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
            child: Row(
              children: [
                Opacity(
                  opacity: enabled ? 1 : 0.45,
                  child: TonalIcon(
                    icon: widget.tool.icon,
                    size: 44,
                    background: categoryContainer(widget.tool.category, scheme),
                    foreground: categoryOnContainer(
                      widget.tool.category,
                      scheme,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Opacity(
                    opacity: enabled ? 1 : 0.45,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.tool.title(l10n),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (widget.tool.requiresShizuku) ...[
                              const SizedBox(width: 8),
                              const _ShizukuBadge(),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.tool.subtitle(l10n),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                PopSwitcher(
                  child: widget.favorite
                      ? IconButton(
                          key: const ValueKey<String>('favorite-pin'),
                          tooltip: l10n.homeFavoriteRemove,
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onToggleFavorite,
                          icon: Icon(
                            Icons.push_pin_rounded,
                            size: 18,
                            color: scheme.primary,
                          ),
                        )
                      : _hovering && enabled
                      ? IconButton(
                          key: const ValueKey<String>('favorite-hover'),
                          tooltip: l10n.homeFavoriteAdd,
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onToggleFavorite,
                          icon: Icon(
                            Icons.push_pin_outlined,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PinMark extends StatelessWidget {
  const _PinMark();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: context.l10n.homeFavorites,
      child: Icon(
        Icons.push_pin_rounded,
        size: 15,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

class _DisabledBadge extends StatelessWidget {
  const _DisabledBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        context.l10n.homeDisabledBadge,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ShizukuBadge extends StatelessWidget {
  const _ShizukuBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFFF9800),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'Shizuku',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Colors.black.withValues(alpha: 0.87),
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}
