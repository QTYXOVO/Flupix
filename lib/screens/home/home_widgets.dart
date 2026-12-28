import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/tool_item.dart';

/// 移动端横向滚动的分类分段按钮。
class CategoryBar extends StatelessWidget {
  const CategoryBar({
    super.key,
    required this.categories,
    required this.selected,
    required this.onSelected,
  });

  final List<ToolCategory> categories;
  final ToolCategory? selected;
  final ValueChanged<ToolCategory?> onSelected;

  @override
  Widget build(BuildContext context) {
    return ListView(
      scrollDirection: Axis.horizontal,
      children: [
        _CategoryPill(
          label: context.l10n.homeFilterAll,
          selected: selected == null,
          onTap: () => onSelected(null),
        ),
        for (final category in categories)
          _CategoryPill(
            label: category.label,
            selected: selected == category,
            onTap: () => onSelected(category),
          ),
      ],
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? scheme.primary : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              label,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
                color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 带图标与提示的分组标题，例如「常用工具」。
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.hint, this.icon});

  final String title;
  final String? hint;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 17, color: scheme.primary),
          const SizedBox(width: 6),
        ],
        Text(
          title,
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (hint != null) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: hint!,
            child: Icon(
              Icons.info_outline_rounded,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// 列表标题 + 数量徽标，可选地展示操作提示。
class ListHeader extends StatelessWidget {
  const ListHeader({
    super.key,
    required this.title,
    required this.count,
    this.hint,
  });

  final String title;
  final int count;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Text(
          title,
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '$count',
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (hint != null) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: hint!,
            child: Icon(
              Icons.info_outline_rounded,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class EmptySearchState extends StatelessWidget {
  const EmptySearchState({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 64),
      child: Column(
        children: [
          Icon(
            Icons.search_off_rounded,
            size: 44,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.homeSearchEmpty,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.homeSearchEmptyHint,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 移动端底部的搜索 / 分类 / 设置快捷栏。
class MobileQuickBar extends StatelessWidget {
  const MobileQuickBar({
    super.key,
    required this.categoryActive,
    required this.onSearch,
    required this.onDownloads,
    required this.onCategory,
    required this.onSettings,
  });

  final bool categoryActive;
  final VoidCallback onSearch;
  final VoidCallback onDownloads;
  final VoidCallback onCategory;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      elevation: 3,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              _QuickAction(
                icon: Icons.search_rounded,
                label: l10n.homeQuickSearch,
                onTap: onSearch,
              ),
              _QuickAction(
                icon: Icons.category_outlined,
                label: l10n.homeQuickCategory,
                onTap: onCategory,
                active: categoryActive,
              ),
              _QuickAction(
                icon: Icons.download_outlined,
                label: l10n.downloadsTitle,
                onTap: onDownloads,
              ),
              _QuickAction(
                icon: Icons.settings_outlined,
                label: l10n.homeQuickSettings,
                onTap: onSettings,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final foreground = active ? scheme.primary : scheme.onSurfaceVariant;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: foreground),
            const SizedBox(height: 2),
            Text(
              label,
              style: textTheme.labelSmall?.copyWith(
                color: foreground,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
