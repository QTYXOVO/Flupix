import 'package:flutter/material.dart';

import '../../core/xdl/xdl_client.dart';
import '../../core/xdl/xdl_download.dart';
import '../../core/xdl/xdl_models.dart';
import '../../core/xdl/xdl_store.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';
import 'xdl_tweet_tab.dart';
import 'xdl_user_tab.dart';
import 'xdl_widgets.dart';

class XdlPage extends StatefulWidget {
  const XdlPage({super.key});

  @override
  State<XdlPage> createState() => _XdlPageState();
}

class _XdlPageState extends State<XdlPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  XdlClient? _client;
  XdlDownloader? _downloader;
  XdlCredentials? _credentials;
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _client?.close();
    super.dispose();
  }

  Future<void> _init() async {
    if (!_loading) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final proxy = await resolveXdlProxy();
      final credentials = await XdlCredentialStore.load();
      if (!mounted) return;
      final client = XdlClient(proxy: proxy);
      setState(() {
        _client = client;
        _downloader = XdlDownloader(client);
        _credentials = credentials;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = AppL10n.current.xdlInitFailed(error.toString());
      });
    }
  }

  Future<void> _openAccount() async {
    final outcome = await showModalBottomSheet<XdlAccountOutcome>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => XdlAccountSheet(initial: _credentials),
    );
    if (outcome == null || !mounted) return;
    setState(() => _credentials = outcome.credentials);
    final l10n = AppL10n.current;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            outcome.cleared ? l10n.xdlAccountCleared : l10n.xdlAccountSaved,
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final client = _client;
    final downloader = _downloader;

    final Widget content;
    if (_loading) {
      content = const Center(child: CircularProgressIndicator());
    } else if (_loadError != null) {
      content = _buildLoadError(l10n);
    } else if (client == null || downloader == null) {
      content = const Center(child: CircularProgressIndicator());
    } else {
      content = Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TabBar(
              controller: _tabs,
              tabs: [
                Tab(text: l10n.xdlTabTweet),
                Tab(text: l10n.xdlTabUser),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                XdlTweetTab(client: client, downloader: downloader),
                XdlUserTab(
                  client: client,
                  downloader: downloader,
                  credentials: _credentials,
                  onConfigureAccount: _openAccount,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ToolPage(
      title: l10n.xdlTitle,
      subtitle: l10n.xdlDesc,
      actions: [
        IconButton(
          tooltip: l10n.xdlAccountTitle,
          onPressed: _openAccount,
          icon: const Icon(Icons.key_rounded),
        ),
      ],
      child: content,
    );
  }

  Widget _buildLoadError(AppLocalizations l10n) {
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
              _loadError!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: _init,
              child: Text(l10n.commonRetry),
            ),
          ],
        ),
      ),
    );
  }
}

class XdlAccountSheet extends StatefulWidget {
  const XdlAccountSheet({super.key, this.initial});

  final XdlCredentials? initial;

  @override
  State<XdlAccountSheet> createState() => _XdlAccountSheetState();
}

class _XdlAccountSheetState extends State<XdlAccountSheet> {
  late final TextEditingController _authToken = TextEditingController(
    text: widget.initial?.authToken ?? '',
  );
  late final TextEditingController _ct0 = TextEditingController(
    text: widget.initial?.ct0 ?? '',
  );
  bool _reveal = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _authToken.dispose();
    _ct0.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final token = _authToken.text.trim();
    final ct0 = _ct0.text.trim();
    if (token.isEmpty || ct0.isEmpty) {
      setState(() => _error = AppL10n.current.xdlNeedLogin);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final credentials = XdlCredentials(authToken: token, ct0: ct0);
    try {
      await XdlCredentialStore.save(credentials);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = AppL10n.current.xdlAccountSaveFailed(error.toString());
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(XdlAccountOutcome(credentials));
  }

  Future<void> _clear() async {
    setState(() => _saving = true);
    await XdlCredentialStore.clear();
    if (!mounted) return;
    Navigator.of(context).pop(const XdlAccountOutcome(null));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final bottom = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.xdlAccountTitle, style: textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            l10n.xdlAccountDesc,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _authToken,
            obscureText: !_reveal,
            decoration: InputDecoration(
              labelText: l10n.xdlAuthToken,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _reveal = !_reveal),
                icon: Icon(
                  _reveal
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _ct0,
            obscureText: !_reveal,
            decoration: InputDecoration(
              labelText: l10n.xdlCt0,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            l10n.xdlAccountHowTo,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _saving ? null : _clear,
                  child: Text(l10n.xdlClearAccount),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(l10n.xdlSaveAccount),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
