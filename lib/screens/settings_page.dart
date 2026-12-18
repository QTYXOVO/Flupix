import 'package:flutter/material.dart';

import '../core/app_settings.dart';
import '../core/platform_capabilities.dart';
import '../l10n/l10n.dart';
import '../navigation/app_routes.dart';
import '../widgets/app_sidebar.dart';
import '../widgets/ui_kit.dart';
import 'settings/about_update_card.dart';
import 'settings/appearance_section.dart';
import 'settings/developer_section.dart';
import 'settings/feature_visibility_section.dart';
import 'settings/proxy_card.dart';
import 'settings/shizuku_card.dart';

/// 设置根页。
///
/// 根页只列出设置分类，点击后进入对应子页面；
/// 桌面端采用「分类导航 + 单分类内容」的主从布局。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.settings});

  final AppSettings settings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String _activeId = 'appearance';

  List<_SettingsEntry> _entries(AppLocalizations l10n) {
    return [
      _SettingsEntry(
        id: 'appearance',
        title: l10n.settingsGroupAppearance,
        summary: l10n.settingsAppearanceSummary,
        icon: Icons.palette_outlined,
        accent: _SettingsAccent.primary,
        builder: () => AppearanceSection(settings: widget.settings),
      ),
      _SettingsEntry(
        id: 'features',
        title: l10n.settingsGroupFeatures,
        summary: l10n.settingsFeaturesSummary,
        icon: Icons.dashboard_customize_outlined,
        accent: _SettingsAccent.secondary,
        builder: () => FeatureVisibilitySection(settings: widget.settings),
      ),
      if (AppCapabilities.isWindows)
        _SettingsEntry(
          id: 'network',
          title: l10n.settingsGroupNetwork,
          summary: l10n.settingsNetworkSummaryDesktop,
          icon: Icons.vpn_lock_outlined,
          accent: _SettingsAccent.tertiary,
          builder: () => const ProxyCard(),
        ),
      if (AppCapabilities.isAndroid)
        _SettingsEntry(
          id: 'network',
          title: l10n.settingsGroupNetwork,
          summary: l10n.settingsNetworkSummaryAndroid,
          icon: Icons.shield_outlined,
          accent: _SettingsAccent.tertiary,
          builder: () => const ShizukuCard(),
        ),
      _SettingsEntry(
        id: 'about',
        title: l10n.settingsGroupAbout,
        summary: l10n.settingsAboutSummary,
        icon: Icons.info_outline_rounded,
        accent: _SettingsAccent.primary,
        builder: () => const AboutUpdateCard(),
      ),
      _SettingsEntry(
        id: 'developer',
        title: l10n.settingsGroupDeveloper,
        summary: l10n.settingsDeveloperSummary,
        icon: Icons.developer_mode_rounded,
        accent: _SettingsAccent.neutral,
        builder: () => const DeveloperSection(),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final l10n = context.l10n;
        return AppCapabilities.isDesktop
            ? _buildDesktop(context, l10n)
            : _buildMobile(context, l10n);
      },
    );
  }

  String _subtitle(AppLocalizations l10n) => AppCapabilities.isAndroid
      ? l10n.settingsSubtitleAndroid
      : l10n.settingsSubtitleDesktop;

  void _openEntry(_SettingsEntry entry) {
    Navigator.of(context).push(
      AppRoutes.settingsSection(
        title: entry.title,
        subtitle: entry.summary,
        child: entry.builder(),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 移动端：分类入口列表
  // ---------------------------------------------------------------------------

  Widget _buildMobile(BuildContext context, AppLocalizations l10n) {
    final entries = _entries(l10n);
    return ToolPage(
      title: l10n.settingsTitle,
      subtitle: _subtitle(l10n),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
            children: [_SettingsMenu(entries: entries, onOpen: _openEntry)],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 桌面端：分类导航 + 单分类内容
  // ---------------------------------------------------------------------------

  Widget _buildDesktop(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final entries = _entries(l10n);
    final active = entries.firstWhere(
      (entry) => entry.id == _activeId,
      orElse: () => entries.first,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final content = _buildDetail(context, active, wide: wide);
        final entriesBuilder = <SidebarEntry>[
          for (final entry in entries)
            SidebarEntry(
              id: entry.id,
              label: entry.title,
              icon: entry.icon,
              onTap: () => setState(() => _activeId = entry.id),
            ),
        ];

        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 272,
                  child: AppSidebar(
                    selectedId: active.id,
                    entries: entriesBuilder,
                    footer: SidebarEntry(
                      id: 'home',
                      label: l10n.settingsNavHome,
                      icon: Icons.arrow_back_rounded,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                ),
                Expanded(child: content),
              ],
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: Text(l10n.settingsTitle),
            leading: Builder(
              builder: (context) => IconButton(
                tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
                icon: const Icon(Icons.menu_rounded),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
          ),
          drawer: Builder(
            builder: (drawerContext) => Drawer(
              width: 292,
              child: AppSidebar(
                selectedId: active.id,
                entries: [
                  for (final entry in entriesBuilder)
                    SidebarEntry(
                      id: entry.id,
                      label: entry.label,
                      icon: entry.icon,
                      onTap: () {
                        entry.onTap();
                        Navigator.of(drawerContext).pop();
                      },
                    ),
                ],
                footer: SidebarEntry(
                  id: 'home',
                  label: l10n.settingsNavHome,
                  icon: Icons.arrow_back_rounded,
                  onTap: () {
                    Navigator.of(drawerContext).pop();
                    Navigator.of(context).maybePop();
                  },
                ),
              ),
            ),
          ),
          body: content,
        );
      },
    );
  }

  Widget _buildDetail(
    BuildContext context,
    _SettingsEntry entry, {
    required bool wide,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: SingleChildScrollView(
          key: PageStorageKey<String>('settings-${entry.id}'),
          padding: EdgeInsets.fromLTRB(
            wide ? 36 : 20,
            wide ? 32 : 20,
            wide ? 36 : 20,
            36,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                entry.title,
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                entry.summary,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 22),
              entry.builder(),
            ],
          ),
        ),
      ),
    );
  }
}

enum _SettingsAccent { primary, secondary, tertiary, neutral }

class _SettingsEntry {
  const _SettingsEntry({
    required this.id,
    required this.title,
    required this.summary,
    required this.icon,
    required this.accent,
    required this.builder,
  });

  final String id;
  final String title;
  final String summary;
  final IconData icon;
  final _SettingsAccent accent;
  final Widget Function() builder;
}

/// 根页的分类入口列表。
class _SettingsMenu extends StatelessWidget {
  const _SettingsMenu({required this.entries, required this.onOpen});

  final List<_SettingsEntry> entries;
  final ValueChanged<_SettingsEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 74,
                endIndent: 18,
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            _SettingsMenuTile(
              entry: entries[i],
              onTap: () => onOpen(entries[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _SettingsMenuTile extends StatelessWidget {
  const _SettingsMenuTile({required this.entry, required this.onTap});

  final _SettingsEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final (background, foreground) = switch (entry.accent) {
      _SettingsAccent.primary => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      _SettingsAccent.secondary => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      _SettingsAccent.tertiary => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      _SettingsAccent.neutral => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          children: [
            TonalIcon(
              icon: entry.icon,
              size: 44,
              background: background,
              foreground: foreground,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    entry.summary,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
