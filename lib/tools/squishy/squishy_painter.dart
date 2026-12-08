import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/squishy/squishy_mask.dart';
import '../../core/squishy/squishy_mesh.dart';
import '../../core/squishy/squishy_paint.dart';

/// 涂抹阶段：原图 + 半透明红色选区。
class SquishySelectionPainter extends CustomPainter {
  SquishySelectionPainter({
    required this.image,
    required this.mask,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final ui.Image image;
  final SquishyMask mask;

  @override
  void paint(Canvas canvas, Size size) {
    final source = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas.drawImageRect(
      image,
      source,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    paintSquishyStrokes(canvas, mask, size);
  }

  @override
  bool shouldRepaint(covariant SquishySelectionPainter oldDelegate) {
    return oldDelegate.image != image || oldDelegate.mask != mask;
  }
}

/// 捏压阶段：把图片贴到变形后的三角网格上。
class SquishyMeshPainter extends CustomPainter {
  SquishyMeshPainter({
    required this.mesh,
    required this.shader,
    required this.textureCoordinates,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final SquishyMesh mesh;
  final ui.Shader shader;
  final Float32List textureCoordinates;

  @override
  void paint(Canvas canvas, Size size) {
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      mesh.positions,
      textureCoordinates: textureCoordinates,
      indices: mesh.indices,
    );
    canvas.drawVertices(
      vertices,
      ui.BlendMode.srcOver,
      Paint()..shader = shader,
    );
    vertices.dispose();
  }

  @override
  bool shouldRepaint(covariant SquishyMeshPainter oldDelegate) {
    return oldDelegate.mesh != mesh || oldDelegate.shader != shader;
  }
}
