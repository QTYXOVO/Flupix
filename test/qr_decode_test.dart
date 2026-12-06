import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flupix/core/qr/qr_decode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// 用 qr_flutter 渲染一张二维码 PNG，模拟用户选择的图片。
Future<Uint8List> _qrPng(String content, {int side = 600}) async {
  final painter = QrPainter(
    data: content,
    version: QrVersions.auto,
    gapless: true,
  );
  final size = side.toDouble();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size, size),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  painter.paint(canvas, ui.Size.square(size));
  final picture = recorder.endRecording();
  final image = await picture.toImage(side, side);
  picture.dispose();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// 把二维码 PNG 还原为紧凑的 RGBA 像素。
Future<(Uint8List, int, int)> _rgbaOf(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final codec = await descriptor.instantiateCodec();
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final width = frame.image.width;
  final height = frame.image.height;
  final rgba = data!.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  frame.image.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return (rgba, width, height);
}

void main() {
  testWidgets('从图片字节中解码二维码', (tester) async {
    await tester.runAsync(() async {
      final bytes = await _qrPng('https://flutter.dev');
      expect(await decodeQrFromImageBytes(bytes), 'https://flutter.dev');
    });
  });

  testWidgets('常驻 worker 从 Y 平面解码二维码', (tester) async {
    await tester.runAsync(() async {
      final png = await _qrPng('https://flutter.dev/worker');
      final (rgba, width, height) = await _rgbaOf(png);
      final luma = lumaFromRgba(rgba, width, height);
      final worker = await QrFrameDecodeWorker.spawn();
      try {
        final text = await worker.decodeFrame(
          luma.buffer.asUint8List(luma.offsetInBytes, luma.lengthInBytes),
          width: width,
          height: height,
          rowStride: width,
        );
        expect(text, 'https://flutter.dev/worker');
      } finally {
        worker.dispose();
      }
    });
  });

  test('按行跨度提取 Y 平面中的灰度', () {
    // 2x2 图像，行跨度 3，最后一列为无效填充。
    final plane = Uint8List.fromList([10, 20, 99, 30, 40, 99]);
    final luma = lumaFromYPlane(
      plane,
      width: 2,
      height: 2,
      rowStride: 3,
    );
    expect(luma, [10, 20, 30, 40]);
  });

  test('灰度图中没有二维码时返回 null', () {
    const side = 64;
    expect(decodeQrFromLuma(Int8List(side * side), side, side), isNull);
  });

  test('BGRA 与 RGBA 通道顺序都能得到相同灰度', () {
    // 纯红：B=0,G=0,R=255,255。
    final bgra = Uint8List.fromList([0, 0, 255, 255]);
    final rgba = Uint8List.fromList([255, 0, 0, 255]);
    final expected = lumaFromBgra(bgra, width: 1, height: 1, rowStride: 4);
    final actual = lumaFromBgra(
      rgba,
      width: 1,
      height: 1,
      rowStride: 4,
      rgba: true,
    );
    expect(actual, expected);
  });

  test('透明像素按白底合成', () {
    // 预乘 alpha 下全透明像素为 0，合成白底后应视为白色。
    final transparent = Uint8List.fromList([0, 0, 0, 0]);
    final luma = lumaFromRgba(transparent, 1, 1);
    expect(
      luma.buffer.asUint8List(luma.offsetInBytes, luma.lengthInBytes),
      [255],
    );
  });
}
