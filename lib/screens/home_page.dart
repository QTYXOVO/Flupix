import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_settings.dart';
import '../core/error_log.dart';
import '../core/platform_capabilities.dart';
import '../core/shizuku.dart';
import '../data/tool_registry.dart';
import '../l10n/l10n.dart';
import '../models/tool_item.dart';
import '../navigation/app_routes.dart';
import '../widgets/app_motion.dart';
import '../widgets/app_search_field.dart';
import '../widgets/app_sidebar.dart';
import 'home/embedded_tool_host.dart';
import 'home/home_widgets.dart';
import 'home/tool_cards.dart';
import 'settings/update_flow.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.settings});

  final AppSettings settings;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  ToolCategory? _filter;
  String _query = '';
  bool _wideLayout = true;
  ToolItem? _activeTool;

  /// 分类切换时自增，让工具卡片重新播放入场动画。
  int _gridEpoch = 0;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _wideSearchFocus = FocusNode();
  final FocusNode _compactSearchFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_handleSettingsChanged);
    // 每次进入应用自动检查更新；仅在检测成功且发现新版本时弹窗。
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdateOnLaunch());
  }

  Future<void> _checkUpdateOnLaunch() async {
    final result = await UpdateFlow.checkSilently();
    if (result == null || !result.hasUpdate) return;
    final version = await UpdateFlow.currentVersion();
    if (!mounted) return;
    await UpdateFlow.showUpdateDialog(
      context,
      release: result.release,
      currentVersion: version,
    );
  }

  @override
  void didUpdateWidget(HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      oldWidget.settings.removeListener(_handleSettingsChanged);
      widget.settings.addListener(_handleSettingsChanged);
    }
  }

  @override
  void dispose() {
    widget.settings.removeListener(_handleSettingsChanged);
    _searchController.dispose();
    _wideSearchFocus.dispose();
    _compactSearchFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleSettingsChanged() {
    if (mounted) setState(() {});
  }

  List<ToolItem> _availablePool() {
    final showDisabled = widget.settings.showDisabledTools;
    return allTools
        .where((tool) => showDisabled || tool.isAvailableOnCurrentPlatform)
        .toList();
  }

  List<ToolCategory> _categoriesFor(List<ToolItem> pool) {
    return ToolCategory.values
        .where((category) => pool.any((tool) => tool.category == category))
        .toList();
  }

  List<ToolItem> _searchTools(List<ToolItem> tools, AppLocalizations l10n) {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return tools;
    return tools
        .where(
          (tool) => '${tool.title(l10n)} ${tool.subtitle(l10n)}'
              .toLowerCase()
              .contains(query),
        )
        .toList();
  }

  List<ToolItem> _favoritesFor(List<ToolItem> pool) {
    final byId = {for (final tool in allTools) tool.id: tool};
    final favorites = <ToolItem>[];
    for (final id in widget.settings.favoriteTools) {
      final tool = byId[id];
      if (tool != null && pool.contains(tool)) favorites.add(tool);
    }
    return favorites;
  }

  void _setFilter(ToolCategory? category) {
    if (_filter == category) return;
    setState(() {
      _filter = category;
      _activeTool = null;
      _gridEpoch++;
    });
  }

  void _onQueryChanged(String value) {
    setState(() {
      _query = value;
      _activeTool = null;
    });
  }

  void _focusSearch() {
    final node = AppCapabilities.isDesktop && _wideLayout
        ? _wideSearchFocus
        : _compactSearchFocus;
    node.requestFocus();
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(AppRoutes.settings(widget.settings));
  }

  Future<void> _openDownloads() async {
    await Navigator.of(context).push(AppRoutes.downloads());
  }

  void _pushTool(ToolItem tool) {
    if (AppCapabilities.isDesktop && _wideLayout) {
      setState(() => _activeTool = tool);
      return;
    }
    Navigator.of(context).push(AppRoutes.tool(tool.builder));
  }

  void _closeTool() {
    if (_activeTool == null) return;
    setState(() => _activeTool = null);
  }

  Future<void> _openTool(ToolItem tool) async {
    if (!tool.requiresShizuku) {
      _pushTool(tool);
      return;
    }
    ShizukuStatus status;
    try {
      status = await ShizukuService().status();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      await _promptShizuku(context.l10n.homeShizukuCannotRead);
      return;
    }
    if (!mounted) return;
    if (status.ready) {
      _pushTool(tool);
      return;
    }
    await _promptShizuku(_shizukuHint(status));
  }

  String _shizukuHint(ShizukuStatus status) {
    final l10n = context.l10n;
    if (!status.shizukuInstalled) {
      return l10n.homeShizukuNotInstalled;
    }
    if (!status.shizukuRunning) {
      return l10n.homeShizukuNotRunning;
    }
    if (!status.permissionGranted) {
      return l10n.homeShizukuNotGranted;
    }
    if (status.cacheDenied) {
      return l10n.homeShizukuNotRoot;
    }
    return l10n.homeShizukuGoSettingsHint;
  }

  Future<void> _promptShizuku(String message) async {
    final goSettings = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.homeShizukuPermissionTitle),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.l10n.homeShizukuGoSettings),
          ),
        ],
      ),
    );
    if (goSettings != true || !mounted) return;
    await _openSettings();
  }

  Future<void> _showCategorySheet(List<ToolCategory> categories) async {
    final l10n = context.l10n;
    final current = _filter;
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    l10n.homeCategorySheetTitle,
                    style: Theme.of(sheetContext).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.apps_rounded),
                title: Text(l10n.homeFilterAll),
                trailing: current == null
                    ? Icon(Icons.check_rounded, color: scheme.primary)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop('all'),
              ),
              for (final category in categories)
                ListTile(
                  leading: Icon(_categoryIcon(category)),
                  title: Text(category.label),
                  trailing: current == category
                      ? Icon(Icons.check_rounded, color: scheme.primary)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(category.name),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (result == null || !mounted) return;
    if (result == 'all') {
      _setFilter(null);
      return;
    }
    _setFilter(
      ToolCategory.values.firstWhere((category) => category.name == result),
    );
  }

  Future<void> _showToolActions(ToolItem tool) async {
    final l10n = context.l10n;
    final favorite = widget.settings.isFavorite(tool.id);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(tool.icon),
              title: Text(
                tool.title(l10n),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(tool.subtitle(l10n)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                favorite ? Icons.push_pin : Icons.push_pin_outlined,
              ),
              title: Text(
                favorite ? l10n.homeFavoriteRemove : l10n.homeFavoriteAdd,
              ),
              onTap: () => Navigator.of(sheetContext).pop('toggle'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == 'toggle' && mounted) _toggleFavorite(tool);
  }

  void _toggleFavorite(ToolItem tool) {
    widget.settings.toggleFavorite(tool.id);
  }

  IconData _categoryIcon(ToolCategory category) => switch (category) {
    ToolCategory.convert => Icons.swap_horiz_rounded,
    ToolCategory.text => Icons.text_fields_rounded,
    ToolCategory.generate => Icons.auto_awesome_rounded,
    ToolCategory.game => Icons.sports_esports_rounded,
    ToolCategory.other => Icons.widgets_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return AppCapabilities.isDesktop
        ? _buildDesktop(context)
        : _buildMobile(context);
  }

  // ---------------------------------------------------------------------------
  // 移动端
  // ---------------------------------------------------------------------------

  Widget _buildMobile(BuildContext context) {
    final l10n = context.l10n;
    final pool = _availablePool();
    final categories = _categoriesFor(pool);
    final filter = categories.contains(_filter) ? _filter : null;
    final scoped = filter == null
        ? pool
        : pool.where((tool) => tool.category == filter).toList();
    final tools = _searchTools(scoped, l10n);
    final favorites = _favoritesFor(pool);
    final showFavorites =
        _query.trim().isEmpty && filter == null && favorites.isNotEmpty;

    final slivers = <Widget>[
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSearchField(
                controller: _searchController,
                focusNode: _compactSearchFocus,
                hintText: l10n.homeSearchHint,
                dense: true,
                onChanged: _onQueryChanged,
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 38,
                child: CategoryBar(
                  categories: categories,
                  selected: filter,
                  onSelected: _setFilter,
                ),
              ),
            ],
          ),
        ),
      ),
    ];

    if (showFavorites) {
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          sliver: SliverToBoxAdapter(
            child: SectionHeader(
              title: l10n.homeFavorites,
              hint: l10n.homeFavoritesHint,
              icon: Icons.push_pin_rounded,
            ),
          ),
        ),
      );
      slivers.add(_mobileGrid(favorites, bottom: 4));
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          sliver: SliverToBoxAdapter(
            child: ListHeader(
              title: l10n.homeAllTools,
              count: tools.length,
              hint: l10n.homeFavoritesHint,
            ),
          ),
        ),
      );
    } else {
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          sliver: SliverToBoxAdapter(
            child: ListHeader(
              title: filter?.label ?? l10n.homeAllTools,
              count: tools.length,
              hint: l10n.homeFavoritesHint,
            ),
          ),
        ),
      );
    }

    if (tools.isEmpty) {
      slivers.add(const SliverToBoxAdapter(child: EmptySearchState()));
    } else {
      slivers.add(_mobileGrid(tools, bottom: 24));
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Row(
          children: [
            Image.asset(
              'assets/app_icon.png',
              width: 24,
              height: 24,
              filterQuality: FilterQuality.medium,
            ),
            const SizedBox(width: 10),
            Text(
              'Flupix',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
            ),
          ],
        ),
      ),
      bottomNavigationBar: MobileQuickBar(
        categoryActive: filter != null,
        onSearch: _focusSearch,
        onDownloads: _openDownloads,
        onCategory: () => _showCategorySheet(categories),
        onSettings: _openSettings,
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          controller: _scrollController,
          slivers: slivers,
        ),
      ),
    );
  }

  Widget _mobileGrid(List<ToolItem> tools, {required double bottom}) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, bottom),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          mainAxisExtent: 130,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final tool = tools[index];
          return StaggeredEntrance(
            key: ValueKey<String>('$_gridEpoch-${tool.id}'),
            index: index,
            child: MobileToolCard(
              tool: tool,
              favorite: widget.settings.isFavorite(tool.id),
              onTap: tool.isAvailableOnCurrentPlatform
                  ? () => _openTool(tool)
                  : null,
              onShowActions: () => _showToolActions(tool),
            ),
          );
        }, childCount: tools.length),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 桌面端
  // ---------------------------------------------------------------------------

  Widget _buildDesktop(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final pool = _availablePool();
    final categories = _categoriesFor(pool);
    final filter = categories.contains(_filter) ? _filter : null;
    final scoped = filter == null
        ? pool
        : pool.where((tool) => tool.category == filter).toList();
    final tools = _searchTools(scoped, l10n);
    final favorites = _favoritesFor(pool);
    final showFavorites =
        _query.trim().isEmpty && filter == null && favorites.isNotEmpty;

    final entries = _sidebarEntries(categories, l10n);

    return LayoutBuilder(
      builder: (context, constraints) {
        _wideLayout = constraints.maxWidth >= 960;
        final sidebar = AppSidebar(
          selectedId: filter?.name ?? 'all',
          search: _wideLayout
              ? AppSearchField(
                  controller: _searchController,
                  focusNode: _wideSearchFocus,
                  hintText: l10n.homeSearchHint,
                  dense: true,
                  onChanged: _onQueryChanged,
                )
              : null,
          entries: entries,
          footer: SidebarEntry(
            id: 'settings',
            label: l10n.commonSettings,
            icon: Icons.settings_outlined,
            onTap: _openSettings,
          ),
        );
        final homeContent = _buildDesktopContent(
          context,
          wide: _wideLayout,
          tools: tools,
          favorites: favorites,
          showFavorites: showFavorites,
          filter: filter,
        );
        final showEmbeddedTool = _wideLayout && _activeTool != null;
        final content = Stack(
          fit: StackFit.expand,
          children: [
            homeContent,
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: AppMotion.normal,
                switchInCurve: AppMotion.enter,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.02),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: showEmbeddedTool
                    ? EmbeddedToolHost(
                        key: ValueKey('tool-${_activeTool!.id}'),
                        tool: _activeTool!,
                        onExit: _closeTool,
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        );
        final shortcuts = <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              _focusSearch,
          const SingleActivator(LogicalKeyboardKey.comma, control: true):
              _openSettings,
          const SingleActivator(LogicalKeyboardKey.escape): _closeTool,
        };

        if (_wideLayout) {
          return Scaffold(
            body: CallbackShortcuts(
              bindings: shortcuts,
              child: Focus(
                autofocus: true,
                child: Row(
                  children: [
                    SizedBox(width: 272, child: sidebar),
                    VerticalDivider(
                      width: 1,
                      color: scheme.outlineVariant.withValues(alpha: 0.6),
                    ),
                    Expanded(child: content),
                  ],
                ),
              ),
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 4,
            title: const Text('Flupix'),
            leading: Builder(
              builder: (context) => IconButton(
                tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
                icon: const Icon(Icons.menu_rounded),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
            actions: [
              IconButton(
                tooltip: l10n.commonSettings,
                icon: const Icon(Icons.settings_outlined),
                onPressed: _openSettings,
              ),
              const SizedBox(width: 8),
            ],
          ),
          drawer: Builder(
            builder: (drawerContext) => Drawer(
              width: 292,
              child: AppSidebar(
                selectedId: filter?.name ?? 'all',
                entries: [
                  for (final entry in entries)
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
                  id: 'settings',
                  label: l10n.commonSettings,
                  icon: Icons.settings_outlined,
                  onTap: () {
                    Navigator.of(drawerContext).pop();
                    _openSettings();
                  },
                ),
              ),
            ),
          ),
          body: CallbackShortcuts(
            bindings: shortcuts,
            child: Focus(autofocus: true, child: content),
          ),
        );
      },
    );
  }

  List<SidebarEntry> _sidebarEntries(
    List<ToolCategory> categories,
    AppLocalizations l10n,
  ) {
    return [
      SidebarEntry(
        id: 'downloads',
        label: l10n.downloadsTitle,
        icon: Icons.download_outlined,
        onTap: _openDownloads,
      ),
      SidebarEntry(
        id: 'all',
        label: l10n.homeFilterAll,
        icon: Icons.apps_rounded,
        onTap: () => _setFilter(null),
      ),
      for (final category in categories)
        SidebarEntry(
          id: category.name,
          label: category.label,
          icon: _categoryIcon(category),
          onTap: () => _setFilter(category),
        ),
    ];
  }

  Widget _buildDesktopContent(
    BuildContext context, {
    required bool wide,
    required List<ToolItem> tools,
    required List<ToolItem> favorites,
    required bool showFavorites,
    required ToolCategory? filter,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = wide
            ? math.max(32.0, (constraints.maxWidth - 1180) / 2)
            : 20.0;
        return CustomScrollView(
          controller: _scrollController,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, wide ? 28 : 12, side, 10),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!wide) ...[
                      AppSearchField(
                        controller: _searchController,
                        focusNode: _compactSearchFocus,
                        hintText: l10n.homeSearchHint,
                        dense: true,
                        onChanged: _onQueryChanged,
                      ),
                      const SizedBox(height: 16),
                    ],
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                showFavorites
                                    ? l10n.homeFavorites
                                    : (filter?.label ?? l10n.homeAllTools),
                                style: textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                showFavorites
                                    ? l10n.homeFavoritesHint
                                    : l10n.homeToolCount(tools.length),
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (wide && !showFavorites)
                          Row(
                            children: [
                              Icon(
                                Icons.keyboard_command_key_rounded,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                l10n.homeShortcutSearch,
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (showFavorites) ...[
              _desktopGrid(favorites, side, bottom: 6),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, 14, side, 2),
                sliver: SliverToBoxAdapter(
                  child: ListHeader(
                    title: l10n.homeAllTools,
                    count: tools.length,
                    hint: l10n.homeFavoritesHint,
                  ),
                ),
              ),
            ],
            if (tools.isEmpty)
              const SliverToBoxAdapter(child: EmptySearchState())
            else
              _desktopGrid(tools, side, bottom: 32),
          ],
        );
      },
    );
  }

  Widget _desktopGrid(
    List<ToolItem> tools,
    double side, {
    required double bottom,
  }) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(side, 8, side, bottom),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 380,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          mainAxisExtent: 96,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final tool = tools[index];
          return StaggeredEntrance(
            key: ValueKey<String>('$_gridEpoch-${tool.id}'),
            index: index,
            child: DesktopToolCard(
              tool: tool,
              favorite: widget.settings.isFavorite(tool.id),
              onTap: tool.isAvailableOnCurrentPlatform
                  ? () => _openTool(tool)
                  : null,
              onShowActions: () => _showToolActions(tool),
              onToggleFavorite: () => _toggleFavorite(tool),
            ),
          );
        }, childCount: tools.length),
      ),
    );
  }
}
