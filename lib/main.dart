import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/app_settings.dart';
import 'core/error_log.dart';
import 'core/platform_capabilities.dart';

void main() {
  // 应用整体运行在受监控的 Zone 中：未捕获异常与 print 输出都会进入错误信息页。
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // 尽早挂载错误捕获，让启动阶段的异常也能在开发者选项中查看。
      await ErrorLog.instance.install();
      if (AppCapabilities.usesCustomWindowChrome) {
        await _configureWindow();
      }
      final settings = await AppSettings.load();
      runApp(FlupixApp(settings: settings));
    },
    (error, stack) {
      ErrorLog.instance.record(
        ErrorLogSource.async,
        '$error',
        stack: stack.toString(),
      );
    },
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) {
        ErrorLog.instance.recordPrint(line);
        parent.print(zone, line);
      },
    ),
  );
}

/// Windows 桌面端：在首帧渲染（窗口显示）之前隐藏原生标题栏，
/// 改由 Flutter 自绘的标题栏接管，避免原生标题栏闪烁。
Future<void> _configureWindow() async {
  try {
    final window = WindowManager.instance.getCurrent();
    if (window == null) return;
    // hidden 仅隐藏标题栏与原生控制按钮，保留可拖拽调整大小的窗口边框。
    window.titleBarStyle = TitleBarStyle.hidden;
    window.title = 'Flupix';
  } catch (_) {
    // 窗口管理器不可用时回退到原生标题栏，不影响应用启动。
  }
}
