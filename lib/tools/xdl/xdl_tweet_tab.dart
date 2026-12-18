import 'package:flutter/material.dart';

import '../../core/error_log.dart';
import '../../core/formatters.dart';
import '../../core/xdl/xdl_client.dart';
import '../../core/xdl/xdl_download.dart';
import '../../core/xdl/xdl_models.dart';
import '../../core/xdl/xdl_url.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';
import 'xdl_widgets.dart';

class XdlTweetTab extends StatefulWidget {
  const XdlTweetTab({
    super.key,
    required this.client,
    required this.downloader,
  });

  final XdlClient client;
  final XdlDownloader downloader;

  @override
  State<XdlTweetTab> createState() => _XdlTweetTabState();
}

class _XdlTweetTabState extends State<XdlTweetTab> {
  final TextEditingController _input = TextEditingController();

  XdlTweet? _tweet;
  String? _error;
  bool _parsing = false;
  bool _downloadingAll = false;
  final Set<int> _busy = {};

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

  Future<void> _parse() async {
    final l10n = AppL10n.current;
    final reference = parseTweetLink(_input.text);
    if (reference == null) {
      setState(() {
        _tweet = null;
        _parsing = false;
        _error = l10n.xdlInvalidLink;
      });
      return;
    }
    setState(() {
      _parsing = true;
      _error = null;
    });
    try {
      final tweet = await widget.client.fetchTweet(reference.id);
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _tweet = tweet;
        _error = tweet.hasMedia ? null : l10n.xdlNoMedia;
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _tweet = null;
        _error = xdlErrorMessage(l10n, error);
      });
    }
  }

  Future<bool> _downloadOne(XdlTweet tweet, XdlMedia media) async {
    if (!mounted) return false;
    setState(() => _busy.add(media.index));
    final l10n = AppL10n.current;
    try {
      await widget.downloader.download(tweet, media);
      return true;
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (mounted) {
        _showMessage(l10n.xdlDownloadFailed(xdlErrorMessage(l10n, error)));
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy.remove(media.index));
    }
  }

  Future<void> _downloadAll() async {
    final tweet = _tweet;
    if (tweet == null || tweet.media.isEmpty || _downloadingAll) return;
    setState(() => _downloadingAll = true);
    var succeeded = 0;
    var failed = 0;
    for (final media in tweet.media) {
      if (!mounted) break;
      final ok = await _downloadOne(tweet, media);
      if (ok) {
        succeeded++;
      } else {
        failed++;
      }
    }
    if (!mounted) return;
    setState(() => _downloadingAll = false);
    // 全部成功时列表里已有下载完成标记，只在存在失败时提示数量。
    if (failed > 0) {
      _showMessage(AppL10n.current.xdlArchiveDone(succeeded, 0, failed));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final tweet = _tweet;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _input,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _parse(),
                  decoration: InputDecoration(
                    labelText: l10n.xdlTweetHint,
                    prefixIcon: const Icon(Icons.link_rounded),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _parsing ? null : _parse,
                  icon: _parsing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.search_rounded),
                  label: Text(_parsing ? l10n.xdlParsing : l10n.xdlParse),
                ),
                const SizedBox(height: 10),
                Text(
                  l10n.xdlSavePathHint,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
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
          if (tweet != null) ...[
            const SizedBox(height: 16),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _Avatar(client: widget.client, tweet: tweet),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tweet.authorName.isEmpty
                                  ? '@${tweet.screenName}'
                                  : tweet.authorName,
                              style: textTheme.titleSmall,
                            ),
                            Text(
                              '@${tweet.screenName}',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (tweet.createdAt != null)
                        Text(
                          formatDateTime(
                            tweet.createdAt!.toLocal(),
                            withSeconds: false,
                          ),
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  if (tweet.text.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    SelectableText(tweet.text, style: textTheme.bodyMedium),
                  ],
                  if (tweet.media.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      l10n.xdlMediaCount(tweet.media.length),
                      style: textTheme.labelLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final media in tweet.media)
                          SizedBox(
                            width: 140,
                            height: 140,
                            child: XdlMediaTile(
                              key: ValueKey('${tweet.id}_${media.index}'),
                              client: widget.client,
                              media: media,
                              busy: _busy.contains(media.index),
                              onTap: () => _preview(tweet, media),
                              onDownload: () => _downloadOne(tweet, media),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      onPressed: _downloadingAll ? null : _downloadAll,
                      icon: _downloadingAll
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.download_rounded),
                      label: Text(l10n.xdlDownloadAll),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _preview(XdlTweet tweet, XdlMedia media) async {
    final l10n = AppL10n.current;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(xdlMediaKindLabel(l10n, media.kind)),
          content: SizedBox(
            width: 420,
            child: AspectRatio(
              aspectRatio: media.width != null && media.height != null
                  ? media.width! / media.height!
                  : 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: XdlRemoteImage(
                  client: widget.client,
                  url: thumbnailUrl(media.previewUrl),
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.xdlCancel),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _downloadOne(tweet, media);
              },
              icon: const Icon(Icons.download_rounded),
              label: Text(l10n.xdlDownload),
            ),
          ],
        );
      },
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.client, required this.tweet});

  final XdlClient client;
  final XdlTweet tweet;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final source = tweet.authorName.isNotEmpty
        ? tweet.authorName
        : tweet.screenName;
    final initial = source.isEmpty ? '?' : source.substring(0, 1).toUpperCase();
    final fallback = CircleAvatar(
      radius: 20,
      backgroundColor: scheme.primaryContainer,
      child: Text(initial, style: TextStyle(color: scheme.onPrimaryContainer)),
    );
    final url = tweet.avatarUrl;
    if (url == null || url.isEmpty) return fallback;
    return ClipOval(
      child: SizedBox(
        width: 40,
        height: 40,
        child: XdlRemoteImage(client: client, url: thumbnailUrl(url)),
      ),
    );
  }
}
