// B 站视频解析与下载入口页面。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/bili/bili_auth.dart';
import '../../core/bili/bili_client.dart';
import '../../core/bili/bili_download_models.dart';
import '../../core/bili/bili_exceptions.dart';
import '../../core/bili/bili_merge.dart';
import '../../core/bili/bili_models.dart' as bili;
import '../../core/bili/bili_playurl.dart';
import '../../core/bili/bili_url.dart';
import '../../core/bili/bili_video_service.dart';
import '../../core/download_center_runners.dart';
import '../../core/error_log.dart';
import '../../l10n/l10n.dart';
import '../../navigation/app_routes.dart';
import '../../widgets/ui_kit.dart';
import 'bili_cards.dart';
import 'bili_login_sheet.dart';
import 'bili_widgets.dart';

class BiliPage extends StatefulWidget {
  const BiliPage({super.key, this.client, this.auth});

  /// 测试可注入客户端；注入 [auth] 时忽略此项。
  final BiliClient? client;

  /// 测试可注入登录服务；注入时页面不负责释放其底层客户端。
  final BiliAuthService? auth;

  @override
  State<BiliPage> createState() => _BiliPageState();
}

class _BiliPageState extends State<BiliPage> {
  final TextEditingController _linkController = TextEditingController();

  BiliClient? _client;
  BiliAuthService? _auth;
  BiliVideoService? _videoService;
  BiliPlayUrlService? _playUrlService;
  bool _ownsClient = false;
  bool _ownsAuth = false;

  bool _initializing = true;
  String? _initError;
  bool _restoring = false;
  bool _loggingOut = false;
  String? _accountError;

  bool _parsing = false;
  String? _parseError;
  bili.BiliVideoInfo? _video;
  bili.BiliPage? _selectedPage;
  bool _playLoading = false;
  String? _playError;
  bili.BiliPlayInfo? _playInfo;
  bili.BiliStreamSelection? _selection;
  int? _selectedQn;
  bili.BiliCodec? _selectedCodec;
  int? _selectedAudioId;
  bool _selectionBusy = false;
  String? _selectionError;
  int _parseVersion = 0;
  int _playVersion = 0;
  int _selectionVersion = 0;

  String? _downloadError;
  String? _downloadNotice;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _linkController.dispose();
    final auth = _auth;
    if (auth != null) auth.removeListener(_onAuthChanged);
    if (_ownsAuth) auth?.dispose();
    if (_ownsClient) _client?.close();
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _init() async {
    if (_auth != null && _client != null) return;
    BiliClient? createdClient;
    BiliAuthService? createdAuth;
    try {
      final injectedAuth = widget.auth;
      final BiliClient client;
      final BiliAuthService auth;
      var ownsClient = false;
      var ownsAuth = false;
      if (injectedAuth != null) {
        auth = injectedAuth;
        client = injectedAuth.client;
      } else {
        final injectedClient = widget.client;
        if (injectedClient != null) {
          client = injectedClient;
          ownsClient = true;
        } else {
          client = await BiliClient.create();
          ownsClient = true;
          createdClient = client;
        }
        auth = BiliAuthService(client: client);
        ownsAuth = true;
        createdAuth = auth;
      }
      if (!mounted) {
        if (ownsAuth) auth.dispose();
        if (ownsClient) client.close();
        return;
      }
      auth.addListener(_onAuthChanged);
      setState(() {
        _client = client;
        _auth = auth;
        _videoService = BiliVideoService(client);
        _playUrlService = BiliPlayUrlService(client);
        _ownsClient = ownsClient;
        _ownsAuth = ownsAuth;
        _initializing = false;
        _initError = null;
        _restoring = true;
      });
      createdAuth = null;
      createdClient = null;
      await _restoreSession(auth);
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      createdAuth?.dispose();
      createdClient?.close();
      if (!mounted) return;
      final l10n = AppL10n.current;
      setState(() {
        _initializing = false;
        _restoring = false;
        _initError = l10n.biliInitFailed(biliErrorMessage(l10n, error));
      });
    }
  }

  Future<void> _restoreSession(BiliAuthService auth) async {
    try {
      await auth.restoreSession();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
    } finally {
      if (mounted && identical(_auth, auth)) {
        setState(() => _restoring = false);
      }
    }
  }

  Future<void> _pasteLink() async {
    if (_parsing) return;
    String text = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text?.trim() ?? '';
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
    }
    if (!mounted) return;
    if (text.isEmpty) {
      setState(() => _parseError = context.l10n.biliClipboardEmpty);
      return;
    }
    _linkController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _parseError = null);
  }

  void _clearInput() {
    if (_parsing) return;
    _linkController.clear();
    setState(() => _parseError = null);
  }

  Future<void> _openLogin() async {
    final auth = _auth;
    if (auth == null || _restoring || _loggingOut || _parsing) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => BiliLoginSheet(auth: auth),
    );
  }

  Future<void> _logout() async {
    final auth = _auth;
    if (auth == null || _loggingOut || _parsing) return;
    final l10n = context.l10n;
    setState(() {
      _loggingOut = true;
      _accountError = null;
    });
    try {
      await auth.logout();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (mounted) {
        setState(() => _accountError = l10n.biliLogoutFailed('$error'));
      }
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  Future<void> _parse() async {
    final l10n = context.l10n;
    final input = _linkController.text.trim();
    if (input.isEmpty) {
      setState(() => _parseError = l10n.biliNeedInput);
      return;
    }
    if (_parsing || _playLoading) return;
    final client = _client;
    final auth = _auth;
    final videoService = _videoService;
    if (client == null || auth == null || videoService == null) return;

    final parseVersion = ++_parseVersion;
    _playVersion++;
    _selectionVersion++;
    setState(() {
      _parsing = true;
      _parseError = null;
      _playError = null;
      _selectionError = null;
      _selectionBusy = false;
      _selection = null;
      _playInfo = null;
      _selectedQn = null;
      _selectedCodec = null;
      _selectedAudioId = null;
      _video = null;
      _selectedPage = null;
      _playLoading = false;
      _downloadError = null;
      _downloadNotice = null;
    });
    try {
      var ref = parseBiliVideoRef(input);
      if (ref.isShort) {
        ref = await resolveShortLink(client, ref.shortUri!);
      }
      if (!mounted || parseVersion != _parseVersion) return;
      final video = await videoService.fetchVideo(
        ref,
        credential: auth.credential,
      );
      if (!mounted || parseVersion != _parseVersion) return;
      final preferred = ref.page == null ? null : video.pageAt(ref.page!);
      final page = preferred ?? video.firstPage;
      if (page == null) {
        throw BiliException(BiliErrorType.invalidResponse);
      }
      setState(() {
        _video = video;
        _selectedPage = page;
        _parsing = false;
      });
      await _loadPlayInfo(page);
    } on BiliException catch (error) {
      if (!mounted || parseVersion != _parseVersion) return;
      setState(() {
        _parsing = false;
        _playLoading = false;
        _parseError = biliErrorMessage(l10n, error);
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted || parseVersion != _parseVersion) return;
      setState(() {
        _parsing = false;
        _playLoading = false;
        _parseError = biliErrorMessage(l10n, error);
      });
    }
  }

  /// 使用所选分 P 的 cid 重新获取播放信息并重建默认选择。
  Future<void> _loadPlayInfo(bili.BiliPage page) async {
    final video = _video;
    final auth = _auth;
    final service = _playUrlService;
    if (video == null || auth == null || service == null) return;
    final l10n = context.l10n;
    final version = ++_playVersion;
    _selectionVersion++;
    setState(() {
      _selectedPage = page;
      _playLoading = true;
      _playError = null;
      _playInfo = null;
      _selection = null;
      _selectionError = null;
      _selectionBusy = false;
      _selectedQn = null;
      _selectedCodec = null;
      _selectedAudioId = null;
      _downloadError = null;
      _downloadNotice = null;
    });
    try {
      final info = await service.fetch(
        bvid: video.bvid.trim().isNotEmpty ? video.bvid : null,
        aid: video.aid > 0 ? video.aid : null,
        cid: page.cid,
        credential: auth.credential,
      );
      if (!mounted || version != _playVersion) return;
      final selectedVideo = info.selectedVideo;
      setState(() {
        _playInfo = info;
        _selectedQn =
            selectedVideo?.qn ??
            (info.availableQualities.isEmpty
                ? null
                : info.availableQualities.first.qn);
        _selectedCodec = selectedVideo?.codec;
        _selectedAudioId = info.selectedAudio?.id;
        _playLoading = false;
      });
      if (_selectedQn == null) {
        setState(() {
          _playError = l10n.biliStreamsEmpty;
          _playInfo = null;
        });
        return;
      }
      await _refreshSelection();
    } on BiliException catch (error) {
      if (!mounted || version != _playVersion) return;
      setState(() {
        _playLoading = false;
        _playInfo = null;
        _selection = null;
        _playError = biliErrorMessage(l10n, error);
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted || version != _playVersion) return;
      setState(() {
        _playLoading = false;
        _playInfo = null;
        _selection = null;
        _playError = biliErrorMessage(l10n, error);
      });
    }
  }

  /// 按当前选择调用 selectWithFallback 获取最终流；缺失时自动补取并记录回退。
  Future<bili.BiliStreamSelection?> _refreshSelection() async {
    final video = _video;
    final page = _selectedPage;
    final info = _playInfo;
    final auth = _auth;
    final service = _playUrlService;
    if (video == null ||
        page == null ||
        info == null ||
        auth == null ||
        service == null) {
      return null;
    }
    final l10n = context.l10n;
    final version = ++_selectionVersion;
    final requestedQn = _selectedQn;
    final requestedCodec = _selectedCodec;
    final requestedAudioId = _selectedAudioId;
    setState(() {
      _selectionBusy = true;
      _selectionError = null;
    });
    try {
      final selection = await service.selectWithFallback(
        info,
        bvid: video.bvid.trim().isNotEmpty ? video.bvid : null,
        aid: video.aid > 0 ? video.aid : null,
        cid: page.cid,
        credential: auth.credential,
        qn: requestedQn,
        codec: requestedCodec,
        audioId: requestedAudioId,
      );
      if (!mounted || version != _selectionVersion) return null;
      setState(() {
        _selection = selection;
        _selectedQn = selection.video.qn;
        _selectedCodec = selection.codec;
        _selectedAudioId = selection.audio.id;
        _selectionBusy = false;
      });
      return selection;
    } on BiliException catch (error) {
      if (!mounted || version != _selectionVersion) return null;
      setState(() {
        _selectionBusy = false;
        _selection = null;
        _selectionError = biliErrorMessage(l10n, error);
      });
      return null;
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted || version != _selectionVersion) return null;
      setState(() {
        _selectionBusy = false;
        _selection = null;
        _selectionError = biliErrorMessage(l10n, error);
      });
      return null;
    }
  }

  Future<void> _onPageSelected(bili.BiliPage page) async {
    if (_parsing || _playLoading) return;
    if (page.cid == _selectedPage?.cid) return;
    await _loadPlayInfo(page);
  }

  Future<void> _onQualityChanged(int qn) async {
    if (_parsing || _playLoading || _selectionBusy) return;
    if (qn == _selectedQn && _selection != null) return;
    final info = _playInfo;
    var nextCodec = _selectedCodec;
    if (info != null) {
      final codecs = biliCodecOptions(info, qn, selection: _selection);
      if (nextCodec != null &&
          codecs.isNotEmpty &&
          !codecs.contains(nextCodec)) {
        nextCodec = null;
      }
    }
    setState(() {
      _selectedQn = qn;
      _selectedCodec = nextCodec;
    });
    await _refreshSelection();
  }

  Future<void> _onCodecChanged(bili.BiliCodec codec) async {
    if (_parsing || _playLoading || _selectionBusy) return;
    if (codec == _selectedCodec && _selection != null) return;
    setState(() => _selectedCodec = codec);
    await _refreshSelection();
  }

  Future<void> _onAudioChanged(int audioId) async {
    if (_parsing || _playLoading || _selectionBusy) return;
    if (audioId == _selectedAudioId && _selection != null) return;
    setState(() => _selectedAudioId = audioId);
    await _refreshSelection();
  }

  Future<void> _download() async {
    final video = _video;
    final page = _selectedPage;
    final auth = _auth;
    if (video == null || page == null || auth == null) {
      return;
    }
    if (_parsing || _playLoading || _selectionBusy || _playInfo == null) {
      return;
    }
    final l10n = context.l10n;
    // 下载前预检 FFmpeg，桌面端缺失时直接提示，避免下载完音视频流后才失败。
    if (!await isBiliFfmpegAvailable()) {
      if (!mounted) return;
      setState(() => _downloadError = l10n.biliFfmpegMissing);
      return;
    }
    // 点击下载时按当前选择重新确认流，获取最新的回退信息。
    final selection = await _refreshSelection();
    if (!mounted || selection == null) return;
    final fileName = buildBiliFileName(
      title: video.title,
      partTitle: page.part,
      multiPage: video.pages.length > 1,
    );
    enqueueBiliDownload(
      video: video,
      page: page,
      selection: selection,
      credential: auth.isLoggedIn ? auth.credential : null,
      fileName: fileName,
    );
    setState(() {
      _downloadError = null;
      _downloadNotice = l10n.downloadsAdded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ToolPage(
      title: l10n.biliTitle,
      subtitle: l10n.biliPageSubtitle,
      child: _buildBody(l10n),
    );
  }

  Widget _buildBody(AppLocalizations l10n) {
    if (_initializing) return const Center(child: CircularProgressIndicator());
    if (_initError != null) return _buildInitError(l10n);
    final client = _client;
    final auth = _auth;
    if (client == null || auth == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final video = _video;
    final page = _selectedPage;

    final inputCard = _buildInputCard(l10n, scheme, textTheme);
    final accountCard = BiliAccountCard(
      client: client,
      credential: auth.credential,
      user: auth.currentUser,
      loggedIn: auth.isLoggedIn,
      restoring: _restoring,
      loggingOut: _loggingOut,
      busy: _restoring || _loggingOut || _parsing,
      onLogin: _openLogin,
      onLogout: _logout,
      error: _accountError,
    );
    final resultWidgets = <Widget>[
      if (video != null && page != null)
        BiliVideoCard(
          client: client,
          credential: auth.credential,
          video: video,
          selectedPage: page,
          durationSeconds: page.duration,
          pagesEnabled: !_parsing && !_playLoading,
          onPageSelected: _onPageSelected,
        )
      else
        _buildEmptyResult(l10n, scheme, textTheme),
      if (video != null) ...[
        const SizedBox(height: 12),
        BiliOptionsCard(
          playInfo: _playInfo,
          selection: _selection,
          selectedQn: _selectedQn,
          selectedCodec: _selectedCodec,
          selectedAudioId: _selectedAudioId,
          loading: _playLoading,
          switching: _selectionBusy,
          enabled: !_parsing && !_playLoading && !_selectionBusy,
          error: _playError ?? _selectionError,
          loggedIn: auth.isLoggedIn,
          downloading: false,
          onQualityChanged: _onQualityChanged,
          onCodecChanged: _onCodecChanged,
          onAudioChanged: _onAudioChanged,
          onDownload: _download,
        ),
      ],
      if (_downloadError != null) ...[
        const SizedBox(height: 12),
        BiliNotice(message: _downloadError!),
      ],
      if (_downloadNotice != null) ...[
        const SizedBox(height: 12),
        BiliNotice(
          message: _downloadNotice!,
          isError: false,
          icon: Icons.download_done_rounded,
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => Navigator.of(context).push(AppRoutes.downloads()),
            icon: const Icon(Icons.folder_open_rounded, size: 18),
            label: Text(l10n.downloadsViewAll),
          ),
        ),
      ],
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final body = wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        inputCard,
                        const SizedBox(height: 12),
                        accountCard,
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    flex: 6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: resultWidgets,
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  inputCard,
                  const SizedBox(height: 12),
                  accountCard,
                  const SizedBox(height: 12),
                  ...resultWidgets,
                ],
              );
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 1080 : 760),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              child: body,
            ),
          ),
        );
      },
    );
  }

  Widget _buildInputCard(
    AppLocalizations l10n,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final busy = _parsing || _playLoading;
    final hasText = _linkController.text.trim().isNotEmpty;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _linkController,
            enabled: !busy,
            textInputAction: TextInputAction.go,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _parse(),
            decoration: InputDecoration(
              labelText: l10n.biliLinkHint,
              prefixIcon: const Icon(Icons.link_rounded),
              border: const OutlineInputBorder(),
              suffixIcon: hasText
                  ? IconButton(
                      tooltip: l10n.commonClear,
                      onPressed: busy ? null : _clearInput,
                      icon: const Icon(Icons.clear_rounded),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: busy ? null : _pasteLink,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: Text(l10n.biliPaste),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: busy ? null : _parse,
                  icon: _parsing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.search_rounded),
                  label: Text(_parsing ? l10n.biliParsing : l10n.biliParse),
                ),
              ),
            ],
          ),
          if (_parseError != null) ...[
            const SizedBox(height: 10),
            BiliNotice(message: _parseError!),
          ],
          const SizedBox(height: 10),
          Text(
            l10n.biliSavePathHint,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyResult(
    AppLocalizations l10n,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: Column(
        children: [
          TonalIcon(
            icon: Icons.video_library_rounded,
            size: 48,
            background: scheme.surfaceContainerHighest,
            foreground: scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            l10n.biliResultEmpty,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInitError(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 40, color: scheme.error),
            const SizedBox(height: 12),
            Text(
              _initError!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: () {
                setState(() {
                  _initializing = true;
                  _initError = null;
                });
                _init();
              },
              icon: const Icon(Icons.refresh_rounded),
              label: Text(l10n.commonRetry),
            ),
          ],
        ),
      ),
    );
  }
}
