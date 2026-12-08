import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// 果冻弹簧网格。
///
/// 把一块矩形显示区域切成规则的三角网格：每个顶点通过阻尼弹簧与自己的
/// 原始位置相连，同时与上下左右邻点软耦合。按住红色区域拖动时，手指附近的
/// 顶点被钉在目标位置（越靠近手指权重越高），松手后所有顶点在弹簧作用下
/// 回弹并产生余震，形成「Q 弹」的手感。
///
/// 该类只做纯数学计算，不依赖 Widget，坐标使用画布局部坐标。
class SquishyMesh {
  SquishyMesh._({
    required this.width,
    required this.height,
    required this.columns,
    required this.rows,
    required this.rest,
    required this.positions,
    required this.velocities,
    required this.pins,
    required this.indices,
  });

  /// 按显示区域大小生成网格，单元格约等于短边 1/30，保证拉伸时足够顺滑。
  factory SquishyMesh({required Size size, double? cellSize}) {
    assert(size.width > 0 && size.height > 0);
    final shortSide = math.min(size.width, size.height);
    final cell = cellSize ?? math.max(8.0, shortSide / 30);
    final columns = (size.width / cell).round().clamp(6, 120);
    final rows = (size.height / cell).round().clamp(6, 120);
    final vertexCount = (columns + 1) * (rows + 1);

    final rest = Float32List(vertexCount * 2);
    for (var row = 0; row <= rows; row++) {
      for (var col = 0; col <= columns; col++) {
        final i = (row * (columns + 1) + col) * 2;
        rest[i] = size.width * col / columns;
        rest[i + 1] = size.height * row / rows;
      }
    }

    final indices = Uint16List(columns * rows * 6);
    var cursor = 0;
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        final topLeft = row * (columns + 1) + col;
        final topRight = topLeft + 1;
        final bottomLeft = topLeft + columns + 1;
        final bottomRight = bottomLeft + 1;
        indices[cursor++] = topLeft;
        indices[cursor++] = bottomLeft;
        indices[cursor++] = topRight;
        indices[cursor++] = topRight;
        indices[cursor++] = bottomLeft;
        indices[cursor++] = bottomRight;
      }
    }

    return SquishyMesh._(
      width: size.width,
      height: size.height,
      columns: columns,
      rows: rows,
      rest: rest,
      positions: Float32List.fromList(rest),
      velocities: Float32List(vertexCount * 2),
      pins: Float32List(vertexCount),
      indices: indices,
    );
  }

  final double width;
  final double height;
  final int columns;
  final int rows;

  /// 顶点原始位置（交错存储 x,y）。
  final Float32List rest;

  /// 顶点当前位置（交错存储 x,y），供 [Vertices.raw] 直接使用。
  final Float32List positions;

  /// 顶点速度（像素/秒，交错存储）。
  final Float32List velocities;

  /// 顶点被钉住的权重，0 表示自由，越接近 1 越贴合手指。
  final Float32List pins;

  /// 三角面片索引。
  final Uint16List indices;

  /// 回弹刚度，越大回得越快。
  double stiffness = 200;

  /// 速度阻尼，越小晃动越久。
  double damping = 6.4;

  /// 邻点耦合强度，负责把手感波纹传出去。
  double coupling = 1000;

  /// 允许的最大速度，避免极端拖动导致网格飞散。
  double maxVelocity = 4200;

  double _grabX = 0;
  double _grabY = 0;

  int get vertexCount => pins.length;

  bool get isGrabbing => _grabbing;
  bool _grabbing = false;

  /// 手指按住某点，[offset] 为相对按下位置的累计拖动量。
  /// [radius] 为影响半径，按住区域内权重由中心向边缘平滑衰减。
  void grab({
    required Offset origin,
    required Offset offset,
    required double radius,
  }) {
    _grabbing = true;
    _grabX = offset.dx;
    _grabY = offset.dy;
    final r = math.max(1.0, radius);
    final originX = origin.dx;
    final originY = origin.dy;
    for (var i = 0; i < pins.length; i++) {
      final dx = rest[i * 2] - originX;
      final dy = rest[i * 2 + 1] - originY;
      final distance = math.sqrt(dx * dx + dy * dy);
      final t = distance / r;
      if (t >= 1) {
        pins[i] = 0;
        continue;
      }
      final falloff = 1 - t * t;
      pins[i] = falloff * falloff;
    }
  }

  /// 松手：解除钉住，让弹簧带着余速自然回弹。
  void release() {
    _grabbing = false;
    _grabX = 0;
    _grabY = 0;
    pins.fillRange(0, pins.length, 0);
  }

  /// 立即回到原始形状。
  void reset() {
    _grabbing = false;
    _grabX = 0;
    _grabY = 0;
    pins.fillRange(0, pins.length, 0);
    positions.setAll(0, rest);
    velocities.fillRange(0, velocities.length, 0);
  }

  /// 是否已经完全静止。
  bool get isSettled {
    for (var i = 0; i < positions.length; i += 2) {
      final dx = positions[i] - rest[i];
      final dy = positions[i + 1] - rest[i + 1];
      if (dx * dx + dy * dy > 0.16) return false;
      final vx = velocities[i];
      final vy = velocities[i + 1];
      if (vx * vx + vy * vy > 144) return false;
    }
    return true;
  }

  /// 推进 [dt] 秒的物理模拟，内部按固定小步长细分以保证稳定。
  void step(double dt) {
    if (dt <= 0) return;
    const maxSubStep = 1 / 240;
    final substeps = (dt / maxSubStep).ceil().clamp(1, 16);
    final h = dt / substeps;
    for (var i = 0; i < substeps; i++) {
      _integrate(h);
    }
  }

  void _integrate(double h) {
    final cols = columns;
    final count = pins.length;
    final maxSpeedSquared = maxVelocity * maxVelocity;
    final stride = (cols + 1) * 2;

    for (var i = 0; i < count; i++) {
      final j = i * 2;
      final pin = pins[i];

      if (pin > 0) {
        final targetX = rest[j] + _grabX * pin;
        final targetY = rest[j + 1] + _grabY * pin;
        var vx = (targetX - positions[j]) / h;
        var vy = (targetY - positions[j + 1]) / h;
        final speedSquared = vx * vx + vy * vy;
        if (speedSquared > maxSpeedSquared) {
          final scale = maxVelocity / math.sqrt(speedSquared);
          vx *= scale;
          vy *= scale;
        }
        velocities[j] = vx;
        velocities[j + 1] = vy;
        positions[j] = targetX;
        positions[j + 1] = targetY;
        continue;
      }

      // 邻点平均位置：缺失的方向用镜像虚拟点补齐（自由边界），
      // 否则静止时边缘也会被持续往内拉，永远回不到原位。
      final col = i % (cols + 1);
      final px = positions[j];
      final py = positions[j + 1];
      final hasLeft = col > 0;
      final hasRight = col < cols;
      final hasUp = i >= cols + 1;
      final hasDown = i + cols + 1 < count;

      var neighborX = 0.0;
      var neighborY = 0.0;

      if (hasLeft) {
        neighborX += positions[j - 2];
        neighborY += positions[j - 1];
      } else if (hasRight) {
        neighborX += 2 * px - positions[j + 2];
        neighborY += 2 * py - positions[j + 3];
      } else {
        neighborX += px;
        neighborY += py;
      }

      if (hasRight) {
        neighborX += positions[j + 2];
        neighborY += positions[j + 3];
      } else if (hasLeft) {
        neighborX += 2 * px - positions[j - 2];
        neighborY += 2 * py - positions[j - 1];
      } else {
        neighborX += px;
        neighborY += py;
      }

      if (hasUp) {
        neighborX += positions[j - stride];
        neighborY += positions[j - stride + 1];
      } else if (hasDown) {
        neighborX += 2 * px - positions[j + stride];
        neighborY += 2 * py - positions[j + stride + 1];
      } else {
        neighborX += px;
        neighborY += py;
      }

      if (hasDown) {
        neighborX += positions[j + stride];
        neighborY += positions[j + stride + 1];
      } else if (hasUp) {
        neighborX += 2 * px - positions[j - stride];
        neighborY += 2 * py - positions[j - stride + 1];
      } else {
        neighborX += px;
        neighborY += py;
      }

      final averageX = neighborX / 4;
      final averageY = neighborY / 4;

      final ax =
          -stiffness * (positions[j] - rest[j]) -
          damping * velocities[j] +
          coupling * (averageX - positions[j]);
      final ay =
          -stiffness * (positions[j + 1] - rest[j + 1]) -
          damping * velocities[j + 1] +
          coupling * (averageY - positions[j + 1]);

      var vx = velocities[j] + ax * h;
      var vy = velocities[j + 1] + ay * h;
      final speedSquared = vx * vx + vy * vy;
      if (speedSquared > maxSpeedSquared) {
        final scale = maxVelocity / math.sqrt(speedSquared);
        vx *= scale;
        vy *= scale;
      }
      velocities[j] = vx;
      velocities[j + 1] = vy;
      positions[j] += vx * h;
      positions[j + 1] += vy * h;
    }
  }
}
