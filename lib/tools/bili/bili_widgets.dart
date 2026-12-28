// B 站工具共用的类型映射、格式化与展示组件。

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/bili/bili_client.dart';
import '../../core/bili/bili_download_models.dart';
import '../../core/bili/bili_exceptions.dart';
import '../../core/bili/bili_models.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';

/// 将协议层异常映射为本地化文案；未知错误使用通用文案并附带 detail。
String biliErrorMessage(AppLocalizations l10n, Object error) {
  if (error is! BiliException) {
    final detail = '$error'.trim();
    return detail.isEmpty
        ? l10n.biliErrorUnknown
        : l10n.biliErrorUnknownDetail(detail);
  }
  switch (error.type) {
    case BiliErrorType.invalidInput:
      return l10n.biliErrorInvalidInput;
    case BiliErrorType.notLoggedIn:
      return l10n.biliErrorNotLoggedIn;
    case BiliErrorType.riskControl:
      return l10n.biliErrorRiskControl;
    case BiliErrorType.forbidden:
      return l10n.biliErrorForbidden;
    case BiliErrorType.notFound:
      return l10n.biliErrorNotFound;
    case BiliErrorType.network:
      return l10n.biliErrorNetwork;
    case BiliErrorType.invalidResponse:
      return l10n.biliErrorInvalidResponse;
    case BiliErrorType.ffmpeg:
      return l10n.biliErrorFfmpeg;
    case BiliErrorType.save:
      return l10n.biliErrorSave;
    case BiliErrorType.cancelled:
      return l10n.biliErrorCancelled;
    case BiliErrorType.api:
      final detail = (error.detail ?? error.message).trim();
      return detail.isEmpty
          ? l10n.biliErrorUnknown
          : l10n.biliErrorUnknownDetail(detail);
  }
}

String biliCodecLabel(AppLocalizations l10n, BiliCodec codec) {
  return codec == BiliCodec.unknown ? l10n.biliCodecUnknown : codec.label;
}

/// 音频流的可读标签：320K/128K/64K、杜比、FLAC。
String biliAudioLabel(AppLocalizations l10n, BiliAudioStream stream) {
  if (stream.isDolby) return l10n.biliAudioDolby;
  if (stream.isFlac) return l10n.biliAudioFlac;
  return switch (stream.id) {
    30280 => l10n.biliAudio320K,
    30232 => l10n.biliAudio128K,
    30216 => l10n.biliAudio64K,
    _ => l10n.biliAudioBitrate((stream.bandwidth / 1000).round()),
  };
}

String biliStageLabel(AppLocalizations l10n, BiliDownloadStage stage) {
  return switch (stage) {
    BiliDownloadStage.downloadingVideo => l10n.biliStageVideo,
    BiliDownloadStage.downloadingAudio => l10n.biliStageAudio,
    BiliDownloadStage.merging => l10n.biliStageMerging,
    BiliDownloadStage.saving => l10n.biliStageSaving,
    BiliDownloadStage.completed => l10n.biliStageCompleted,
    BiliDownloadStage.cancelled => l10n.biliStageCancelled,
  };
}

String biliFormatDuration(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  final hours = safe ~/ 3600;
  final minutes = (safe % 3600) ~/ 60;
  final secs = (safe % 60).toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${minutes.toString().padLeft(2, '0')}:$secs';
  return '$minutes:$secs';
}

String biliFormatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  if (unit == 0) return '${value.round()} B';
  final digits = value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// 音频选项：按普通音频（高码率优先）→ 杜比 → FLAC 排序并去重。
List<BiliAudioStream> biliAudioOptions(BiliPlayInfo info) {
  final seen = <int>{};
  final result = <BiliAudioStream>[];
  for (final stream in info.allAudioStreams) {
    if (!stream.hasUrl) continue;
    if (seen.add(stream.id)) result.add(stream);
  }
  const priority = <int>[30280, 30232, 30216, 30250, 30251];
  int rank(BiliAudioStream stream) {
    final index = priority.indexOf(stream.id);
    return index < 0 ? priority.length : index;
  }

  result.sort((a, b) {
    final order = rank(a).compareTo(rank(b));
    if (order != 0) return order;
    return b.bandwidth.compareTo(a.bandwidth);
  });
  return result;
}

/// 指定画质下的视频编码选项，按 AVC > HEVC > AV1 排序。
List<BiliCodec> biliCodecOptions(
  BiliPlayInfo info,
  int? qn, {
  BiliStreamSelection? selection,
}) {
  final codes = <BiliCodec>{};
  for (final stream in info.videoStreams) {
    if (!stream.hasUrl) continue;
    if (qn != null && stream.qn != qn) continue;
    if (stream.codec != BiliCodec.unknown) codes.add(stream.codec);
  }
  if (codes.isEmpty &&
      selection != null &&
      selection.codec != BiliCodec.unknown) {
    codes.add(selection.codec);
  }
  final result = codes.toList()
    ..sort((a, b) => codecPriorityIndex(a).compareTo(codecPriorityIndex(b)));
  return result;
}

/// 回退时展示的实际画质/编码/音频提示。
List<String> biliFallbackNotices(
  AppLocalizations l10n,
  BiliStreamSelection selection,
) {
  final notices = <String>[];
  if (selection.qualityFellBack) {
    notices.add(l10n.biliFallbackQuality(selection.quality.label));
  }
  if (selection.codecFellBack) {
    notices.add(l10n.biliFallbackCodec(biliCodecLabel(l10n, selection.codec)));
  }
  if (selection.audioFellBack) {
    notices.add(l10n.biliFallbackAudio(biliAudioLabel(l10n, selection.audio)));
  }
  return notices;
}

/// 内联提示条：用于错误、回退或取消等状态反馈。
class BiliNotice extends StatelessWidget {
  const BiliNotice({
    super.key,
    required this.message,
    this.isError = true,
    this.icon,
  });

  final String message;
  final bool isError;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final background = isError
        ? Color.alphaBlend(
            scheme.error.withValues(alpha: 0.10),
            scheme.surfaceContainerLow,
          )
        : scheme.secondaryContainer.withValues(alpha: 0.55);
    final foreground = isError ? scheme.error : scheme.onSecondaryContainer;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isError
              ? scheme.error.withValues(alpha: 0.28)
              : scheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon ??
                (isError
                    ? Icons.error_outline_rounded
                    : Icons.info_outline_rounded),
            size: 18,
            color: foreground,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(
                color: foreground,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 通过 B 站客户端加载封面/头像，复用代理与请求头；失败时展示占位图。
class BiliCoverImage extends StatefulWidget {
  const BiliCoverImage({
    super.key,
    required this.client,
    required this.url,
    this.credential,
    this.fit = BoxFit.cover,
  });

  final BiliClient client;
  final String url;
  final BiliCredential? credential;
  final BoxFit fit;

  @override
  State<BiliCoverImage> createState() => _BiliCoverImageState();
}

class _BiliCoverImageState extends State<BiliCoverImage> {
  Future<Uint8List>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(BiliCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.client != widget.client) {
      _load();
    }
  }

  void _load() {
    final url = widget.url.trim();
    _future = url.isEmpty ? null : _fetch(url);
  }

  Future<Uint8List> _fetch(String url) async {
    final response = await widget.client.openStream(
      url,
      credential: widget.credential,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.drain<void>();
      throw StateError('cover http ${response.statusCode}');
    }
    return response.stream.toBytes();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final future = _future;
    if (future == null) return _placeholder(scheme);
    return FutureBuilder<Uint8List>(
      future: future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data != null && data.isNotEmpty) {
          return Image.memory(
            data,
            fit: widget.fit,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _placeholder(scheme),
          );
        }
        if (snapshot.hasError) return _placeholder(scheme);
        return Container(
          color: scheme.surfaceContainerHighest,
          alignment: Alignment.center,
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: scheme.onSurfaceVariant,
            ),
          ),
        );
      },
    );
  }

  Widget _placeholder(ColorScheme scheme) {
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.image_outlined, color: scheme.onSurfaceVariant),
    );
  }
}

/// 账号状态卡片：未登录展示登录入口，已登录展示头像、昵称、VIP 标识与退出。
class BiliAccountCard extends StatelessWidget {
  const BiliAccountCard({
    super.key,
    required this.client,
    required this.credential,
    required this.user,
    required this.loggedIn,
    required this.restoring,
    required this.loggingOut,
    required this.busy,
    required this.onLogin,
    required this.onLogout,
    this.error,
  });

  final BiliClient client;
  final BiliCredential? credential;
  final BiliUser? user;
  final bool loggedIn;
  final bool restoring;
  final bool loggingOut;
  final bool busy;
  final VoidCallback onLogin;
  final VoidCallback onLogout;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final account = user;
    final Widget content;
    if (restoring) {
      content = Row(
        children: [
          const TonalIcon(icon: Icons.account_circle_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.biliAccountTitle, style: textTheme.titleMedium),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.biliAccountRestoring,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    } else if (loggedIn && account != null) {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _Avatar(client: client, credential: credential, user: account),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        account.uname.isEmpty
                            ? l10n.biliAccountTitle
                            : account.uname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium,
                      ),
                    ),
                    if (account.isVip) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.tertiaryContainer,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          l10n.biliVipBadge,
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.onTertiaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: busy ? null : onLogout,
            child: loggingOut
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l10n.biliLogout),
          ),
        ],
      );
    } else {
      content = Row(
        children: [
          const TonalIcon(icon: Icons.account_circle_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.biliAccountGuest, style: textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  l10n.biliAccountGuestHint,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            onPressed: busy ? null : onLogin,
            icon: const Icon(Icons.login_rounded, size: 18),
            label: Text(l10n.biliLogin),
          ),
        ],
      );
    }

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          content,
          if (error != null) ...[
            const SizedBox(height: 10),
            BiliNotice(message: error!),
          ],
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({
    required this.client,
    required this.credential,
    required this.user,
  });

  final BiliClient client;
  final BiliCredential? credential;
  final BiliUser user;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final face = user.face?.trim() ?? '';
    final source = user.uname.trim();
    final initial = source.isEmpty
        ? '?'
        : String.fromCharCode(source.runes.first).toUpperCase();
    final fallback = CircleAvatar(
      radius: 24,
      backgroundColor: scheme.primaryContainer,
      child: Text(
        initial,
        style: TextStyle(
          color: scheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    if (face.isEmpty) return fallback;
    return ClipOval(
      child: SizedBox(
        width: 48,
        height: 48,
        child: BiliCoverImage(
          client: client,
          url: face,
          credential: credential,
        ),
      ),
    );
  }
}

/// 视频信息卡片：封面、标题、UP 主、时长与分 P 选择。
class BiliVideoCard extends StatelessWidget {
  const BiliVideoCard({
    super.key,
    required this.client,
    required this.credential,
    required this.video,
    required this.selectedPage,
    required this.pagesEnabled,
    required this.onPageSelected,
    this.durationSeconds,
  });

  final BiliClient client;
  final BiliCredential? credential;
  final BiliVideoInfo video;
  final BiliPage selectedPage;
  final bool pagesEnabled;
  final ValueChanged<BiliPage> onPageSelected;

  /// 优先展示当前分 P 的时长；为空时回退到视频总时长。
  final int? durationSeconds;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final duration = durationSeconds != null && durationSeconds! > 0
        ? durationSeconds!
        : video.duration;

    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: BiliCoverImage(
          client: client,
          url: video.coverUrl,
          credential: credential,
        ),
      ),
    );

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          video.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (video.ownerName.isNotEmpty) ...[
          Text(
            l10n.biliVideoOwner(video.ownerName),
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(
          l10n.biliVideoDuration(biliFormatDuration(duration)),
          style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );

    final pages = video.pages;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const TonalIcon(icon: Icons.smart_display_rounded, size: 36),
              const SizedBox(width: 10),
              Text(l10n.biliVideoTitle, style: textTheme.titleSmall),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 460) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 210, child: cover),
                    const SizedBox(width: 14),
                    Expanded(child: info),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [cover, const SizedBox(height: 12), info],
              );
            },
          ),
          if (pages.length > 1) ...[
            const SizedBox(height: 16),
            Text(
              l10n.biliPagesTitle(pages.length),
              style: textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final page in pages)
                  ChoiceChip(
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        page.part.trim().isEmpty
                            ? l10n.biliPageNumber(page.page)
                            : l10n.biliPageChip(page.page, page.part.trim()),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    selected: page.cid == selectedPage.cid,
                    showCheckmark: false,
                    onSelected: pagesEnabled
                        ? (_) => onPageSelected(page)
                        : null,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
