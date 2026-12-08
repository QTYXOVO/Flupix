import 'dart:math' as math;
import 'dart:ui';

/// 一笔涂抹。
class SquishyStroke {
  SquishyStroke({required this.radius}) : points = <Offset>[];

  /// 归一化坐标（0~1，相对图片显示区域）。
  final List<Offset> points;

  /// 笔刷半径，归一化到显示区域的短边。
  final double radius;
}

/// 用户涂出的「可捏区域」。
///
/// 所有坐标都归一化到图片显示区域，因此窗口尺寸变化或切换原图分辨率时
/// 选区仍然对得上。
class SquishyMask {
  final List<SquishyStroke> _strokes = <SquishyStroke>[];
  SquishyStroke? _active;

  List<SquishyStroke> get strokes => List<SquishyStroke>.unmodifiable(_strokes);

  bool get isEmpty => _strokes.isEmpty;

  bool get isNotEmpty => _strokes.isNotEmpty;

  void begin(Offset uv, double radius) {
    final stroke = SquishyStroke(radius: radius)..points.add(uv);
    _active = stroke;
    _strokes.add(stroke);
  }

  void extend(Offset uv) {
    final stroke = _active;
    if (stroke == null) return;
    final last = stroke.points.last;
    final dx = uv.dx - last.dx;
    final dy = uv.dy - last.dy;
    // 归一化坐标下 0.0015 约等于千像素级画面里的 1~2 像素，避免堆点。
    if (dx * dx + dy * dy < 2.25e-6) return;
    stroke.points.add(uv);
  }

  void end() => _active = null;

  void undo() {
    if (_active != null || _strokes.isEmpty) return;
    _strokes.removeLast();
  }

  void clear() {
    _active = null;
    _strokes.clear();
  }

  /// 判断归一化坐标 [uv] 是否落在涂过的区域里。
  bool contains(Offset uv, Size size) {
    if (_strokes.isEmpty) return false;
    final shortSide = math.min(size.width, size.height);
    final x = uv.dx * size.width;
    final y = uv.dy * size.height;

    for (final stroke in _strokes) {
      final points = stroke.points;
      if (points.isEmpty) continue;
      final radius = stroke.radius * shortSide;
      var lastX = points.first.dx * size.width;
      var lastY = points.first.dy * size.height;
      if (_distanceSquared(lastX, lastY, x, y) <= radius * radius) return true;
      for (var i = 1; i < points.length; i++) {
        final nextX = points[i].dx * size.width;
        final nextY = points[i].dy * size.height;
        if (_segmentDistanceSquared(lastX, lastY, nextX, nextY, x, y) <=
            radius * radius) {
          return true;
        }
        lastX = nextX;
        lastY = nextY;
      }
    }
    return false;
  }
}

double _distanceSquared(double ax, double ay, double bx, double by) {
  final dx = ax - bx;
  final dy = ay - by;
  return dx * dx + dy * dy;
}

double _segmentDistanceSquared(
  double ax,
  double ay,
  double bx,
  double by,
  double px,
  double py,
) {
  final abx = bx - ax;
  final aby = by - ay;
  final lengthSquared = abx * abx + aby * aby;
  if (lengthSquared <= 1e-9) return _distanceSquared(ax, ay, px, py);
  var t = ((px - ax) * abx + (py - ay) * aby) / lengthSquared;
  t = t.clamp(0.0, 1.0);
  return _distanceSquared(ax + abx * t, ay + aby * t, px, py);
}
