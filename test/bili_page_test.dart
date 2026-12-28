import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flupix/core/bili/bili_auth.dart';
import 'package:flupix/core/bili/bili_client.dart';
import 'package:flupix/core/bili/bili_credential_store.dart';
import 'package:flupix/l10n/l10n.dart';
import 'package:flupix/tools/bili/bili_page.dart';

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

class _Harness {
  _Harness() {
    client = BiliClient(
      httpClient: MockClient((request) async {
        requests++;
        return http.Response('{"code":-101}', 200);
      }),
    );
    auth = BiliAuthService(
      client: client,
      store: BiliCredentialStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
  }

  late final BiliClient client;
  late final BiliAuthService auth;
  int requests = 0;

  void dispose() {
    auth.dispose();
    client.close();
  }
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('zh'));

  testWidgets('B 站页面空输入点击解析时不发请求并内联提示', (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    await tester.pumpWidget(_host(BiliPage(auth: harness.auth)));
    await tester.pumpAndSettle();

    expect(find.text(l10n.biliTitle), findsOneWidget);
    expect(find.text(l10n.biliAccountGuest), findsOneWidget);
    expect(find.text(l10n.biliResultEmpty), findsOneWidget);

    await tester.tap(find.text(l10n.biliParse));
    await tester.pump();

    expect(find.text(l10n.biliNeedInput), findsOneWidget);
    expect(harness.requests, 0);
  });

  testWidgets('B 站页面无效链接内联显示错误且不发请求', (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    await tester.pumpWidget(_host(BiliPage(auth: harness.auth)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'not a bilibili link');
    await tester.pump();
    await tester.tap(find.text(l10n.biliParse));
    await tester.pumpAndSettle();

    expect(find.text(l10n.biliErrorInvalidInput), findsOneWidget);
    expect(harness.requests, 0);
  });

  testWidgets('B 站页面在宽窗口下双栏渲染且不溢出', (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(BiliPage(auth: harness.auth)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(l10n.biliResultEmpty), findsOneWidget);
    expect(find.text(l10n.biliSavePathHint), findsOneWidget);
  });
}
