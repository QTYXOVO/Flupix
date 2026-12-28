// B 站网页账号密码登录页：内嵌桌面版 WebView，登录后读取 Cookie 完成授权。

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/bili/bili_auth.dart';
import '../../core/bili/bili_exceptions.dart';
import '../../core/error_log.dart';
import '../../l10n/l10n.dart';
import 'bili_widgets.dart';

/// 桌面版 Chrome 的 User-Agent，避免 B 站识别为移动 WebView 而跳转或限制。
const String biliDesktopUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36';

/// B 站登录态所依赖的 Cookie 字段名，读取时仅保留这些字段。
const Set<String> biliLoginCookieNames = {
  'SESSDATA',
  'bili_jct',
  'DedeUserID',
  'DedeUserID__ckMd5',
  'buvid3',
  'buvid4',
  'ac_time_value',
};

/// 网页登录入口页。
class BiliWebLoginPage extends StatefulWidget {
  const BiliWebLoginPage({super.key, required this.auth});

  final BiliAuthService auth;

  @override
  State<BiliWebLoginPage> createState() => _BiliWebLoginPageState();
}

class _BiliWebLoginPageState extends State<BiliWebLoginPage> {
  bool _collecting = false;
  String? _error;

  Future<void> _collect() async {
    if (_collecting) return;
    setState(() {
      _collecting = true;
      _error = null;
    });
    try {
      final cookies = await CookieManager.instance().getCookies(
        url: WebUri('https://www.bilibili.com'),
      );
      final values = <String, String>{};
      for (final cookie in cookies) {
        if (biliLoginCookieNames.contains(cookie.name)) {
          final value = cookie.value.trim();
          if (value.isNotEmpty) values[cookie.name] = value;
        }
      }
      if (!mounted) return;
      if (!values.containsKey('SESSDATA')) {
        setState(() {
          _collecting = false;
          _error = context.l10n.biliWebLoginNoSession;
        });
        return;
      }
      await widget.auth.loginWithCookies(values);
      if (!mounted) return;
      setState(() => _collecting = false);
      Navigator.of(context).pop(true);
    } on BiliException catch (error) {
      if (!mounted) return;
      setState(() {
        _collecting = false;
        _error = biliErrorMessage(context.l10n, error);
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      setState(() {
        _collecting = false;
        _error = biliErrorMessage(context.l10n, error);
      });
    }
  }

  bool _isExternalScheme(String? url) {
    if (url == null || url.isEmpty) return false;
    return !url.startsWith('http://') &&
        !url.startsWith('https://') &&
        !url.startsWith('about:');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.biliWebLoginTitle),
        actions: [
          if (_error == null)
            TextButton(
              onPressed: _collecting ? null : _collect,
              child: Text(_collecting ? l10n.biliWebLoginReading : l10n.commonDone),
            )
          else
            TextButton(
              onPressed: _collect,
              child: Text(l10n.commonRetry),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(
                url: WebUri('https://passport.bilibili.com/login'),
              ),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                thirdPartyCookiesEnabled: true,
                useShouldOverrideUrlLoading: true,
                supportZoom: true,
                userAgent: biliDesktopUserAgent,
                transparentBackground: false,
              ),
              shouldOverrideUrlLoading: (controller, navigationAction) async {
                final url = navigationAction.request.url?.toString();
                // 拦截 bilibili:// 等自定义协议，避免在 WebView 中打开失败。
                if (_isExternalScheme(url)) {
                  return NavigationActionPolicy.CANCEL;
                }
                return NavigationActionPolicy.ALLOW;
              },
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            color: scheme.surfaceContainerLow,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  BiliNotice(message: _error!),
                  const SizedBox(height: 12),
                ],
                Text(
                  l10n.biliWebLoginHint,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _collecting ? null : _collect,
                  icon: _collecting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.login_rounded, size: 18),
                  label: Text(
                    _collecting
                        ? l10n.biliWebLoginReading
                        : l10n.biliWebLoginSubmit,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
