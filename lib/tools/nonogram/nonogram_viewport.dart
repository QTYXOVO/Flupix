import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 数织棋盘的可缩放视口。
///
/// 单指手势交给子级棋盘填涂；双指手势用于缩放与平移画布，
/// 双指期间会通过 [builder] 的 `interactive` 参数屏蔽棋盘输入。
/// Windows 上可按住 Ctrl 滚动滚轮缩放。
class NonogramZoomViewport extends StatefulWidget {
  const NonogramZoomViewport({
    super.key,
    required this.width,
    required this.height,
    required this.builder,
    this.maxScale = 3,
    this.onScaleChanged,
  });

  /// 100% 时棋盘的尺寸，视口固定为该尺寸并裁切放大后的内容。
  final double width;
  final double height;

  /// `interactive` 为 false 时应忽略棋盘输入。
  final Widget Function(bool interactive) builder;

  final double maxScale;
  final ValueChanged<double>? onScaleChanged;

  @override
  State<NonogramZoomViewport> createState() => _NonogramZoomViewportState();
}

class _NonogramZoomViewportState extends State<NonogramZoomViewport> {
  final Map<int, Offset> _pointers = <int, Offset>{};

  double _scale = 1;
  Offset _offset = Offset.zero;
  bool _pinching = false;
  bool _suppressInput = false;

  double _startScale = 1;
  Offset _anchor = Offset.zero;
  double _startDistance = 1;

  void _handlePointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) _beginPinch();
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pinching && _pointers.length >= 2) _updatePinch();
  }

  void _handlePointerUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) _pinching = false;
    if (_pointers.isEmpty && _suppressInput) {
      setState(() => _suppressInput = false);
    }
  }

  void _beginPinch() {
    final points = _pointers.values.toList(growable: false);
    final focal = (points[0] + points[1]) / 2;
    final distance = (points[0] - points[1]).distance;
    if (distance < 4) return;
    _pinching = true;
    _startScale = _scale;
    _startDistance = distance;
    _anchor = (focal - _offset) / _scale;
    setState(() => _suppressInput = true);
  }

  void _updatePinch() {
    final points = _pointers.values.toList(growable: false);
    if (points.length < 2 || _startDistance < 1) return;
    final focal = (points[0] + points[1]) / 2;
    final distance = (points[0] - points[1]).distance;
    final scale = (_startScale * distance / _startDistance).clamp(
      1.0,
      widget.maxScale,
    );
    _applyTransform(focal, scale);
  }

  /// 以 [focal] 为锚点缩放，保持锚点下方的图案位置不变。
  void _applyTransform(Offset focal, double scale) {
    final offset = _clampOffset(focal - _anchor * scale, scale);
    if ((scale - _scale).abs() < 0.001 &&
        (offset - _offset).distance < 0.1) {
      return;
    }
    setState(() {
      _scale = scale;
      _offset = offset;
    });
    widget.onScaleChanged?.call(_scale);
  }

  Offset _clampOffset(Offset offset, double scale) {
    return Offset(
      _clampAxis(offset.dx, widget.width * scale, widget.width),
      _clampAxis(offset.dy, widget.height * scale, widget.height),
    );
  }

  double _clampAxis(double offset, double content, double viewport) {
    if (content <= viewport + 0.01) return (viewport - content) / 2;
    return offset.clamp(viewport - content, 0.0);
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!HardwareKeyboard.instance.isControlPressed) return;
    // 注册后滚轮事件由本组件消费，不再触发页面的纵向滚动。
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      final factor = math.pow(
        1.2,
        scroll.scrollDelta.dy > 0 ? -1 : 1,
      ).toDouble();
      final scale = (_scale * factor).clamp(1.0, widget.maxScale);
      final anchor = (scroll.localPosition - _offset) / _scale;
      _anchor = anchor;
      _applyTransform(scroll.localPosition, scale);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerUp,
      onPointerSignal: _handlePointerSignal,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: ClipRect(
          child: Transform.translate(
            offset: _offset,
            child: Transform.scale(
              scale: _scale,
              alignment: Alignment.topLeft,
              child: widget.builder(!_suppressInput),
            ),
          ),
        ),
      ),
    );
  }
}
