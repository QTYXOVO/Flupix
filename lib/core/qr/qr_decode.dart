import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:zxing2/qrcode.dart';
import '../error_log.dart';

/// 图片本身无法解码（格式损坏或不受支持）时抛出。
class QrImageDecodeException implements Exception {
  const QrImageDecodeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 从图片字节中识别二维码，返回文本；图片可读但没有二维码时返回 null。
///
/// 较大的图片会先等比缩小到长边 1600 像素以内，兼顾速度与识别率。
Future<String?> decodeQrFromImageBytes(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    const maxSide = 1600;
    int? targetWidth;
    int? targetHeight;
    if (descriptor.width >= descriptor.height &&
        descriptor.width > maxSide) {
      targetWidth = maxSide;
    } else if (descriptor.height > descriptor.width &&
        descriptor.height > maxSide) {
      targetHeight = maxSide;
    }
    codec = await descriptor.instantiateCodec(
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    final frame = await codec.getNextFrame();
    image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      throw const QrImageDecodeException('raw pixel data unavailable');
    }
    final rgba = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final width = image.width;
    final height = image.height;
    final luma = lumaFromRgba(rgba, width, height);
    return await Isolate.run(() => decodeQrFromLuma(luma, width, height));
  } on QrImageDecodeException {
    rethrow;
  } catch (error, stack) {
    ErrorLog.instance.reportHandled(error, stack);
    throw QrImageDecodeException('$error');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// 从紧凑排布的灰度像素（每像素一字节）中识别二维码。
String? decodeQrFromLuma(Int8List luma, int width, int height) {
  if (width <= 0 || height <= 0 || luma.length < width * height) return null;
  final source = RGBLuminanceSource.crop(
    luma,
    width,
    height,
    0,
    0,
    width,
    height,
  );
  // 常规黑底白码之外，也兼容深色背景上的反色二维码。
  return _decode(source) ?? _decode(InvertedLuminanceSource(source));
}

/// 将 RGBA 像素转换为灰度。
///
/// [ui.ImageByteFormat.rawRgba] 是预乘 alpha 的，这里按白底合成，
/// 避免透明背景的二维码被当成纯黑而无法识别。
Int8List lumaFromRgba(Uint8List rgba, int width, int height) {
  final count = width * height;
  final luma = Int8List(count);
  final limit = rgba.length;
  for (var i = 0, offset = 0; i < count; i++, offset += 4) {
    if (offset + 3 >= limit) break;
    final over = 255 - rgba[offset + 3];
    luma[i] = _luminance(
      rgba[offset] + over,
      rgba[offset + 1] + over,
      rgba[offset + 2] + over,
    );
  }
  return luma;
}

/// 将相机 YUV 帧的 Y 平面转换为紧凑灰度像素。
///
/// 部分设备的行跨度或像素跨度带有对齐填充，这里按跨度取值。
Int8List lumaFromYPlane(
  Uint8List plane, {
  required int width,
  required int height,
  required int rowStride,
  int pixelStride = 1,
}) {
  if (pixelStride == 1 &&
      rowStride == width &&
      plane.length >= width * height) {
    return plane.buffer.asInt8List(plane.offsetInBytes, width * height);
  }
  final luma = Int8List(width * height);
  for (var y = 0; y < height; y++) {
    final rowStart = y * rowStride;
    final outStart = y * width;
    for (var x = 0; x < width; x++) {
      final index = rowStart + x * pixelStride;
      if (index >= plane.length) return luma;
      luma[outStart + x] = plane[index];
    }
  }
  return luma;
}

/// 将相机 BGRA/RGBA 帧转换为紧凑灰度像素。
///
/// [rgba] 为 true 时按 RGBA 顺序取色，否则按 BGRA。部分桌面平台会输出 RGBA。
Int8List lumaFromBgra(
  Uint8List bgra, {
  required int width,
  required int height,
  required int rowStride,
  bool rgba = false,
}) {
  final luma = Int8List(width * height);
  final redIndex = rgba ? 0 : 2;
  final blueIndex = rgba ? 2 : 0;
  for (var y = 0; y < height; y++) {
    var offset = y * rowStride;
    final outStart = y * width;
    for (var x = 0; x < width; x++, offset += 4) {
      if (offset + 2 >= bgra.length) return luma;
      luma[outStart + x] = _luminance(
        bgra[offset + redIndex],
        bgra[offset + 1],
        bgra[offset + blueIndex],
      );
    }
  }
  return luma;
}

/// 常驻解码 isolate，供相机连续扫描复用。
///
/// 每帧只把原始像素交给后台 isolate，由后台完成灰度转换与识别，
/// 避免在 UI 线程做全分辨率像素运算，也避免每帧新建 isolate。
class QrFrameDecodeWorker {
  QrFrameDecodeWorker._(this._isolate, this._requests, this._replies);

  final Isolate _isolate;
  final SendPort _requests;
  final ReceivePort _replies;
  final Map<int, Completer<String?>> _pending = {};
  int _nextId = 0;
  bool _disposed = false;

  static Future<QrFrameDecodeWorker> spawn() async {
    final handshake = ReceivePort();
    final isolate = await Isolate.spawn(
      _decodeWorkerMain,
      handshake.sendPort,
    );
    try {
      // 后台 isolate 先回传自己的请求端口，之后所有帧都发往该端口。
      final requests = (await handshake.first.timeout(
        const Duration(seconds: 5),
      )) as SendPort;
      final replies = ReceivePort();
      final worker = QrFrameDecodeWorker._(isolate, requests, replies);
      replies.listen(worker._handleReply);
      return worker;
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      isolate.kill(priority: Isolate.immediate);
      rethrow;
    } finally {
      handshake.close();
    }
  }

  /// 解码一帧相机图像；[color] 为 true 时按 [rgba] 对应的字节序读取。
  Future<String?> decodeFrame(
    Uint8List bytes, {
    required int width,
    required int height,
    required int rowStride,
    int pixelStride = 1,
    bool color = false,
    bool rgba = false,
  }) {
    if (_disposed) return Future<String?>.value();
    final id = _nextId++;
    final completer = Completer<String?>();
    _pending[id] = completer;
    _requests.send(<Object?>[
      id,
      TransferableTypedData.fromList([bytes]),
      width,
      height,
      rowStride,
      pixelStride,
      color,
      rgba,
      _replies.sendPort,
    ]);
    return completer.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.complete(null);
    }
    _pending.clear();
    _replies.close();
    _isolate.kill(priority: Isolate.immediate);
  }

  void _handleReply(Object? message) {
    if (message is! List<Object?> || message.length < 2) return;
    final id = message[0];
    if (id is! int) return;
    if (message.length > 2 && message[2] is String) {
      ErrorLog.instance.record(
        ErrorLogSource.handled,
        message[2] as String,
        level: ErrorLogLevel.warning,
        stack: message.length > 3 && message[3] is String
            ? message[3] as String
            : null,
      );
    }
    final completer = _pending.remove(id);
    if (completer != null && !completer.isCompleted) {
      completer.complete(message[1] as String?);
    }
  }
}

void _decodeWorkerMain(SendPort replyTo) {
  final requests = ReceivePort();
  replyTo.send(requests.sendPort);
  requests.listen((Object? message) {
    if (message is! List<Object?> || message.length < 9) return;
    final id = message[0] as int;
    final reply = message[8] as SendPort;
    try {
      final bytes = (message[1] as TransferableTypedData)
          .materialize()
          .asUint8List();
      final width = message[2] as int;
      final height = message[3] as int;
      final rowStride = message[4] as int;
      final pixelStride = message[5] as int;
      final color = message[6] as bool;
      final rgba = message[7] as bool;
      final luma = color
          ? lumaFromBgra(
              bytes,
              width: width,
              height: height,
              rowStride: rowStride,
              rgba: rgba,
            )
          : lumaFromYPlane(
              bytes,
              width: width,
              height: height,
              rowStride: rowStride,
              pixelStride: pixelStride,
            );
      reply.send(<Object?>[id, decodeQrFromLuma(luma, width, height)]);
    } catch (error, stack) {
      // 后台 isolate 里的 ErrorLog 与界面读取的不是同一个实例，
      // 这里把错误文本回传，由主 isolate 统一记录。
      reply.send(<Object?>[id, null, '$error', stack.toString()]);
    }
  });
}

String? _decode(LuminanceSource source) {
  try {
    final bitmap = BinaryBitmap(HybridBinarizer(source));
    final hints = DecodeHints()..put(DecodeHintType.tryHarder);
    return QRCodeReader().decode(bitmap, hints: hints).text;
  } on ReaderException {
    // 画面里没有可识别的码属于正常情况，逐帧记录只会淹没真正的异常。
    return null;
  }
}

int _luminance(int r, int g, int b) => (r * 299 + g * 587 + b * 114) ~/ 1000;
