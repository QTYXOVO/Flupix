import 'package:flupix/l10n/l10n.dart';
import 'package:flupix/tools/qrcode_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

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
  testWidgets('二维码工具可切换到解析模式', (tester) async {
    await tester.pumpWidget(_host(const QrCodePage()));
    await tester.pumpAndSettle();

    expect(find.text('二维码工具'), findsOneWidget);
    expect(find.text('生成'), findsOneWidget);

    await tester.tap(find.text('解析'));
    await tester.pumpAndSettle();

    expect(find.text('从图片解析'), findsOneWidget);
    expect(find.text('相机扫描'), findsOneWidget);
  });

  testWidgets('宽窗口下解析模式使用双栏布局', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(const QrCodePage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('解析'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('从图片解析'), findsOneWidget);
    expect(find.text('识别结果会显示在这里'), findsOneWidget);
  });
}
