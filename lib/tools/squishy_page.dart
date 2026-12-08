import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/squishy/squishy_mask.dart';
import '../core/squishy/squishy_mesh.dart';
import '../core/squishy/squishy_paint.dart';
import '../l10n/l10n.dart';
import '../widgets/ui_kit.dart';
import 'squishy/squishy_painter.dart';

/// 解码图片时的最大边长，避免超大照片占用过多内存。
const int _kMaxImageSide = 2400;

/// 笔刷半径占画面短边的比例。
const double _kBrushScale = 0.055;

/// 捏压影响半径占画面短边的比例。
const double _kGrabScale = 0.24;

/// 单次拖动最大位移占画面短边的比例。
const double _kMaxDragScale = 0.45;

enum _SquishyPhase { paint, play }

/// 捏捏乐：在图片上涂出想捏的部位，按住拖动让它像果冻一样变形、回弹。
class SquishyPage extends StatefulWidget {
  const SquishyPage({super.key});

  @override
  State<SquishyPage> createState() => _SquishyPageState();
}

class _SquishyPageState extends State<SquishyPage>
    with SingleTickerProviderStateMixin {
  final SquishyMask _mask = SquishyMask();
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);

  /// 原图（涂抹阶段显示）。
  ui.Image? _source;

  /// 烘焙了红色选区的底图（捏压阶段显示）。
  ui.Image? _playImage;

  _SquishyPhase _phase = _SquishyPhase.paint;
  bool _loadingArtwork = true;
  bool _busy = false;

  SquishyMesh? _mesh;
  ui.Shader? _shader;
  Float32List? _textureCoordinates;
  Size? _meshSize;

  late final Ticker _ticker;
  Duration? _lastTick;

  int? _activePointer;
  bool _grabbing = false;
  Offset? _grabOrigin;
  DateTime? _outsideHintAt;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _loadDefaultArtwork();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    _mesh = null;
    _shader?.dispose();
    _playImage?.dispose();
    _source?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- 图片准备

  Future<void> _loadDefaultArtwork() async {
    try {
      final image = await createDefaultSquishyArtwork();
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _source = image;
        _loadingArtwork = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingArtwork = false);
    }
  }

  Future<void> _pickImage() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: context.l10n.squishyPickImage,
        type: FileType.image,
      );
      if (file == null) return;
      final decoded = await _decodeImage(await file.readAsBytes());
      if (!mounted) {
        decoded.dispose();
        return;
      }
      _stopTicker();
      _mesh?.reset();
      setState(() {
        _source?.dispose();
        _source = decoded;
        _shader?.dispose();
        _shader = null;
        _playImage?.dispose();
        _playImage = null;
        _mesh = null;
        _meshSize = null;
        _textureCoordinates = null;
        _mask.clear();
        _phase = _SquishyPhase.paint;
        _grabbing = false;
        _grabOrigin = null;
        _activePointer = null;
      });
    } catch (error) {
      if (mounted) _notify(context.l10n.squishyImportFailed('$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ 阶段切换

  Future<void> _finishPainting() async {
    final source = _source;
    if (source == null || _mask.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final composed = await composeSquishyImage(source: source, mask: _mask);
      if (!mounted) {
        composed.dispose();
        return;
      }
      _stopTicker();
      setState(() {
        _shader?.dispose();
        _shader = null;
        _playImage?.dispose();
        _playImage = composed;
        _mesh = null;
        _meshSize = null;
        _textureCoordinates = null;
        _phase = _SquishyPhase.play;
        _grabbing = false;
        _grabOrigin = null;
        _activePointer = null;
      });
    } catch (error) {
      if (mounted) _notify(context.l10n.squishyImportFailed('$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _restartPainting() {
    _stopTicker();
    _mesh?.reset();
    setState(() {
      _phase = _SquishyPhase.paint;
      _shader?.dispose();
      _shader = null;
      _playImage?.dispose();
      _playImage = null;
      _mesh = null;
      _meshSize = null;
      _textureCoordinates = null;
      _mask.clear();
      _grabbing = false;
      _grabOrigin = null;
      _activePointer = null;
    });
  }

  // -------------------------------------------------------------------- 手势

  void _onPointerDown(PointerDownEvent event, Size size) {
    if (_activePointer != null || _busy) return;
    final uv = _toNormalized(event.localPosition, size);

    if (_phase == _SquishyPhase.paint) {
      _activePointer = event.pointer;
      setState(() => _mask.begin(uv, _kBrushScale));
      _repaint.value++;
      return;
    }

    if (!_mask.contains(uv, size)) {
      _showOutsideHint();
      return;
    }
    final mesh = _mesh;
    if (mesh == null) return;
    _activePointer = event.pointer;
    _grabbing = true;
    _grabOrigin = event.localPosition;
    mesh.grab(
      origin: event.localPosition,
      offset: Offset.zero,
      radius: _grabRadius(size),
    );
    _startTicker();
  }

  void _onPointerMove(PointerMoveEvent event, Size size) {
    if (event.pointer != _activePointer) return;

    if (_phase == _SquishyPhase.paint) {
      _mask.extend(_toNormalized(event.localPosition, size));
      _repaint.value++;
      return;
    }

    final origin = _grabOrigin;
    if (!_grabbing || origin == null) return;
    var delta = event.localPosition - origin;
    final limit = math.min(size.width, size.height) * _kMaxDragScale;
    if (delta.distance > limit) {
      delta = delta * (limit / delta.distance);
    }
    _mesh?.grab(
      origin: origin,
      offset: delta,
      radius: _grabRadius(size),
    );
  }

  void _onPointerUp(PointerUpEvent event) {
    _releasePointer(event.pointer);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _releasePointer(event.pointer);
  }

  void _releasePointer(int pointer) {
    if (pointer != _activePointer) return;
    _activePointer = null;
    if (_phase == _SquishyPhase.paint) {
      _mask.end();
      return;
    }
    if (!_grabbing) return;
    _grabbing = false;
    _grabOrigin = null;
    _mesh?.release();
    _startTicker();
  }

  void _undoStroke() {
    if (_mask.isEmpty) return;
    setState(_mask.undo);
    _repaint.value++;
  }

  void _clearStrokes() {
    if (_mask.isEmpty) return;
    setState(_mask.clear);
    _repaint.value++;
  }

  // -------------------------------------------------------------------- 物理

  void _startTicker() {
    if (_ticker.isActive) return;
    _lastTick = null;
    _ticker.start();
  }

  void _stopTicker() {
    if (_ticker.isActive) _ticker.stop();
    _lastTick = null;
  }

  void _onTick(Duration elapsed) {
    final mesh = _mesh;
    if (mesh == null) {
      _stopTicker();
      return;
    }
    final last = _lastTick;
    _lastTick = elapsed;
    var dt = last == null ? 1 / 60 : (elapsed - last).inMicroseconds / 1e6;
    if (dt <= 0) return;
    if (dt > 1 / 30) dt = 1 / 30;

    mesh.step(dt);
    _repaint.value++;

    if (!_grabbing && mesh.isSettled) {
      mesh.reset();
      _stopTicker();
      _repaint.value++;
    }
  }

  /// 确保捏压阶段所需的网格、贴图着色器与纹理坐标与当前显示尺寸匹配。
  void _ensurePlayResources(Size size) {
    final image = _playImage;
    if (image == null) return;
    final mesh = _mesh;
    if (mesh != null && _meshSize == size) return;

    _shader?.dispose();
    // 纹理坐标已经换算成图片像素坐标，着色器矩阵保持单位矩阵即可；
    // 若再叠加显示区到原图的缩放，纹理会被二次变换，画面就会偏斜。
    _shader = ui.ImageShader(
      image,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      Matrix4.identity().storage,
      filterQuality: FilterQuality.medium,
    );

    final newMesh = SquishyMesh(size: size);
    final textureCoordinates = Float32List(newMesh.vertexCount * 2);
    final textureScaleX = image.width / newMesh.width;
    final textureScaleY = image.height / newMesh.height;
    for (var i = 0; i < newMesh.vertexCount; i++) {
      textureCoordinates[i * 2] = newMesh.rest[i * 2] * textureScaleX;
      textureCoordinates[i * 2 + 1] =
          newMesh.rest[i * 2 + 1] * textureScaleY;
    }
    _mesh = newMesh;
    _meshSize = size;
    _textureCoordinates = textureCoordinates;
  }

  double _grabRadius(Size size) => math.min(size.width, size.height) * _kGrabScale;

  Offset _toNormalized(Offset local, Size size) {
    return Offset(
      (local.dx / size.width).clamp(0.0, 1.0),
      (local.dy / size.height).clamp(0.0, 1.0),
    );
  }

  void _showOutsideHint() {
    final now = DateTime.now();
    final last = _outsideHintAt;
    if (last != null && now.difference(last).inSeconds < 2) return;
    _outsideHintAt = now;
    _notify(context.l10n.squishyHoldRedArea);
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
    final l10n = context.l10n;
    final isPlaying = _phase == _SquishyPhase.play;
    return ToolPage(
      title: l10n.squishyTitle,
      subtitle: isPlaying
          ? l10n.squishySubtitlePlay
          : l10n.squishySubtitlePaint,
      actions: [
        if (!isPlaying && _source != null)
          IconButton(
            tooltip: l10n.squishyChangeImage,
            onPressed: _busy ? null : _pickImage,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.photo_library_outlined),
          ),
      ],
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final image = _phase == _SquishyPhase.play ? _playImage : _source;
    if (image == null) return _buildEmpty(context);

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Center(
              child: AspectRatio(
                aspectRatio: image.width / image.height,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    return _buildStage(context, size, image);
                  },
                ),
              ),
            ),
          ),
        ),
        _buildControls(context),
      ],
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_loadingArtwork)
              const CircularProgressIndicator()
            else
              Icon(
                Icons.touch_app_outlined,
                size: 56,
                color: scheme.primary,
              ),
            const SizedBox(height: 16),
            Text(
              _loadingArtwork
                  ? context.l10n.squishyPreparing
                  : context.l10n.squishyPickImageHint,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (!_loadingArtwork) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _busy ? null : _pickImage,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(context.l10n.squishyPickImage),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStage(BuildContext context, Size size, ui.Image image) {
    final scheme = Theme.of(context).colorScheme;
    final isPlaying = _phase == _SquishyPhase.play;

    Widget painter;
    if (isPlaying) {
      _ensurePlayResources(size);
      final mesh = _mesh;
      final shader = _shader;
      final textureCoordinates = _textureCoordinates;
      if (mesh == null || shader == null || textureCoordinates == null) {
        return const SizedBox.shrink();
      }
      painter = CustomPaint(
        painter: SquishyMeshPainter(
          mesh: mesh,
          shader: shader,
          textureCoordinates: textureCoordinates,
          repaint: _repaint,
        ),
        size: size,
      );
    } else {
      painter = CustomPaint(
        painter: SquishySelectionPainter(
          image: image,
          mask: _mask,
          repaint: _repaint,
        ),
        size: size,
      );
    }

    return SizedBox(
      width: size.width,
      height: size.height,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) => _onPointerDown(event, size),
        onPointerMove: (event) => _onPointerMove(event, size),
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerCancel,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.18),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: MouseRegion(
              cursor: isPlaying
                  ? SystemMouseCursors.grab
                  : SystemMouseCursors.precise,
              child: painter,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildControls(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = context.l10n;
    final isPaint = _phase == _SquishyPhase.paint;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isPaint ? Icons.brush_rounded : Icons.touch_app_rounded,
                size: 18,
                color: scheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isPaint ? l10n.squishyPaintHint : l10n.squishyPlayHint,
                  style: textTheme.bodySmall?.copyWith(
                    height: 1.45,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (isPaint)
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: l10n.squishyUndo,
                  onPressed: _mask.isEmpty ? null : _undoStroke,
                  icon: const Icon(Icons.undo_rounded),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: l10n.squishyClear,
                  onPressed: _mask.isEmpty ? null : _clearStrokes,
                  icon: const Icon(Icons.delete_sweep_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _mask.isEmpty || _busy ? null : _finishPainting,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded),
                    label: Text(l10n.commonDone),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                ),
              ],
            )
          else
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: _restartPainting,
                icon: const Icon(Icons.brush_rounded),
                label: Text(l10n.squishyRepaint),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 使用 ImageDescriptor 先读取尺寸再按比例解码，避免超大图片占满内存。
Future<ui.Image> _decodeImage(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final maxSide = math.max(descriptor.width, descriptor.height);
  final scale = maxSide > _kMaxImageSide ? _kMaxImageSide / maxSide : 1.0;
  final codec = await descriptor.instantiateCodec(
    targetWidth: math.max(1, (descriptor.width * scale).round()),
    targetHeight: math.max(1, (descriptor.height * scale).round()),
  );
  final frame = await codec.getNextFrame();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return frame.image;
}
