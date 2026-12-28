// B 站工具的下载选项卡片与下载进度卡片。

import 'package:flutter/material.dart';

import '../../core/bili/bili_download_models.dart';
import '../../core/bili/bili_models.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';
import 'bili_widgets.dart';

class BiliOptionsCard extends StatelessWidget {
  const BiliOptionsCard({
    super.key,
    required this.playInfo,
    required this.selection,
    required this.selectedQn,
    required this.selectedCodec,
    required this.selectedAudioId,
    required this.loading,
    required this.switching,
    required this.enabled,
    required this.error,
    required this.loggedIn,
    required this.downloading,
    required this.onQualityChanged,
    required this.onCodecChanged,
    required this.onAudioChanged,
    required this.onDownload,
  });

  final BiliPlayInfo? playInfo;
  final BiliStreamSelection? selection;
  final int? selectedQn;
  final BiliCodec? selectedCodec;
  final int? selectedAudioId;
  final bool loading;
  final bool switching;
  final bool enabled;
  final String? error;
  final bool loggedIn;
  final bool downloading;
  final ValueChanged<int> onQualityChanged;
  final ValueChanged<BiliCodec> onCodecChanged;
  final ValueChanged<int> onAudioChanged;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final info = playInfo;

    final Widget body;
    if (loading) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              l10n.biliStreamsLoading,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    } else if (info == null) {
      body = error != null
          ? BiliNotice(message: error!)
          : BiliNotice(message: l10n.biliStreamsEmpty, isError: false);
    } else {
      final codecs = biliCodecOptions(info, selectedQn, selection: selection);
      final audios = biliAudioOptions(info);
      final notices = selection == null
          ? const <String>[]
          : biliFallbackNotices(l10n, selection!);
      final qualities = info.availableQualities;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) ...[
            BiliNotice(message: error!),
            const SizedBox(height: 14),
          ],
          _OptionGroup(
            label: l10n.biliQualityLabel,
            child: qualities.isEmpty
                ? BiliNotice(message: l10n.biliStreamsEmpty, isError: false)
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final quality in qualities)
                        ChoiceChip(
                          label: Text(quality.label),
                          selected: quality.qn == selectedQn,
                          showCheckmark: false,
                          onSelected: enabled
                              ? (_) => onQualityChanged(quality.qn)
                              : null,
                        ),
                    ],
                  ),
          ),
          if (!loggedIn) ...[
            const SizedBox(height: 6),
            Text(
              l10n.biliQualityGuestHint,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (codecs.isNotEmpty) ...[
            const SizedBox(height: 16),
            _OptionGroup(
              label: l10n.biliCodecLabel,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final codec in codecs)
                    ChoiceChip(
                      label: Text(biliCodecLabel(l10n, codec)),
                      selected: codec == selectedCodec,
                      showCheckmark: false,
                      onSelected: enabled ? (_) => onCodecChanged(codec) : null,
                    ),
                ],
              ),
            ),
          ],
          if (audios.isNotEmpty) ...[
            const SizedBox(height: 16),
            _OptionGroup(
              label: l10n.biliAudioLabel,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final audio in audios)
                    ChoiceChip(
                      label: Text(biliAudioLabel(l10n, audio)),
                      selected: audio.id == selectedAudioId,
                      showCheckmark: false,
                      onSelected: enabled
                          ? (_) => onAudioChanged(audio.id)
                          : null,
                    ),
                ],
              ),
            ),
          ],
          if (notices.isNotEmpty) ...[
            const SizedBox(height: 14),
            for (var i = 0; i < notices.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              BiliNotice(message: notices[i], isError: false),
            ],
          ],
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: enabled && !loading && !switching && selection != null
                ? onDownload
                : null,
            icon: downloading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_rounded),
            label: Text(downloading ? l10n.biliDownloading : l10n.biliDownload),
          ),
        ],
      );
    }

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const TonalIcon(icon: Icons.tune_rounded, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Text(l10n.biliOptionsTitle, style: textTheme.titleSmall),
              ),
              if (switching)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 14),
          body,
        ],
      ),
    );
  }
}

class _OptionGroup extends StatelessWidget {
  const _OptionGroup({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class BiliProgressCard extends StatelessWidget {
  const BiliProgressCard({
    super.key,
    required this.downloading,
    required this.progress,
    required this.savedFile,
    required this.error,
    required this.cancelled,
    required this.onCancel,
  });

  final bool downloading;
  final BiliDownloadProgress? progress;
  final BiliSavedFile? savedFile;
  final String? error;
  final bool cancelled;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final current = progress;
    final stage = current?.stage;
    final showStage =
        current != null &&
        stage != null &&
        stage != BiliDownloadStage.completed &&
        stage != BiliDownloadStage.cancelled;
    final active = showStage ? current : null;
    final activeStage = showStage ? stage : null;
    final isDownloadStage =
        activeStage == BiliDownloadStage.downloadingVideo ||
        activeStage == BiliDownloadStage.downloadingAudio;
    final knownProgress =
        active != null && (!isDownloadStage || active.hasKnownTotal);
    final bytesText = _bytesText(l10n, active);
    final saved = savedFile;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const TonalIcon(icon: Icons.download_rounded, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l10n.biliDownloadSectionTitle,
                  style: textTheme.titleSmall,
                ),
              ),
              if (downloading)
                OutlinedButton.icon(
                  onPressed: onCancel,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: Text(l10n.biliCancelDownload),
                ),
            ],
          ),
          if (active != null && activeStage != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    biliStageLabel(l10n, activeStage),
                    style: textTheme.titleSmall,
                  ),
                ),
                if (knownProgress)
                  Text(
                    l10n.biliProgressPercent(
                      (active.overallFraction * 100).clamp(0, 100).round(),
                    ),
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: knownProgress ? active.overallFraction : null,
                minHeight: 6,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
            if (bytesText.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                bytesText,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
          if (saved != null) ...[
            if (active != null) const SizedBox(height: 14),
            Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  size: 20,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.biliStageCompleted,
                    style: textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              l10n.biliSavedFileName(saved.displayName),
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            CopyableValue(
              label: l10n.biliSavedLocation,
              value: saved.location,
              monospace: false,
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 12),
            BiliNotice(message: error!),
          ],
          if (cancelled) ...[
            const SizedBox(height: 12),
            BiliNotice(
              message: l10n.biliDownloadCancelled,
              isError: false,
              icon: Icons.cancel_outlined,
            ),
          ],
        ],
      ),
    );
  }

  String _bytesText(AppLocalizations l10n, BiliDownloadProgress? current) {
    if (current == null) return '';
    if (current.hasKnownTotal) {
      return l10n.biliProgressBytes(
        biliFormatBytes(current.receivedBytes),
        biliFormatBytes(current.totalBytes!),
      );
    }
    if (current.receivedBytes > 0) {
      return l10n.biliProgressReceived(biliFormatBytes(current.receivedBytes));
    }
    return '';
  }
}
