import 'package:flutter/material.dart';

import '../../core/xdl/xdl_archive.dart';
import '../../core/xdl/xdl_client.dart';
import '../../core/xdl/xdl_download.dart';
import '../../core/xdl/xdl_models.dart';
import '../../core/xdl/xdl_store.dart';
import '../../core/xdl/xdl_url.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';
import 'xdl_widgets.dart';

class XdlUserTab extends StatefulWidget {
  const XdlUserTab({
    super.key,
    required this.client,
    required this.downloader,
    required this.credentials,
    required this.onConfigureAccount,
  });

  final XdlClient client;
  final XdlDownloader downloader;
  final XdlCredentials? credentials;
  final Future<void> Function() onConfigureAccount;

  @override
  State<XdlUserTab> createState() => _XdlUserTabState();
}

class _XdlUserTabState extends State<XdlUserTab> {
  final TextEditingController _input = TextEditingController();

  int _maxPages = 20;
  bool _ignoreHistory = false;
  bool _running = false;
  bool _clearing = false;
  bool _cancelRequested = false;
  String? _archivedInput;
  String? _archivedScreenName;
  XdlArchiveProgress _progress = const XdlArchiveProgress();
  XdlArchiveResult? _result;
  String? _error;

  bool get _credentialsReady =>
      widget.credentials != null && widget.credentials!.isConfigured;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
      );
  }

  Future<void> _start() async {
    if (_running) return;
    final l10n = AppL10n.current;
    final credentials = widget.credentials;
    if (credentials == null || !credentials.isConfigured) {
      _showMessage(l10n.xdlNeedLogin);
      return;
    }
    final input = parseUserInput(_input.text);
    if (input == null) {
      setState(() => _error = l10n.xdlInvalidUser);
      return;
    }

    setState(() {
      _running = true;
      _cancelRequested = false;
      _error = null;
      _result = null;
      _progress = const XdlArchiveProgress();
    });

    final archiver = XdlArchiver(
      client: widget.client,
      downloader: widget.downloader,
    );
    try {
      final result = await archiver.run(
        input: input,
        credentials: credentials,
        maxPages: _maxPages,
        ignoreHistory: _ignoreHistory,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
        isCancelled: () => _cancelRequested,
      );
      if (!mounted) return;
      setState(() {
        _running = false;
        _result = result;
        _archivedInput = input;
        _archivedScreenName = result.user.screenName;
      });
      _showMessage(
        result.cancelled
            ? l10n.xdlArchiveCancelled
            : l10n.xdlArchiveDone(
                result.downloaded,
                result.skipped,
                result.failed,
              ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = xdlErrorMessage(l10n, error);
      });
    }
  }

  Future<void> _clearProgress() async {
    if (_clearing) return;
    final l10n = AppL10n.current;
    final input = parseUserInput(_input.text);
    if (input == null) {
      setState(() => _error = l10n.xdlInvalidUser);
      return;
    }
    final isNumeric = RegExp(r'^\d+$').hasMatch(input);
    final remembered = isNumeric &&
        _archivedInput == input &&
        _archivedScreenName != null;
    final credentials = widget.credentials;
    if (isNumeric && !remembered &&
        (credentials == null || !credentials.isConfigured)) {
      _showMessage(l10n.xdlNeedLogin);
      return;
    }

    setState(() => _clearing = true);
    try {
      var screenName = input;
      if (isNumeric) {
        if (remembered) {
          screenName = _archivedScreenName!;
        } else {
          final user = await widget.client.fetchUser(
            input,
            credentials: credentials!,
          );
          screenName = user.screenName;
        }
      }
      final cleared = await XdlArchiveStore.clear(screenName);
      if (!mounted) return;
      if (cleared) setState(() => _result = null);
      _showMessage(
        cleared ? l10n.xdlProgressCleared : l10n.xdlProgressNotFound,
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage(xdlErrorMessage(l10n, error));
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final result = _result;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_credentialsReady) ...[
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.key_rounded, color: scheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l10n.xdlNeedLogin,
                          style: textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.xdlAccountDesc,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: widget.onConfigureAccount,
                    icon: const Icon(Icons.settings_rounded),
                    label: Text(l10n.xdlAccountTitle),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _input,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _start(),
                  decoration: InputDecoration(
                    labelText: l10n.xdlUserHint,
                    prefixIcon: const Icon(Icons.alternate_email_rounded),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: _maxPages,
                  decoration: InputDecoration(
                    labelText: l10n.xdlMaxPages,
                    border: const OutlineInputBorder(),
                  ),
                  items: const [5, 10, 20, 50]
                      .map(
                        (value) => DropdownMenuItem<int>(
                          value: value,
                          child: Text('$value'),
                        ),
                      )
                      .toList(),
                  onChanged: _running
                      ? null
                      : (value) {
                          if (value != null) {
                            setState(() => _maxPages = value);
                          }
                        },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _ignoreHistory,
                  onChanged: _running
                      ? null
                      : (value) => setState(() => _ignoreHistory = value),
                  title: Text(l10n.xdlIgnoreHistory),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _running ? null : _start,
                        icon: const Icon(Icons.download_rounded),
                        label: Text(l10n.xdlStartArchive),
                      ),
                    ),
                    if (_running) ...[
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: () => setState(() => _cancelRequested = true),
                        child: Text(l10n.xdlCancel),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _running || _clearing ? null : _clearProgress,
                    child: Text(l10n.xdlClearProgress),
                  ),
                ),
                Text(
                  _credentialsReady
                      ? l10n.xdlAccountReady
                      : l10n.xdlAccountTitle,
                  style: textTheme.bodySmall?.copyWith(
                    color: _credentialsReady
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: textTheme.bodyMedium?.copyWith(color: scheme.error),
            ),
          ],
          if (_running || result != null) ...[
            const SizedBox(height: 16),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_running) ...[
                    const LinearProgressIndicator(minHeight: 3),
                    const SizedBox(height: 12),
                    Text(
                      l10n.xdlArchiveProgress(
                        _progress.scanned,
                        _progress.downloaded,
                        _progress.skipped,
                        _progress.failed,
                      ),
                      style: textTheme.bodyMedium,
                    ),
                    if (_progress.currentTweet != null)
                      Text(
                        '#${_progress.currentTweet}',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                  if (result != null) ...[
                    Text(
                      result.cancelled
                          ? l10n.xdlArchiveCancelled
                          : l10n.xdlArchiveDone(
                              result.downloaded,
                              result.skipped,
                              result.failed,
                            ),
                      style: textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.xdlArchiveProgress(
                        result.scanned,
                        result.downloaded,
                        result.skipped,
                        result.failed,
                      ),
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (result.failures.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(l10n.xdlFailuresTitle, style: textTheme.labelLarge),
                      const SizedBox(height: 6),
                      for (final failure in result.failures.take(15))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '#${failure.tweetId} · ${failure.mediaIndex} · '
                            '${failure.kind == null ? failure.message : xdlErrorMessage(l10n, XdlException(failure.kind!))}',
                            style: textTheme.bodySmall,
                          ),
                        ),
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        onPressed: _running ? null : _start,
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(l10n.xdlRetryFailures),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            l10n.xdlSavePathHint,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
