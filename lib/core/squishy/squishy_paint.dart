import 'dart:math' as math;
import 'dart:ui' as ui;

import 'squishy_mask.dart';

/// 选区标记的红色。
const ui.Color kSquishyMarkColor = ui.Color(0xFFFF4757);

/// 把用户的涂抹画成半透明红色选区。
void paintSquishyStrokes(
  ui.Canvas canvas,
  SquishyMask mask,
  ui.Size size, {
  double opacity = 0.5,
}) {
  if (mask.isEmpty) return;
  final shortSide = math.min(size.width, size.height);
  final paint = ui.Paint()
    ..color = kSquishyMarkColor.withValues(alpha: opacity)
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round
    ..isAntiAlias = true;

  for (final stroke in mask.strokes) {
    final points = stroke.points;
    if (points.isEmpty) continue;
    final width = math.max(1.0, stroke.radius * 2 * shortSide);
    if (points.length == 1) {
      canvas.drawCircle(
        ui.Offset(points.first.dx * size.width, points.first.dy * size.height),
        width / 2,
        paint..style = ui.PaintingStyle.fill,
      );
      paint.style = ui.PaintingStyle.stroke;
      continue;
    }
    paint.strokeWidth = width;
    final path = ui.Path()
      ..moveTo(points.first.dx * size.width, points.first.dy * size.height);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx * size.width, points[i].dy * size.height);
    }
    canvas.drawPath(path, paint);
  }
}

/// 把红色选区烘焙进图片，得到「可捏」阶段的底图。
Future<ui.Image> composeSquishyImage({
  required ui.Image source,
  required SquishyMask mask,
}) async {
  final width = source.width.toDouble();
  final height = source.height.toDouble();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, width, height));
  canvas.drawImage(source, ui.Offset.zero, ui.Paint());
  paintSquishyStrokes(canvas, mask, ui.Size(width, height), opacity: 0.42);
  final picture = recorder.endRecording();
  final image = await picture.toImage(source.width, source.height);
  picture.dispose();
  return image;
}

/// 内置的默认插画：一只圆滚滚的粉色果冻猫，开箱即可捏。
Future<ui.Image> createDefaultSquishyArtwork() async {
  const double side = 720;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    const ui.Rect.fromLTWH(0, 0, side, side),
  );

  // 背景
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, side, side),
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset.zero,
        const ui.Offset(side, side),
        const [
          ui.Color(0xFFFFE9F2),
          ui.Color(0xFFE5F1FF),
          ui.Color(0xFFE9FBF4),
        ],
        const [0.0, 0.55, 1.0],
      ),
  );
  final bubble = ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(
    alpha: 0.38,
  );
  canvas.drawCircle(const ui.Offset(96, 108), 74, bubble);
  canvas.drawCircle(const ui.Offset(636, 92), 44, bubble);
  canvas.drawCircle(const ui.Offset(672, 566), 66, bubble);

  final sparklePaint = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
  _star(canvas, const ui.Offset(586, 150), 30, sparklePaint);
  _star(
    canvas,
    const ui.Offset(122, 214),
    18,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.8),
  );
  _star(
    canvas,
    const ui.Offset(620, 470),
    14,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.7),
  );

  // 地面阴影
  _ellipse(
    canvas,
    const ui.Offset(360, 646),
    330,
    58,
    ui.Paint()
      ..color = const ui.Color(0xFF7C6E86).withValues(alpha: 0.16)
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 18),
  );

  // 耳朵
  final earPaint = ui.Paint()
    ..shader = ui.Gradient.linear(
      const ui.Offset(240, 150),
      const ui.Offset(240, 330),
      const [ui.Color(0xFFFFC6DC), ui.Color(0xFFF7A5C6)],
    );
  _ellipse(canvas, const ui.Offset(238, 226), 152, 196, earPaint, -0.30);
  _ellipse(canvas, const ui.Offset(482, 226), 152, 196, earPaint, 0.30);
  final innerEar = ui.Paint()
    ..color = const ui.Color(0xFFFF93B8).withValues(alpha: 0.72);
  _ellipse(canvas, const ui.Offset(244, 232), 82, 112, innerEar, -0.30);
  _ellipse(canvas, const ui.Offset(476, 232), 82, 112, innerEar, 0.30);

  // 身体
  _ellipse(
    canvas,
    const ui.Offset(360, 432),
    474,
    430,
    ui.Paint()
      ..shader = ui.Gradient.linear(
        const ui.Offset(360, 218),
        const ui.Offset(360, 648),
        const [ui.Color(0xFFFFD3E4), ui.Color(0xFFFF8FBB)],
      ),
  );

  // 高光
  _ellipse(
    canvas,
    const ui.Offset(268, 330),
    168,
    112,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.52),
    -0.42,
  );
  canvas.drawCircle(
    const ui.Offset(330, 286),
    15,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.6),
  );

  // 脚
  final footPaint = ui.Paint()
    ..shader = ui.Gradient.linear(
      const ui.Offset(300, 610),
      const ui.Offset(300, 676),
      const [ui.Color(0xFFFFC0D8), ui.Color(0xFFFF9DC3)],
    );
  _ellipse(canvas, const ui.Offset(300, 634), 116, 62, footPaint, -0.16);
  _ellipse(canvas, const ui.Offset(420, 634), 116, 62, footPaint, 0.16);

  // 表情
  final eyePaint = ui.Paint()..color = const ui.Color(0xFF3B2B3C);
  _ellipse(canvas, const ui.Offset(303, 424), 42, 56, eyePaint);
  _ellipse(canvas, const ui.Offset(417, 424), 42, 56, eyePaint);
  final eyeHighlight = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
  canvas.drawCircle(const ui.Offset(294, 409), 9, eyeHighlight);
  canvas.drawCircle(const ui.Offset(408, 409), 9, eyeHighlight);
  canvas.drawCircle(
    const ui.Offset(313, 441),
    5,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.75),
  );
  canvas.drawCircle(
    const ui.Offset(427, 441),
    5,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.75),
  );

  // 腮红
  final blush = ui.Paint()
    ..color = const ui.Color(0xFFFF5C8A).withValues(alpha: 0.34)
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 10);
  _ellipse(canvas, const ui.Offset(246, 490), 92, 54, blush);
  _ellipse(canvas, const ui.Offset(474, 490), 92, 54, blush);

  // 嘴巴
  final mouth = ui.Path()
    ..moveTo(332, 486)
    ..quadraticBezierTo(360, 516, 388, 486);
  canvas.drawPath(
    mouth,
    ui.Paint()
      ..color = const ui.Color(0xFFD2406A)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = ui.StrokeCap.round
      ..isAntiAlias = true,
  );

  final picture = recorder.endRecording();
  final image = await picture.toImage(side.toInt(), side.toInt());
  picture.dispose();
  return image;
}

void _ellipse(
  ui.Canvas canvas,
  ui.Offset center,
  double width,
  double height,
  ui.Paint paint, [
  double rotation = 0,
]) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  if (rotation != 0) canvas.rotate(rotation);
  canvas.drawOval(
    ui.Rect.fromCenter(center: ui.Offset.zero, width: width, height: height),
    paint,
  );
  canvas.restore();
}

void _star(ui.Canvas canvas, ui.Offset center, double radius, ui.Paint paint) {
  final r = radius * 0.2;
  final path = ui.Path()
    ..moveTo(center.dx, center.dy - radius)
    ..quadraticBezierTo(center.dx + r, center.dy - r, center.dx + radius, center.dy)
    ..quadraticBezierTo(center.dx + r, center.dy + r, center.dx, center.dy + radius)
    ..quadraticBezierTo(center.dx - r, center.dy + r, center.dx - radius, center.dy)
    ..quadraticBezierTo(center.dx - r, center.dy - r, center.dx, center.dy - radius)
    ..close();
  canvas.drawPath(path, paint);
}
