import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'core/app_settings.dart';
import 'core/error_log.dart';

void main() {
  // 应用整体运行在受监控的 Zone 中：未捕获异常与 print 输出都会进入错误信息页。
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // 尽早挂载错误捕获，让启动阶段的异常也能在开发者选项中查看。
      await ErrorLog.instance.install();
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
