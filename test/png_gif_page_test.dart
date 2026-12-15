import 'package:flupix/l10n/l10n.dart';
import 'package:flupix/tools/png_to_gif_page.dart';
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
  testWidgets('PNG 转 GIF 页面展示空状态与导入入口', (tester) async {
    await tester.pumpWidget(_host(const PngToGifPage()));
    await tester.pumpAndSettle();

    expect(find.text('PNG 转 GIF'), findsOneWidget);
    expect(find.text('选择 PNG 图片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
