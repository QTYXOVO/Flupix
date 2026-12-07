import 'package:flutter/material.dart';

import '../../models/tool_item.dart';

/// 桌面端嵌入右侧内容区的工具宿主。
///
/// 使用一个内嵌 [Navigator] 承载工具页，使工具页自带的返回按钮
/// 只退出当前工具，而不会关闭整个首页；同时工具内部的页面跳转
/// 也停留在右侧内容区，侧边栏始终可见。
class EmbeddedToolHost extends StatefulWidget {
  const EmbeddedToolHost({super.key, required this.tool, required this.onExit});

  final ToolItem tool;
  final VoidCallback onExit;

  @override
  State<EmbeddedToolHost> createState() => _EmbeddedToolHostState();
}

class _EmbeddedToolHostState extends State<EmbeddedToolHost> {
  late final _ExitToHomeObserver _observer = _ExitToHomeObserver(widget.onExit);

  @override
  void didUpdateWidget(EmbeddedToolHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _observer.onExit = widget.onExit;
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      observers: [_observer],
      onGenerateInitialRoutes: (navigator, initialRoute) => [
        // 占位首页：工具页返回时回到这里，再由观察者通知外部退出嵌入模式。
        MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()),
        MaterialPageRoute<void>(builder: widget.tool.builder),
      ],
    );
  }
}

class _ExitToHomeObserver extends NavigatorObserver {
  _ExitToHomeObserver(this.onExit);

  VoidCallback onExit;
  bool _exitScheduled = false;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _scheduleExitCheck();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _scheduleExitCheck();
  }

  void _scheduleExitCheck() {
    if (_exitScheduled) return;
    _exitScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _exitScheduled = false;
      final navigator = this.navigator;
      if (navigator != null && !navigator.canPop()) {
        onExit();
      }
    });
  }
}
