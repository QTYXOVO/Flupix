import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/xdl/xdl_client.dart';
import '../../core/xdl/xdl_download.dart';
import '../../core/xdl/xdl_models.dart';
import '../../l10n/l10n.dart';

/// 账号弹窗的返回值：null 表示清除，非空表示已保存的凭据。
class XdlAccountOutcome {
  const XdlAccountOutcome(this.credentials);

  final XdlCredentials? credentials;

  bool get cleared => credentials == null;
}

String xdlErrorMessage(AppLocalizations l10n, Object error) {
  if (error is! XdlException) return error.toString();
  return switch (error.kind) {
    XdlErrorKind.network => l10n.xdlErrorNetwork,
    XdlErrorKind.unauthorized => l10n.xdlErrorUnauthorized,
    XdlErrorKind.forbidden => l10n.xdlErrorForbidden,
    XdlErrorKind.rateLimited => l10n.xdlErrorRateLimited,
    XdlErrorKind.notFound => l10n.xdlErrorNotFound,
    XdlErrorKind.endpointChanged => l10n.xdlErrorEndpointChanged,
    XdlErrorKind.invalidResponse => l10n.xdlErrorInvalidResponse,
  };
}

String xdlMediaKindLabel(AppLocalizations l10n, XdlMediaKind kind) {
  return switch (kind) {
    XdlMediaKind.photo => l10n.xdlMediaPhoto,
    XdlMediaKind.video => l10n.xdlMediaVideo,
    XdlMediaKind.gif => l10n.xdlMediaGif,
  };
}

String _formatDuration(int milliseconds) {
  final totalSeconds = (milliseconds / 1000).round();
  final minutes = totalSeconds ~/ 60;
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

/// 通过统一的 XdlClient 读取图片，确保代理设置与下载一致。
class XdlRemoteImage extends StatefulWidget {
  const XdlRemoteImage({
    super.key,
    required this.client,
    required this.url,
    this.fit = BoxFit.cover,
  });

  final XdlClient client;
  final String url;
  final BoxFit fit;

  @override
  State<XdlRemoteImage> createState() => _XdlRemoteImageState();
}

class _XdlRemoteImageState extends State<XdlRemoteImage> {
  late Future<Uint8List> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.client.fetchBytes(widget.url);
  }

  @override
  void didUpdateWidget(XdlRemoteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.client != widget.client) {
      _future = widget.client.fetchBytes(widget.url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return Image.memory(
            snapshot.data!,
            fit: widget.fit,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _placeholder(scheme),
          );
        }
        if (snapshot.hasError) return _placeholder(scheme);
        return Container(
          color: scheme.surfaceContainerHighest,
          child: Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _placeholder(ColorScheme scheme) {
    return Container(
      color: scheme.surfaceContainerHighest,
      child: Icon(
        Icons.broken_image_outlined,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

class XdlMediaTile extends StatelessWidget {
  const XdlMediaTile({
    super.key,
    required this.client,
    required this.media,
    this.onTap,
    this.onDownload,
    this.busy = false,
  });

  final XdlClient client;
  final XdlMedia media;
  final VoidCallback? onTap;
  final VoidCallback? onDownload;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        fit: StackFit.expand,
        children: [
          XdlRemoteImage(
            client: client,
            url: thumbnailUrl(media.previewUrl),
          ),
          Positioned.fill(
            child: Material(
              color: Colors.transparent,
              child: InkWell(onTap: onTap),
            ),
          ),
          if (media.kind != XdlMediaKind.photo)
            Positioned(
              left: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      media.kind == XdlMediaKind.gif
                          ? Icons.gif_box_rounded
                          : Icons.play_arrow_rounded,
                      size: 15,
                      color: Colors.white,
                    ),
                    if (media.durationMs != null) ...[
                      const SizedBox(width: 3),
                      Text(
                        _formatDuration(media.durationMs!),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          Positioned(
            right: 6,
            bottom: 6,
            child: busy
                ? const SizedBox(
                    width: 32,
                    height: 32,
                    child: Padding(
                      padding: EdgeInsets.all(6),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton.filledTonal(
                    onPressed: onDownload,
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      fixedSize: const Size(34, 34),
                      padding: EdgeInsets.zero,
                    ),
                    icon: const Icon(Icons.download_rounded, size: 18),
                  ),
          ),
        ],
      ),
    );
  }
}
