import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/error_log.dart';
import '../core/gif/gif_encoder.dart';
import '../l10n/l10n.dart';
import '../widgets/app_motion.dart';
import '../widgets/ui_kit.dart';

/// 画布最长边上限，避免超大图片编码过慢、内存占用过高。
const double _kMaxCanvasSide = 1080;

/// 单次最多合成的帧数。
const int _kMaxFrames = 120;

/// PNG 转 GIF：把多张 PNG 按列表顺序合成为 GIF 动画（单张即静态 GIF）。
class PngToGifPage extends StatefulWidget {
  const PngToGifPage({super.key});

  @override
  State<PngToGifPage> createState() => _PngToGifPageState();
}

class _PngToGifPageState extends State<PngToGifPage> {
  final List<_GifSource> _sources = <_GifSource>[];
  int _delayMs = 200;
  bool _loop = true;
  bool _busy = false;
  int _encodeDone = 0;
  int _encodeTotal = 0;

  Uint8List? _gif;
  String? _gifName;
  int? _gifWidth;
  int? _gifHeight;

  bool get _hasFrames => _sources.isNotEmpty;

  // ---------------------------------------------------------------- 图片导入

  Future<void> _pickImages() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: context.l10n.pngGifPickImages,
        type: FileType.custom,
        allowedExtensions: const ['png'],
      );
      if (files.isEmpty) return;

      final room = _kMaxFrames - _sources.length;
      final accepted = <_GifSource>[];
      var failed = 0;
      for (final file in files.take(math.max(0, room))) {
        try {
          final bytes = await file.readAsBytes();
          final size = await _imageSize(bytes);
          if (size == null) {
            failed++;
            continue;
          }
          accepted.add(
            _GifSource(
              name: file.name,
              bytes: bytes,
              width: size.$1,
              height: size.$2,
            ),
          );
        } catch (error, stack) {
          ErrorLog.instance.reportHandled(error, stack);
          failed++;
        }
      }
      if (!mounted) return;
      setState(() {
        _sources.addAll(accepted);
        _gif = null;
      });
      if (files.length > room) {
        _notify(context.l10n.pngGifTooMany(_kMaxFrames));
      } else if (failed > 0) {
        _notify(context.l10n.pngGifSkipInvalid(failed));
      }
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (mounted) _notify(context.l10n.pngGifReadFailed('$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<(int, int)?> _imageSize(Uint8List bytes) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      return (descriptor.width, descriptor.height);
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  void _removeFrame(int index) {
    if (_busy) return;
    setState(() {
      _sources.removeAt(index);
      _gif = null;
    });
  }

  void _moveFrame(int index, int delta) {
    if (_busy) return;
    final target = index + delta;
    if (target < 0 || target >= _sources.length) return;
    setState(() {
      final source = _sources.removeAt(index);
      _sources.insert(target, source);
      _gif = null;
    });
  }

  void _clearFrames() {
    if (_busy) return;
    setState(() {
      _sources.clear();
      _gif = null;
      _gifName = null;
      _gifWidth = null;
      _gifHeight = null;
    });
  }

  // ------------------------------------------------------------------ 编码

  Future<void> _generate() async {
    if (_busy || _sources.isEmpty) return;
    setState(() {
      _busy = true;
      _encodeDone = 0;
      _encodeTotal = _sources.length;
      _gif = null;
    });
    try {
      final maxWidth = _sources.map((source) => source.width).reduce(math.max);
      final maxHeight = _sources
          .map((source) => source.height)
          .reduce(math.max);
      final scale = math.min(
        1.0,
        _kMaxCanvasSide / math.max(maxWidth, maxHeight),
      );
      final canvasWidth = math.max(1, (maxWidth * scale).round());
      final canvasHeight = math.max(1, (maxHeight * scale).round());
      final delayMs = _delayMs;

      final output = BytesBuilder(copy: false);
      output.add(
        GifEncoder.begin(
          width: canvasWidth,
          height: canvasHeight,
          loopCount: _loop ? 0 : null,
        ),
      );

      for (var i = 0; i < _sources.length; i++) {
        final source = _sources[i];
        final rgba = await _decodePadded(
          source.bytes,
          targetWidth: math.max(1, (source.width * scale).round()),
          targetHeight: math.max(1, (source.height * scale).round()),
          canvasWidth: canvasWidth,
          canvasHeight: canvasHeight,
        );
        // 量化与 LZW 较耗时，放到独立 isolate，避免界面卡顿。
        final frameBytes = await encodeGifFrameAsync(
          rgba: rgba,
          width: canvasWidth,
          height: canvasHeight,
          delayMs: delayMs,
        );
        output.add(frameBytes);
        if (mounted) setState(() => _encodeDone = i + 1);
      }
      output.add(GifEncoder.trailer());
      final bytes = output.takeBytes();
      if (!mounted) return;
      setState(() {
        _gif = bytes;
        _gifName = _outputName();
        _gifWidth = canvasWidth;
        _gifHeight = canvasHeight;
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (mounted) _notify(context.l10n.pngGifEncodeFailed('$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 解码单张 PNG 并按画布尺寸居中铺好透明背景。
  Future<Uint8List> _decodePadded(
    Uint8List bytes, {
    required int targetWidth,
    required int targetHeight,
    required int canvasWidth,
    required int canvasHeight,
  }) async {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) throw StateError('无法读取图片像素');
      final source = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final canvas = Uint8List(canvasWidth * canvasHeight * 4);
      final left = (canvasWidth - targetWidth) ~/ 2;
      final top = (canvasHeight - targetHeight) ~/ 2;
      final rowBytes = targetWidth * 4;
      for (var y = 0; y < targetHeight; y++) {
        final destination = ((top + y) * canvasWidth + left) * 4;
        canvas.setRange(
          destination,
          destination + rowBytes,
          source,
          y * rowBytes,
        );
      }
      return canvas;
    } finally {
      image.dispose();
      codec.dispose();
    }
  }

  String _outputName() {
    final first = _sources.first.name;
    final dot = first.lastIndexOf('.');
    final base = dot > 0 ? first.substring(0, dot) : first;
    return '$base.gif';
  }

  Future<void> _save() async {
    final bytes = _gif;
    final name = _gifName;
    if (bytes == null || name == null || _busy) return;
    setState(() => _busy = true);
    try {
      final uri = await FilePicker.saveFile(
        fileName: name,
        bytes: bytes,
        mimeType: 'image/gif',
        dialogTitle: context.l10n.pngGifSave,
      );
      if (uri == null || !mounted) return;
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (mounted) _notify(context.l10n.pngGifSaveFailed('$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: context.l10n.toolPngGifTitle,
      subtitle: context.l10n.pngGifSubtitle,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: AnimatedContentSwitch(
            child: KeyedSubtree(
              key: ValueKey<bool>(_hasFrames),
              child: _hasFrames ? _buildContent(context) : _buildEmpty(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        const SizedBox(height: 48),
        Center(child: TonalIcon(icon: Icons.gif_box_outlined, size: 76)),
        const SizedBox(height: 20),
        Text(
          context.l10n.pngGifEmptyTitle,
          textAlign: TextAlign.center,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.pngGifEmptyHint,
          textAlign: TextAlign.center,
          style: textTheme.bodySmall?.copyWith(
            height: 1.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: FilledButton.icon(
            onPressed: _busy ? null : _pickImages,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_photo_alternate_outlined),
            label: Text(
              _busy
                  ? context.l10n.commonLoading
                  : context.l10n.pngGifPickImages,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContent(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final gif = _gif;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        SectionCard(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.pngGifFramesTitle,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          context.l10n.pngGifFramesCount(_sources.length),
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : _clearFrames,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: Text(context.l10n.pngGifClearAll),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _pickImages,
                    icon: const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 18,
                    ),
                    label: Text(context.l10n.pngGifAddImages),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                context.l10n.pngGifOrderHint,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              for (var i = 0; i < _sources.length; i++)
                _buildFrameRow(context, i, _sources[i]),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.l10n.pngGifDelayLabel,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    context.l10n.pngGifDelayValue(_delayMs),
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _delayMs.toDouble(),
                min: 50,
                max: 1000,
                divisions: 19,
                label: context.l10n.pngGifDelayValue(_delayMs),
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _delayMs = value.round();
                        _gif = null;
                      }),
              ),
              Text(
                context.l10n.pngGifDelayHint,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.pngGifLoopLabel),
                subtitle: Text(context.l10n.pngGifLoopHint),
                value: _loop,
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _loop = value;
                        _gif = null;
                      }),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _generate,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_outlined, size: 18),
                label: Text(
                  _busy
                      ? context.l10n.pngGifEncoding(_encodeDone, _encodeTotal)
                      : context.l10n.pngGifGenerate,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                context.l10n.pngGifPaletteHint,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (gif != null) ...[
          const SizedBox(height: 16),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.l10n.pngGifPreviewTitle,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      context.l10n.pngGifPreviewMeta(
                        _gifWidth ?? 0,
                        _gifHeight ?? 0,
                        _formatBytes(gif.length),
                      ),
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ColoredBox(
                    color: scheme.surfaceContainerHighest,
                    child: Image.memory(
                      gif,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      errorBuilder: (context, error, stackTrace) => Padding(
                        padding: const EdgeInsets.all(24),
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _busy ? null : _save,
                    icon: const Icon(Icons.save_alt_outlined, size: 18),
                    label: Text(context.l10n.pngGifSave),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFrameRow(BuildContext context, int index, _GifSource source) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Text(
              '${index + 1}',
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              source.bytes,
              width: 52,
              height: 52,
              fit: BoxFit.cover,
              cacheWidth: 120,
              gaplessPlayback: true,
              errorBuilder: (context, error, stackTrace) => Container(
                width: 52,
                height: 52,
                color: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.broken_image_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  source.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  context.l10n.pngGifFrameSize(source.width, source.height),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: context.l10n.pngGifMoveUp,
            onPressed: _busy || index == 0 ? null : () => _moveFrame(index, -1),
            icon: const Icon(Icons.arrow_upward_rounded, size: 18),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: context.l10n.pngGifMoveDown,
            onPressed: _busy || index == _sources.length - 1
                ? null
                : () => _moveFrame(index, 1),
            icon: const Icon(Icons.arrow_downward_rounded, size: 18),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: context.l10n.commonRemove,
            onPressed: _busy ? null : () => _removeFrame(index),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _GifSource {
  const _GifSource({
    required this.name,
    required this.bytes,
    required this.width,
    required this.height,
  });

  final String name;
  final Uint8List bytes;
  final int width;
  final int height;
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
}
