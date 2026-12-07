import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/platform_capabilities.dart';
import '../core/qr/qr_decode.dart';
import '../l10n/l10n.dart';
import '../navigation/app_routes.dart';
import '../widgets/ui_kit.dart';

class QrCodePage extends StatefulWidget {
  const QrCodePage({super.key});

  @override
  State<QrCodePage> createState() => _QrCodePageState();
}

enum _QrMode { generate, decode }

enum _DecodeSource { image, camera }

class _QrCodePageState extends State<QrCodePage> {
  static const double _pageMaxWidth = 1080;
  static const double _singleColumnMaxWidth = 760;
  static const Set<String> _imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
  };

  final TextEditingController _input = TextEditingController(
    text: 'https://flutter.dev',
  );
  double _size = 240;
  bool _useThemeColor = false;
  bool _saving = false;

  _QrMode _mode = _QrMode.generate;
  bool _decoding = false;
  String? _decoded;
  String? _decodeError;
  _DecodeSource? _decodeSource;

  bool _dragActive = false;
  bool _dropEnabled = true;

  /// 覆盖「读取文件 + 解码」整段流程，防止重复触发造成并发解码。
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_busy) return;
    _busy = true;
    final l10n = context.l10n;
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: l10n.qrDecodePickImage,
        type: FileType.image,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      await _decodeBytes(bytes);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _decoding = false;
        _decoded = null;
        _decodeSource = null;
        _decodeError = l10n.qrDecodeImageFailed('$error');
      });
    } finally {
      _busy = false;
    }
  }

  Future<void> _decodeBytes(Uint8List bytes) async {
    final l10n = context.l10n;
    // 开始新一次解析时清掉旧结果，避免失败后与错误提示同时残留。
    setState(() {
      _decoding = true;
      _decoded = null;
      _decodeSource = null;
      _decodeError = null;
    });
    try {
      final text = await decodeQrFromImageBytes(bytes);
      if (!mounted) return;
      setState(() {
        _decoding = false;
        if (text == null || text.isEmpty) {
          _decodeError = l10n.qrDecodeNotFound;
        } else {
          _decoded = text;
          _decodeSource = _DecodeSource.image;
          _decodeError = null;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _decoding = false;
        _decoded = null;
        _decodeSource = null;
        _decodeError = l10n.qrDecodeImageFailed('$error');
      });
    }
  }

  Future<void> _scanCamera() async {
    if (_busy || _decoding) return;
    // 相机页覆盖期间关闭拖拽监听，避免拖拽事件被隐藏的页面接收。
    if (AppCapabilities.isDesktop && mounted) {
      setState(() => _dropEnabled = false);
    }
    String? text;
    try {
      text = await Navigator.of(context).push(AppRoutes.qrScanner());
    } finally {
      if (mounted) setState(() => _dropEnabled = true);
    }
    if (text == null || text.isEmpty || !mounted) return;
    setState(() {
      _decoded = text;
      _decodeSource = _DecodeSource.camera;
      _decodeError = null;
    });
  }

  void _setDragActive(bool value) {
    if (_dragActive == value) return;
    setState(() => _dragActive = value);
  }

  Future<void> _handleDrop(DropDoneDetails details) async {
    _setDragActive(false);
    if (!mounted || details.files.isEmpty || _busy) return;
    final image = _firstImage(details.files);
    setState(() => _mode = _QrMode.decode);
    if (image == null) {
      setState(() => _decodeError = context.l10n.qrDecodeDropNotImage);
      return;
    }
    _busy = true;
    try {
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      await _decodeBytes(bytes);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _decoding = false;
        _decoded = null;
        _decodeSource = null;
        _decodeError = context.l10n.qrDecodeImageFailed('$error');
      });
    } finally {
      _busy = false;
    }
  }

  DropItem? _firstImage(List<DropItem> files) {
    for (final file in files) {
      if (file is DropItemDirectory) continue;
      final mime = file.mimeType;
      if (mime != null && mime.startsWith('image/')) return file;
      final name = file.name.toLowerCase();
      final dot = name.lastIndexOf('.');
      if (dot >= 0 && _imageExtensions.contains(name.substring(dot + 1))) {
        return file;
      }
    }
    return null;
  }

  Future<void> _openDecoded(String text) async {
    final uri = Uri.tryParse(text);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) _notify(context.l10n.commonError);
    } catch (_) {
      if (mounted) _notify(context.l10n.commonError);
    }
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final desktop = AppCapabilities.isDesktop;
    final content = Column(
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _pageMaxWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: desktop
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: _buildModeSwitch(l10n),
                    )
                  : SizedBox(
                      width: double.infinity,
                      child: _buildModeSwitch(l10n),
                    ),
            ),
          ),
        ),
        Expanded(
          child: _mode == _QrMode.generate
              ? _buildGenerate(context)
              : _buildDecode(context),
        ),
      ],
    );

    return ToolPage(
      title: l10n.toolQrTitle,
      subtitle: l10n.qrSubtitle,
      child: desktop
          ? DropTarget(
              enable: _dropEnabled,
              onDragEntered: (_) => _setDragActive(true),
              onDragExited: (_) => _setDragActive(false),
              onDragDone: _handleDrop,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  content,
                  if (_dragActive) _buildDragOverlay(context),
                ],
              ),
            )
          : content,
    );
  }

  Widget _buildModeSwitch(AppLocalizations l10n) {
    return SegmentedButton<_QrMode>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(
          value: _QrMode.generate,
          icon: const Icon(Icons.qr_code_2),
          label: Text(l10n.qrModeGenerate),
        ),
        ButtonSegment(
          value: _QrMode.decode,
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(l10n.qrModeDecode),
        ),
      ],
      selected: {_mode},
      onSelectionChanged: (selection) {
        setState(() => _mode = selection.first);
      },
    );
  }

  /// 拖拽进入窗口时覆盖整页的提示层，松开鼠标即可解析。
  Widget _buildDragOverlay(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: scheme.surface.withValues(alpha: 0.88),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.file_download_outlined,
                  size: 64,
                  color: scheme.primary,
                ),
                const SizedBox(height: 16),
                Text(l10n.qrDecodeDropHint, style: textTheme.titleMedium),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 48),
                  child: Text(
                    l10n.qrDecodeDropFormats,
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 与白色背景对比度不足 3:1 的主题色会让二维码难以识别，此时回退到深色。
  Color _readableQrColor(Color color) {
    final contrast = 1.05 / (color.computeLuminance() + 0.05);
    return contrast >= 3 ? color : const Color(0xFF101010);
  }

  Future<void> _saveQrImage() async {
    if (_saving) return;
    final content = _input.text.trim();
    if (content.isEmpty || utf8.encode(content).length > 1800) return;
    final l10n = context.l10n;
    final foreground = _useThemeColor
        ? _readableQrColor(Theme.of(context).colorScheme.primary)
        : const Color(0xFF101010);
    setState(() => _saving = true);
    try {
      final bytes = await _renderQrPng(content, foreground);
      if (!mounted) return;
      if (bytes == null) {
        _notify(l10n.qrSaveFailed(l10n.commonError));
        return;
      }
      final target = _qrFileName();
      final uri = await FilePicker.saveFile(
        fileName: target,
        bytes: bytes,
        mimeType: 'image/png',
        dialogTitle: l10n.qrSaveImage,
      );
      if (uri == null || !mounted) return;
      final segments = uri.pathSegments;
      final savedName = AppCapabilities.isDesktop && segments.isNotEmpty
          ? Uri.decodeComponent(segments.last)
          : target;
      _notify(l10n.qrSaveSuccess(savedName));
    } catch (error) {
      if (mounted) _notify(l10n.qrSaveFailed('$error'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 以高分辨率渲染带白色静区的 PNG，保证保存的图片可直接被扫码识别。
  Future<Uint8List?> _renderQrPng(String content, Color foreground) async {
    const imageSize = 1024.0;
    const margin = 64.0;
    final total = imageSize + margin * 2;
    final painter = QrPainter(
      data: content,
      version: QrVersions.auto,
      gapless: true,
      eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.square, color: foreground),
      dataModuleStyle: QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: foreground,
      ),
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawRect(
        Rect.fromLTWH(0, 0, total, total),
        Paint()..color = Colors.white,
      )
      ..translate(margin, margin);
    painter.paint(canvas, const Size(imageSize, imageSize));
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(total.round(), total.round());
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data?.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  String _qrFileName() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'qrcode_${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}.png';
  }

  Widget _buildGenerate(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final content = _input.text.trim();
    final tooLong = utf8.encode(content).length > 1800;
    final foreground = _useThemeColor
        ? _readableQrColor(scheme.primary)
        : const Color(0xFF101010);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _singleColumnMaxWidth),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            SectionCard(
              child: TextField(
                controller: _input,
                minLines: 2,
                maxLines: 5,
                keyboardType: TextInputType.multiline,
                decoration: InputDecoration(
                  labelText: l10n.qrContentLabel,
                  hintText: l10n.qrContentHint,
                  alignLabelWithHint: true,
                  suffixIcon: _input.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: l10n.commonClear,
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _input.clear();
                            setState(() {});
                          },
                        ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
              ),
              child: content.isEmpty || tooLong
                  ? SizedBox(
                      height: 240,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            content.isEmpty
                                ? Icons.qr_code_2
                                : Icons.error_outline,
                            size: 64,
                            color: Colors.black.withValues(alpha: 0.25),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            content.isEmpty
                                ? l10n.qrEmptyTip
                                : l10n.qrTooLong(utf8.encode(content).length),
                            textAlign: TextAlign.center,
                            style: textTheme.bodyMedium?.copyWith(
                              color: Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    )
                  : Center(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final maxWidth = constraints.maxWidth - 8;
                          final qrSize = _size > maxWidth ? maxWidth : _size;
                          return QrImageView(
                            data: content,
                            version: QrVersions.auto,
                            size: qrSize,
                            backgroundColor: Colors.white,
                            eyeStyle: QrEyeStyle(
                              eyeShape: QrEyeShape.square,
                              color: foreground,
                            ),
                            dataModuleStyle: QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: foreground,
                            ),
                          );
                        },
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  content.isEmpty
                      ? l10n.commonEmpty
                      : l10n.qrCharCount(content.runes.length),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (content.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => copyText(
                      context,
                      content,
                      message: l10n.qrCopiedContent,
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: Text(l10n.qrCopyContent),
                  ),
                if (content.isNotEmpty && !tooLong)
                  TextButton.icon(
                    onPressed: _saving ? null : _saveQrImage,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded, size: 18),
                    label: Text(l10n.qrSaveImage),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(l10n.qrSize, style: textTheme.titleSmall),
                      const Spacer(),
                      Text(
                        l10n.qrSizePx(_size.round()),
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _size,
                    min: 160,
                    max: 360,
                    divisions: 10,
                    label: '${_size.round()}',
                    onChanged: (value) => setState(() => _size = value),
                  ),
                  const Divider(height: 20),
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l10n.qrUseThemeColor),
                      subtitle: Text(l10n.qrUseThemeColorHint),
                      value: _useThemeColor,
                      onChanged: (value) =>
                          setState(() => _useThemeColor = value),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDecode(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final actions = _buildDecodeActions(context);
        final results = _buildDecodeResults(context);
        final body = wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: actions),
                  const SizedBox(width: 20),
                  Expanded(flex: 6, child: results),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  actions,
                  const SizedBox(height: 16),
                  results,
                ],
              );
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: wide ? _pageMaxWidth : _singleColumnMaxWidth,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: body,
            ),
          ),
        );
      },
    );
  }

  Widget _buildDecodeActions(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.qrDecodeTip,
            style: textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          if (AppCapabilities.isDesktop) ...[
            const SizedBox(height: 16),
            _buildDropZone(context),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _decoding ? null : _pickImage,
                  icon: const Icon(Icons.image_outlined, size: 20),
                  label: Text(l10n.qrDecodePickImage),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _decoding ? null : _scanCamera,
                  icon: const Icon(Icons.photo_camera_outlined, size: 20),
                  label: Text(l10n.qrDecodeUseCamera),
                ),
              ),
            ],
          ),
          if (_decoding) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        ],
      ),
    );
  }

  Widget _buildDropZone(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      decoration: BoxDecoration(
        color: _dragActive
            ? scheme.primaryContainer.withValues(alpha: 0.6)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _dragActive ? scheme.primary : scheme.outlineVariant,
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          Icon(
            _dragActive
                ? Icons.file_download_rounded
                : Icons.add_photo_alternate_outlined,
            size: 34,
            color: _dragActive ? scheme.primary : scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 10),
          Text(
            l10n.qrDecodeDropHint,
            textAlign: TextAlign.center,
            style: textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            l10n.qrDecodeDropFormats,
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

  Widget _buildDecodeResults(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final children = <Widget>[];
    if (_decodeError != null) {
      children.add(
        SectionCard(
          color: scheme.errorContainer,
          child: Row(
            children: [
              Icon(Icons.error_outline, color: scheme.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _decodeError!,
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onErrorContainer,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_decoded != null) {
      children.add(_buildResult(context));
    }
    if (children.isEmpty) {
      children.add(
        SectionCard(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Column(
              children: [
                Icon(
                  Icons.qr_code_scanner,
                  size: 56,
                  color: scheme.outlineVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.qrDecodeEmptyHint,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 16),
          children[i],
        ],
      ],
    );
  }

  Widget _buildResult(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final text = _decoded!;
    final sourceLabel = _decodeSource == _DecodeSource.camera
        ? l10n.qrDecodeSourceCamera
        : l10n.qrDecodeSourceImage;
    final uri = Uri.tryParse(text);
    final canOpen =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.qrDecodeResultTitle,
                  style: textTheme.titleSmall,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  sourceLabel,
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SelectableText(
            text,
            style: textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: () => copyText(
                  context,
                  text,
                  message: l10n.qrCopiedContent,
                ),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(l10n.qrCopyContent),
              ),
              if (canOpen)
                TextButton.icon(
                  onPressed: () => _openDecoded(text),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text(l10n.qrDecodeOpen),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
