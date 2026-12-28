// B 站登录弹层：扫码登录与 Cookie 登录。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/bili/bili_auth.dart';
import '../../core/bili/bili_exceptions.dart';
import '../../core/error_log.dart';
import '../../l10n/l10n.dart';
import '../../navigation/app_routes.dart';
import '../../widgets/app_motion.dart';
import '../../widgets/ui_kit.dart';
import 'bili_widgets.dart';

enum BiliLoginMethod { qr, cookie, web }

class BiliLoginSheet extends StatefulWidget {
  const BiliLoginSheet({super.key, required this.auth});

  final BiliAuthService auth;

  @override
  State<BiliLoginSheet> createState() => _BiliLoginSheetState();
}

class _BiliLoginSheetState extends State<BiliLoginSheet> {
  static const Duration _pollInterval = Duration(milliseconds: 1500);

  BiliLoginMethod _method = BiliLoginMethod.qr;

  BiliQrCode? _qrCode;
  BiliQrStatus? _qrStatus;
  bool _qrLoading = false;
  bool _qrPolling = false;
  String? _qrError;
  Timer? _qrTimer;
  Timer? _closeTimer;
  int _qrGeneration = 0;

  final TextEditingController _cookieController = TextEditingController();
  bool _cookieBusy = false;
  String? _cookieError;

  @override
  void initState() {
    super.initState();
    _startQr();
  }

  @override
  void dispose() {
    _qrGeneration++;
    _qrTimer?.cancel();
    _qrTimer = null;
    _closeTimer?.cancel();
    _closeTimer = null;
    _cookieController.dispose();
    super.dispose();
  }

  void _stopQrTimer() {
    _qrTimer?.cancel();
    _qrTimer = null;
  }

  void _startQrTimer() {
    _stopQrTimer();
    _qrTimer = Timer.periodic(_pollInterval, (_) => _pollQr());
  }

  Future<void> _startQr() async {
    final generation = ++_qrGeneration;
    _stopQrTimer();
    _closeTimer?.cancel();
    _closeTimer = null;
    setState(() {
      _qrCode = null;
      _qrStatus = null;
      _qrLoading = true;
      _qrError = null;
    });
    try {
      final code = await widget.auth.createQrCode();
      if (!mounted || generation != _qrGeneration) return;
      setState(() {
        _qrCode = code;
        _qrStatus = BiliQrStatus.waiting;
        _qrLoading = false;
      });
      if (_method == BiliLoginMethod.qr) _startQrTimer();
    } on BiliException catch (error) {
      if (!mounted || generation != _qrGeneration) return;
      setState(() {
        _qrLoading = false;
        _qrCode = null;
        _qrStatus = null;
        _qrError = biliErrorMessage(context.l10n, error);
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted || generation != _qrGeneration) return;
      setState(() {
        _qrLoading = false;
        _qrCode = null;
        _qrStatus = null;
        _qrError = biliErrorMessage(context.l10n, error);
      });
    }
  }

  Future<void> _pollQr() async {
    final code = _qrCode;
    final status = _qrStatus;
    if (!mounted || code == null || _qrLoading || _qrPolling) return;
    if (status == BiliQrStatus.expired || status == BiliQrStatus.success) {
      _stopQrTimer();
      return;
    }
    final generation = _qrGeneration;
    _qrPolling = true;
    try {
      final result = await widget.auth.pollQrCode(code.qrcodeKey);
      if (!mounted || generation != _qrGeneration) return;
      switch (result.status) {
        case BiliQrStatus.waiting:
          if (_qrStatus != BiliQrStatus.waiting) {
            setState(() => _qrStatus = BiliQrStatus.waiting);
          }
        case BiliQrStatus.scanned:
          if (_qrStatus != BiliQrStatus.scanned) {
            setState(() => _qrStatus = BiliQrStatus.scanned);
          }
        case BiliQrStatus.expired:
          _stopQrTimer();
          setState(() {
            _qrStatus = BiliQrStatus.expired;
            _qrError = null;
          });
        case BiliQrStatus.success:
          _stopQrTimer();
          setState(() {
            _qrStatus = BiliQrStatus.success;
            _qrError = null;
          });
          _closeTimer?.cancel();
          _closeTimer = Timer(const Duration(milliseconds: 600), () {
            if (mounted) Navigator.of(context).maybePop(true);
          });
      }
    } on BiliException catch (error) {
      if (!mounted || generation != _qrGeneration) return;
      _stopQrTimer();
      setState(() => _qrError = biliErrorMessage(context.l10n, error));
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted || generation != _qrGeneration) return;
      _stopQrTimer();
      setState(() => _qrError = biliErrorMessage(context.l10n, error));
    } finally {
      _qrPolling = false;
    }
  }

  void _setMethod(BiliLoginMethod method) {
    if (method == _method || _cookieBusy) return;
    setState(() => _method = method);
    if (method == BiliLoginMethod.qr) {
      if (_qrCode == null) {
        _startQr();
      } else if (_qrStatus == BiliQrStatus.waiting ||
          _qrStatus == BiliQrStatus.scanned) {
        _startQrTimer();
      }
    } else {
      _stopQrTimer();
    }
  }

  Future<void> _openWebLogin() async {
    _stopQrTimer();
    final result = await Navigator.of(context).push<bool>(
      AppRoutes.biliWebLogin(widget.auth),
    );
    if (result == true && mounted) {
      Navigator.of(context).maybePop(true);
    }
  }

  Future<void> _pasteCookie() async {
    if (_cookieBusy) return;
    String text = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text?.trim() ?? '';
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
    }
    if (!mounted) return;
    if (text.isEmpty) {
      setState(() => _cookieError = context.l10n.biliClipboardEmpty);
      return;
    }
    _cookieController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _cookieError = null);
  }

  Future<void> _submitCookie() async {
    if (_cookieBusy) return;
    final l10n = context.l10n;
    final text = _cookieController.text.trim();
    if (text.isEmpty) {
      setState(() => _cookieError = l10n.biliCookieEmpty);
      return;
    }
    setState(() {
      _cookieBusy = true;
      _cookieError = null;
    });
    try {
      await widget.auth.loginWithCookie(text);
      if (!mounted) return;
      setState(() => _cookieBusy = false);
      Navigator.of(context).maybePop(true);
    } on BiliException catch (error) {
      if (!mounted) return;
      setState(() {
        _cookieBusy = false;
        _cookieError = biliErrorMessage(context.l10n, error);
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      setState(() {
        _cookieBusy = false;
        _cookieError = biliErrorMessage(context.l10n, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottom),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const TonalIcon(icon: Icons.account_circle_rounded),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.biliLoginTitle,
                              style: textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l10n.biliLoginSubtitle,
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.commonClose,
                        onPressed: _cookieBusy
                            ? null
                            : () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<BiliLoginMethod>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: BiliLoginMethod.qr,
                        icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                        label: Text(l10n.biliLoginMethodQr),
                      ),
                      ButtonSegment(
                        value: BiliLoginMethod.cookie,
                        icon: const Icon(Icons.cookie_outlined, size: 18),
                        label: Text(l10n.biliLoginMethodCookie),
                      ),
                      ButtonSegment(
                        value: BiliLoginMethod.web,
                        icon: const Icon(Icons.password_rounded, size: 18),
                        label: Text(l10n.biliLoginMethodWeb),
                      ),
                    ],
                    selected: {_method},
                    onSelectionChanged: _cookieBusy
                        ? null
                        : (values) {
                            if (values.isNotEmpty) _setMethod(values.first);
                          },
                  ),
                  const SizedBox(height: 16),
                  AnimatedContentSwitch(
                    child: switch (_method) {
                      BiliLoginMethod.qr => KeyedSubtree(
                        key: const ValueKey('bili_login_qr'),
                        child: _buildQrSection(l10n, scheme, textTheme),
                      ),
                      BiliLoginMethod.cookie => KeyedSubtree(
                        key: const ValueKey('bili_login_cookie'),
                        child: _buildCookieSection(l10n, scheme, textTheme),
                      ),
                      BiliLoginMethod.web => KeyedSubtree(
                        key: const ValueKey('bili_login_web'),
                        child: _buildWebSection(l10n, scheme, textTheme),
                      ),
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQrSection(
    AppLocalizations l10n,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final code = _qrCode;
    final status = _qrStatus;
    if (_qrLoading) {
      return SizedBox(
        height: 220,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              l10n.biliQrLoading,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    if (_qrError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 160,
            child: Center(
              child: Icon(
                Icons.error_outline_rounded,
                size: 48,
                color: scheme.error,
              ),
            ),
          ),
          BiliNotice(message: _qrError!),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: _startQr,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l10n.biliQrRefresh),
          ),
        ],
      );
    }
    if (code == null) {
      return SizedBox(
        height: 220,
        child: Center(
          child: Icon(Icons.qr_code_2_rounded, size: 56, color: scheme.outline),
        ),
      );
    }
    if (status == BiliQrStatus.expired) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 220,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.qr_code_2_rounded, size: 52, color: scheme.outline),
                const SizedBox(height: 10),
                Text(l10n.biliQrExpired, style: textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  l10n.biliQrExpiredHint,
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.tonalIcon(
            onPressed: _startQr,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l10n.biliQrRefresh),
          ),
        ],
      );
    }
    if (status == BiliQrStatus.success) {
      return Container(
        height: 220,
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.check_circle_rounded,
              size: 56,
              color: scheme.onPrimaryContainer,
            ),
            const SizedBox(height: 10),
            Text(
              l10n.biliQrSuccess,
              style: textTheme.titleMedium?.copyWith(
                color: scheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      );
    }

    final scanned = status == BiliQrStatus.scanned;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
            child: QrImageView(
              data: code.url,
              version: QrVersions.auto,
              size: 196,
              gapless: true,
              backgroundColor: Colors.white,
              eyeStyle: const QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: Color(0xFF101010),
              ),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: Color(0xFF101010),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (scanned)
              Icon(
                Icons.check_circle_outline_rounded,
                size: 18,
                color: scheme.primary,
              )
            else
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                scanned ? l10n.biliQrScanned : l10n.biliQrWaiting,
                style: textTheme.bodyMedium?.copyWith(
                  color: scanned ? scheme.primary : scheme.onSurfaceVariant,
                  fontWeight: scanned ? FontWeight.w600 : null,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          l10n.biliQrHint,
          textAlign: TextAlign.center,
          style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton.icon(
            onPressed: _startQr,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(l10n.biliQrRefresh),
          ),
        ),
      ],
    );
  }

  Widget _buildCookieSection(
    AppLocalizations l10n,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.biliCookieHint,
          style: textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _cookieController,
          enabled: !_cookieBusy,
          minLines: 4,
          maxLines: 6,
          style: textTheme.bodySmall,
          onChanged: (_) {
            if (_cookieError != null) setState(() => _cookieError = null);
          },
          decoration: InputDecoration(
            labelText: l10n.biliCookieLabel,
            hintText: 'SESSDATA=...; bili_jct=...',
            border: const OutlineInputBorder(),
            alignLabelWithHint: true,
          ),
        ),
        if (_cookieError != null) ...[
          const SizedBox(height: 10),
          BiliNotice(message: _cookieError!),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _cookieBusy ? null : _pasteCookie,
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: Text(l10n.biliCookiePaste),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _cookieBusy ? null : _submitCookie,
                icon: _cookieBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.login_rounded, size: 18),
                label: Text(
                  _cookieBusy ? l10n.biliCookieBusy : l10n.biliCookieSubmit,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildWebSection(
    AppLocalizations l10n,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.biliWebLoginHint,
          style: textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _openWebLogin,
          icon: const Icon(Icons.open_in_browser_rounded, size: 18),
          label: Text(l10n.biliWebLoginSubmit),
        ),
      ],
    );
  }
}
