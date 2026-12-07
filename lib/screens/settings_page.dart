import 'package:flutter/material.dart';

import '../core/app_settings.dart';
import '../core/platform_capabilities.dart';
import '../l10n/l10n.dart';
import '../widgets/app_sidebar.dart';
import '../widgets/ui_kit.dart';
import 'settings/about_update_card.dart';
import 'settings/appearance_section.dart';
import 'settings/feature_visibility_section.dart';
import 'settings/proxy_card.dart';
import 'settings/shizuku_card.dart';
import 'settings/update_action.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.settings});

  final AppSettings settings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final GlobalKey _appearanceKey = GlobalKey();
  final GlobalKey _featuresKey = GlobalKey();
  final GlobalKey _networkKey = GlobalKey();
  final GlobalKey _aboutKey = GlobalKey();

  String _activeSection = 'appearance';

  List<_SettingsSectionData> _sections(AppLocalizations l10n) {
    return [
      _SettingsSectionData(
        id: 'appearance',
        key: _appearanceKey,
        title: l10n.settingsGroupAppearance,
        icon: Icons.palette_outlined,
        child: AppearanceSection(settings: widget.settings),
      ),
      _SettingsSectionData(
        id: 'features',
        key: _featuresKey,
        title: l10n.settingsGroupFeatures,
        icon: Icons.dashboard_customize_outlined,
        child: FeatureVisibilitySection(settings: widget.settings),
      ),
      if (AppCapabilities.isWindows)
        _SettingsSectionData(
          id: 'network',
          key: _networkKey,
          title: l10n.settingsGroupNetwork,
          icon: Icons.vpn_lock_outlined,
          child: const ProxyCard(),
        ),
      if (AppCapabilities.isAndroid)
        _SettingsSectionData(
          id: 'network',
          key: _networkKey,
          title: l10n.settingsGroupNetwork,
          icon: Icons.shield_outlined,
          child: const ShizukuCard(),
        ),
      _SettingsSectionData(
        id: 'about',
        key: _aboutKey,
        title: l10n.settingsGroupAbout,
        icon: Icons.info_outline_rounded,
        child: const AboutUpdateCard(),
      ),
    ];
  }

  void _jumpTo(String id, GlobalKey key) {
    setState(() => _activeSection = id);
    final target = key.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      alignment: 0.04,
    );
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

  Widget _buildMobile(BuildContext context, AppLocalizations l10n) {
    final sections = _sections(l10n);
    return ToolPage(
      title: l10n.settingsTitle,
      subtitle: _subtitle(l10n),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: const UpdateActionButton(),
          ),
          const SizedBox(height: 14),
          for (final section in sections) ...[
            _SettingsGroup(
              key: section.key,
              title: section.title,
              child: section.child,
            ),
            const SizedBox(height: 20),
          ],
        ],
      ),
    );
  }

  Widget _buildDesktop(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final sections = _sections(l10n);
    final entries = [
      for (final section in sections)
        SidebarEntry(
          id: section.id,
          label: section.title,
          icon: section.icon,
          onTap: () => _jumpTo(section.id, section.key),
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final sidebarEntries = entries;
        final sidebar = AppSidebar(
          selectedId: _activeSection,
          entries: sidebarEntries,
          footer: SidebarEntry(
            id: 'home',
            label: l10n.settingsNavHome,
            icon: Icons.arrow_back_rounded,
            onTap: () => Navigator.of(context).maybePop(),
          ),
        );
        final content = _buildDesktopContent(
          context,
          l10n,
          sections,
          wide: wide,
        );

        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                SizedBox(width: 272, child: sidebar),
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
                selectedId: _activeSection,
                entries: [
                  for (final entry in sidebarEntries)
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

  Widget _buildDesktopContent(
    BuildContext context,
    AppLocalizations l10n,
    List<_SettingsSectionData> sections, {
    required bool wide,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            wide ? 32 : 20,
            wide ? 28 : 16,
            wide ? 32 : 20,
            32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.settingsTitle,
                            style: textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _subtitle(l10n),
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const UpdateActionButton(),
                  ],
                )
              else
                Align(
                  alignment: Alignment.centerRight,
                  child: const UpdateActionButton(),
                ),
              const SizedBox(height: 24),
              for (final section in sections) ...[
                _SettingsGroup(
                  key: section.key,
                  title: section.title,
                  child: section.child,
                ),
                const SizedBox(height: 24),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionData {
  const _SettingsSectionData({
    required this.id,
    required this.key,
    required this.title,
    required this.icon,
    required this.child,
  });

  final String id;
  final GlobalKey key;
  final String title;
  final IconData icon;
  final Widget child;
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: textTheme.titleSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 10),
        child,
      ],
    );
  }
}
