import 'dart:typed_data';

import 'package:flupix/core/error_log.dart';
import 'package:flupix/core/qr/qr_decode.dart';
import 'package:flupix/l10n/l10n.dart';
import 'package:flupix/screens/settings/error_log_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Widget child) {
  return MaterialApp(
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: child,
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ErrorLog.instance.clear();
  });

  tearDown(() async {
    await ErrorLog.instance.clear();
  });

  test('记录按时间倒序保存并保留级别与堆栈', () {
    final log = ErrorLog.instance;
    log.record(ErrorLogSource.framework, '界面异常', stack: '#0 main');
    log.record(ErrorLogSource.async, '异步异常');

    expect(log.entries.first.message, '异步异常');
    expect(log.entries.first.level, ErrorLogLevel.error);
    expect(log.entries.last.message, '界面异常');
    expect(log.entries.last.stack, '#0 main');
  });

  test('业务异常按警告级别记录，运行日志按日志级别记录', () {
    final log = ErrorLog.instance;
    log.reportHandled(StateError('下载失败'));
    log.recordPrint('第三库输出一行日志');

    final warning = log.entriesOf(ErrorLogLevel.warning).single;
    expect(warning.source, ErrorLogSource.handled);
    expect(warning.message, contains('下载失败'));

    final info = log.entriesOf(ErrorLogLevel.info).single;
    expect(info.source, ErrorLogSource.log);
    expect(log.countOf(ErrorLogLevel.error), 0);
    expect(log.countOf(null), 2);
  });

  test('同一内容在一秒内重复出现时只保留一条', () {
    final log = ErrorLog.instance;
    log.reportHandled(StateError('网络请求失败'));
    log.reportHandled(StateError('网络请求失败'));

    expect(log.countOf(ErrorLogLevel.warning), 1);
  });

  test('超出上限时丢弃最旧的记录', () {
    final log = ErrorLog.instance;
    for (var i = 0; i <= ErrorLog.maxEntries; i++) {
      log.record(ErrorLogSource.platform, '错误 $i');
    }

    expect(log.countOf(null), ErrorLog.maxEntries);
    expect(log.entries.first.message, '错误 ${ErrorLog.maxEntries}');
    expect(log.entries.last.message, '错误 1');
  });

  test('大量日志与警告不会挤掉错误记录', () {
    final log = ErrorLog.instance;
    log.record(ErrorLogSource.framework, '关键崩溃');
    for (var i = 0; i < 400; i++) {
      log.recordPrint('运行日志 $i');
    }
    for (var i = 0; i < 300; i++) {
      log.reportHandled(StateError('批量失败 $i'));
    }

    final errors = log.entriesOf(ErrorLogLevel.error);
    expect(errors.single.message, '关键崩溃');
    expect(
      log.countOf(ErrorLogLevel.info),
      lessThanOrEqualTo(ErrorLog.maxLogEntries),
    );
    expect(
      log.countOf(ErrorLogLevel.warning),
      lessThanOrEqualTo(ErrorLog.maxWarningEntries),
    );
    expect(log.countOf(null), lessThanOrEqualTo(ErrorLog.maxEntries));
  });

  test('错误队列占满时新日志不会挤掉错误记录', () {
    final log = ErrorLog.instance;
    for (var i = 0; i <= ErrorLog.maxEntries; i++) {
      log.record(ErrorLogSource.platform, '错误 $i');
    }
    log.recordPrint('占满后的运行日志');

    expect(log.countOf(ErrorLogLevel.error), ErrorLog.maxEntries);
    expect(log.entries.first.message, '错误 ${ErrorLog.maxEntries}');
  });

  test('记录经合并写盘后可从磁盘恢复', () async {
    final log = ErrorLog.instance;
    log.record(ErrorLogSource.framework, '落盘错误');
    log.reportHandled(StateError('落盘警告'));

    await log.flush();

    final preferences = await SharedPreferences.getInstance();
    final keys = preferences.getKeys();
    expect(keys, isNotEmpty);
    final raw = preferences.getString(keys.first);
    expect(raw, isNotNull);
    expect(raw, contains('落盘错误'));
    expect(raw, contains('落盘警告'));
  });

  test('画面中没有二维码时不产生错误或日志记录', () {
    final luma = Int8List(64 * 64);
    expect(decodeQrFromLuma(luma, 64, 64), isNull);
    expect(ErrorLog.instance.isEmpty, isTrue);
  });

  test('解析持久化数据时兼容缺失级别与未知来源', () {
    final entry = ErrorLogEntry.tryParse({
      'time': '2026-12-17T10:00:00.000',
      'source': 'unknown',
      'message': '旧版本记录',
    });

    expect(entry, isNotNull);
    expect(entry!.level, ErrorLogLevel.error);
    expect(entry.source, ErrorLogSource.framework);
    expect(entry.stack, isNull);
    expect(ErrorLogEntry.tryParse({'message': '缺少时间'}), isNull);
  });

  testWidgets('错误信息页展示记录并支持按级别筛选', (tester) async {
    ErrorLog.instance.reportHandled(StateError('下载失败'));
    ErrorLog.instance.recordPrint('插件输出的一行日志');

    await tester.pumpWidget(_host(const ErrorLogPage()));
    await tester.pumpAndSettle();

    expect(find.text('警告 · 业务异常'), findsOneWidget);
    expect(find.text('日志 · 运行日志'), findsOneWidget);

    await tester.tap(find.text('日志 1'));
    await tester.pumpAndSettle();

    expect(find.text('日志 · 运行日志'), findsOneWidget);
    expect(find.text('警告 · 业务异常'), findsNothing);

    // 写盘由合并窗口触发，测试结束前清掉挂起的定时器。
    await ErrorLog.instance.flush();
  });
}
