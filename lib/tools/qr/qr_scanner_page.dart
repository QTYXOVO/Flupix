import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/error_log.dart';
import '../../core/qr/qr_decode.dart';
import '../../l10n/l10n.dart';

/// 相机实时扫描二维码，识别成功后把文本返回给上一页。
class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  static const _attemptInterval = Duration(milliseconds: 320);

  CameraController? _controller;
  QrFrameDecodeWorker? _worker;
  String? _error;
  bool _initializing = true;
  bool _processing = false;
  bool _finished = false;
  DateTime _lastAttempt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    controller?.dispose();
    _worker?.dispose();
    _worker = null;
    super.dispose();
  }

  Future<void> _initialize() async {
    setState(() {
      _initializing = true;
      _error = null;
    });
    CameraController? controller;
    QrFrameDecodeWorker? worker;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _initializing = false;
            _error = context.l10n.qrScanNoCamera;
          });
        }
        return;
      }
      final description = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      // 高分辨率识别效果更好，失败时退回中分辨率。
      for (final preset in const [
        ResolutionPreset.high,
        ResolutionPreset.medium,
      ]) {
        final candidate = CameraController(
          description,
          preset,
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.yuv420,
        );
        try {
          await candidate.initialize();
          controller = candidate;
          break;
        } catch (error, stack) {
          ErrorLog.instance.reportHandled(error, stack);
          await candidate.dispose();
        }
      }
      if (controller == null) {
        throw StateError('camera initialize failed');
      }
      if (!mounted) {
        await controller.dispose();
        return;
      }
      worker = await QrFrameDecodeWorker.spawn();
      if (!mounted) {
        await controller.dispose();
        worker.dispose();
        return;
      }
      _controller = controller;
      _worker = worker;
      await controller.startImageStream(_handleFrame);
      if (!mounted) return;
      setState(() => _initializing = false);
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      // 启动失败时必须清空引用：CameraController.dispose() 不会重置
      // value.isInitialized，否则 build 会继续渲染已释放的预览并吞掉错误页。
      _controller = null;
      _worker = null;
      await controller?.dispose();
      worker?.dispose();
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = context.l10n.qrDecodeCameraFailed(_describeError(error));
      });
    }
  }

  String _describeError(Object error) {
    if (error is CameraException) {
      return error.description ?? error.code;
    }
    return '$error';
  }

  Future<void> _retry() async {
    final controller = _controller;
    _controller = null;
    final worker = _worker;
    _worker = null;
    if (controller != null) {
      try {
        await controller.dispose();
      } catch (error, stack) {
        ErrorLog.instance.reportHandled(error, stack);
        // 重试前忽略取消失败。
      }
    }
    worker?.dispose();
    if (mounted) await _initialize();
  }

  void _handleFrame(CameraImage image) {
    if (!mounted || _finished || _processing || _initializing) return;
    final worker = _worker;
    if (worker == null) return;
    final now = DateTime.now();
    if (now.difference(_lastAttempt) < _attemptInterval) return;
    if (!_isSupported(image)) return;
    _lastAttempt = now;
    _processing = true;
    unawaited(
      _decodeFrame(worker, image).whenComplete(() => _processing = false),
    );
  }

  bool _isSupported(CameraImage image) {
    if (image.planes.isEmpty || image.width <= 0 || image.height <= 0) {
      return false;
    }
    switch (image.format.group) {
      case ImageFormatGroup.yuv420:
      case ImageFormatGroup.nv21:
      case ImageFormatGroup.bgra8888:
        return true;
      default:
        return false;
    }
  }

  Future<void> _decodeFrame(
    QrFrameDecodeWorker worker,
    CameraImage image,
  ) async {
    try {
      final plane = image.planes.first;
      final Future<String?> decoding;
      switch (image.format.group) {
        case ImageFormatGroup.yuv420:
        case ImageFormatGroup.nv21:
          decoding = worker.decodeFrame(
            plane.bytes,
            width: image.width,
            height: image.height,
            rowStride: plane.bytesPerRow,
            pixelStride: plane.bytesPerPixel ?? 1,
          );
          break;
        case ImageFormatGroup.bgra8888:
          // 桌面平台可能输出 BGRA 或 RGBA，按 raw 标识选择通道顺序。
          decoding = worker.decodeFrame(
            plane.bytes,
            width: image.width,
            height: image.height,
            rowStride: plane.bytesPerRow,
            color: true,
            rgba: image.format.raw == 'RGBA',
          );
          break;
        default:
          return;
      }
      final text = await decoding;
      if (text == null || text.isEmpty || _finished || !mounted) return;
      _finished = true;
      final controller = _controller;
      if (controller != null) {
        try {
          await controller.stopImageStream();
        } catch (error, stack) {
          ErrorLog.instance.reportHandled(error, stack);
          // 页面即将关闭，停止失败不影响返回结果。
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(text);
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      // 单帧解码异常时继续下一帧。
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(l10n.qrScanTitle),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (ready)
            Center(child: CameraPreview(controller))
          else if (_error != null)
            _buildError(context)
          else
            const Center(child: CircularProgressIndicator()),
          if (ready && _error == null) ...[
            const IgnorePointer(
              child: CustomPaint(painter: _ScanOverlayPainter()),
            ),
            Positioned(
              left: 24,
              right: 24,
              bottom: 36,
              child: Text(
                l10n.qrScanHint,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildError(BuildContext context) {
    final l10n = context.l10n;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              size: 56,
              color: Colors.white54,
            ),
            const SizedBox(height: 16),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, height: 1.5),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(l10n.commonClose),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: _retry,
                  child: Text(l10n.qrScanRetry),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 半透明遮罩 + 中央取景框。
class _ScanOverlayPainter extends CustomPainter {
  const _ScanOverlayPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide * 0.66;
    final window = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: size.center(Offset.zero),
        width: side,
        height: side,
      ),
      const Radius.circular(24),
    );
    final scrim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(window);
    canvas.drawPath(
      scrim,
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );
    canvas.drawRRect(
      window,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.82),
    );
  }

  @override
  bool shouldRepaint(covariant _ScanOverlayPainter oldDelegate) => false;
}
