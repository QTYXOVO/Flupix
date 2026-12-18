import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// 单帧 GIF 图像：RGBA 像素需与画布尺寸严格一致。
class GifFrame {
  const GifFrame({
    required this.rgba,
    required this.width,
    required this.height,
    this.delayMs = 200,
  });

  final Uint8List rgba;
  final int width;
  final int height;

  /// 该帧的停留时间（毫秒）。
  final int delayMs;
}

/// 纯 Dart 实现的 GIF89a 编码器。
///
/// 每帧独立做中位切分量化（最多 256 色），RGBA 中的透明像素会写入
/// GIF 的透明索引，不依赖任何原生图像库。
abstract final class GifEncoder {
  /// GIF 调色板最多 256 色。
  static const int _maxColors = 256;

  /// 写入文件头、逻辑屏幕描述符，以及可选的循环播放扩展。
  ///
  /// [loopCount] 为 null 时不写入循环扩展（只播放一次）；0 表示无限循环。
  static Uint8List begin({
    required int width,
    required int height,
    int? loopCount,
  }) {
    final out = BytesBuilder(copy: false);
    out.add(const [0x47, 0x49, 0x46, 0x38, 0x39, 0x61]); // GIF89a
    _writeUint16(out, width);
    _writeUint16(out, height);
    // 无全局调色板，颜色分辨率 8 位，背景色索引与像素宽高比均为 0。
    out.addByte(0x70);
    out.addByte(0);
    out.addByte(0);
    if (loopCount != null) {
      out.add(const [0x21, 0xFF, 0x0B]);
      out.add(const [
        0x4E,
        0x45,
        0x54,
        0x53,
        0x43,
        0x41,
        0x50,
        0x45,
        0x32,
        0x2E,
        0x30,
      ]); // NETSCAPE2.0
      out.add(const [0x03, 0x01]);
      _writeUint16(out, loopCount.clamp(0, 0xFFFF));
      out.addByte(0);
    }
    return out.takeBytes();
  }

  /// GIF 文件结束符。
  static Uint8List trailer() => Uint8List.fromList(const [0x3B]);

  /// 编码一帧（含图形控制扩展、图像描述符、局部调色板与 LZW 数据）。
  static Uint8List encodeFrame({
    required Uint8List rgba,
    required int width,
    required int height,
    required int delayMs,
  }) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('GIF 尺寸必须为正数：$width × $height');
    }
    if (rgba.length != width * height * 4) {
      throw ArgumentError(
        'RGBA 长度与尺寸不匹配：期望 ${width * height * 4}，实际 ${rgba.length}',
      );
    }

    final quantized = _quantize(rgba, width * height);

    final out = BytesBuilder(copy: false);
    // 图形控制扩展：透明帧使用「恢复背景」以确保帧间不残留旧像素。
    final disposal = quantized.transparentIndex >= 0 ? 2 : 1;
    out.add(const [0x21, 0xF9, 0x04]);
    out.addByte(
      (disposal << 2) | (quantized.transparentIndex >= 0 ? 0x01 : 0x00),
    );
    _writeUint16(out, math.max(1, math.min(0xFFFF, (delayMs / 10).round())));
    out.addByte(
      quantized.transparentIndex >= 0 ? quantized.transparentIndex : 0,
    );
    out.addByte(0);

    // 图像描述符。
    out.addByte(0x2C);
    _writeUint16(out, 0);
    _writeUint16(out, 0);
    _writeUint16(out, width);
    _writeUint16(out, height);
    out.addByte(0x80 | (quantized.tableBits - 1));
    out.add(quantized.table);

    out.addByte(quantized.minCodeSize);
    out.add(_lzwEncode(quantized.indices, quantized.minCodeSize));
    return out.takeBytes();
  }

  /// 把多帧编码为完整的 GIF 文件。
  static Uint8List encode({required List<GifFrame> frames, int? loopCount}) {
    if (frames.isEmpty) {
      throw ArgumentError.value(frames, 'frames', '至少需要一帧');
    }
    final width = frames.first.width;
    final height = frames.first.height;
    final out = BytesBuilder(copy: false);
    out.add(begin(width: width, height: height, loopCount: loopCount));
    for (final frame in frames) {
      if (frame.width != width || frame.height != height) {
        throw ArgumentError('所有帧必须使用相同尺寸');
      }
      out.add(
        encodeFrame(
          rgba: frame.rgba,
          width: width,
          height: height,
          delayMs: frame.delayMs,
        ),
      );
    }
    out.add(trailer());
    return out.takeBytes();
  }

  // ------------------------------------------------------------------ 量化

  static _QuantizedFrame _quantize(Uint8List rgba, int pixelCount) {
    // 5 位/通道的直方图，权重颜色和便于求平均。
    final histogram = Int32List(32768 * 4);
    var hasTransparent = false;
    for (var i = 0; i < pixelCount; i++) {
      final offset = i * 4;
      if (rgba[offset + 3] < 128) {
        hasTransparent = true;
        continue;
      }
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      final slot = ((((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)) * 4);
      histogram[slot] += 1;
      histogram[slot + 1] += r;
      histogram[slot + 2] += g;
      histogram[slot + 3] += b;
    }

    final target = hasTransparent ? _maxColors - 1 : _maxColors;
    final palette = _paletteColors(histogram, target);

    if (palette.isEmpty) {
      // 整帧全透明。
      return _QuantizedFrame(
        indices: Uint8List(pixelCount),
        table: Uint8List(6),
        tableBits: 1,
        minCodeSize: 2,
        transparentIndex: 0,
      );
    }

    final paletteLength = palette.length ~/ 3;
    final transparentIndex = hasTransparent ? paletteLength : -1;

    // 32768 个色格预先计算最近调色板色，逐像素映射时只做查表。
    final lookup = Uint8List(32768);
    for (var bin = 0; bin < 32768; bin++) {
      final r = ((bin >> 10) & 31) << 3 | 4;
      final g = ((bin >> 5) & 31) << 3 | 4;
      final b = (bin & 31) << 3 | 4;
      lookup[bin] = _nearest(palette, r, g, b);
    }

    final indices = Uint8List(pixelCount);
    for (var i = 0; i < pixelCount; i++) {
      final offset = i * 4;
      if (hasTransparent && rgba[offset + 3] < 128) {
        indices[i] = transparentIndex;
        continue;
      }
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      indices[i] = lookup[((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)];
    }

    final entries = paletteLength + (hasTransparent ? 1 : 0);
    final tableSize = _tableSizeFor(entries);
    final table = Uint8List(tableSize * 3);
    table.setRange(0, palette.length, palette);
    final tableBits = tableSize.bitLength - 1;

    return _QuantizedFrame(
      indices: indices,
      table: table,
      tableBits: tableBits,
      minCodeSize: math.max(2, tableBits),
      transparentIndex: transparentIndex,
    );
  }

  /// 中位切分量化，返回 RGB 三元组平铺的调色板。
  static Uint8List _paletteColors(Int32List histogram, int maxColors) {
    final bins = <int>[];
    for (var bin = 0; bin < 32768; bin++) {
      if (histogram[bin * 4] > 0) bins.add(bin);
    }
    if (bins.isEmpty) return Uint8List(0);

    if (bins.length <= maxColors) {
      final palette = Uint8List(bins.length * 3);
      for (var i = 0; i < bins.length; i++) {
        final slot = bins[i] * 4;
        final count = histogram[slot];
        palette[i * 3] = histogram[slot + 1] ~/ count;
        palette[i * 3 + 1] = histogram[slot + 2] ~/ count;
        palette[i * 3 + 2] = histogram[slot + 3] ~/ count;
      }
      return palette;
    }

    final boxes = <List<int>>[bins];
    while (boxes.length < maxColors) {
      var best = -1;
      var bestSpan = 0;
      for (var i = 0; i < boxes.length; i++) {
        final span = _boxSpan(boxes[i]);
        if (span > bestSpan) {
          bestSpan = span;
          best = i;
        }
      }
      if (best < 0) break;
      final split = _splitBox(boxes[best], histogram);
      if (split == null) break;
      boxes[best] = split.$1;
      boxes.add(split.$2);
    }

    final palette = Uint8List(boxes.length * 3);
    for (var i = 0; i < boxes.length; i++) {
      var total = 0;
      var r = 0;
      var g = 0;
      var b = 0;
      for (final bin in boxes[i]) {
        final slot = bin * 4;
        final count = histogram[slot];
        total += count;
        r += histogram[slot + 1];
        g += histogram[slot + 2];
        b += histogram[slot + 3];
      }
      palette[i * 3] = r ~/ total;
      palette[i * 3 + 1] = g ~/ total;
      palette[i * 3 + 2] = b ~/ total;
    }
    return palette;
  }

  static int _boxSpan(List<int> bins) {
    var span = 0;
    for (var channel = 0; channel < 3; channel++) {
      var min = 31;
      var max = 0;
      for (final bin in bins) {
        final value = _binChannel(bin, channel);
        if (value < min) min = value;
        if (value > max) max = value;
      }
      if (max - min > span) span = max - min;
    }
    return span;
  }

  static (List<int>, List<int>)? _splitBox(
    List<int> bins,
    Int32List histogram,
  ) {
    var channel = 0;
    var span = -1;
    for (var c = 0; c < 3; c++) {
      var min = 31;
      var max = 0;
      for (final bin in bins) {
        final value = _binChannel(bin, c);
        if (value < min) min = value;
        if (value > max) max = value;
      }
      if (max - min > span) {
        span = max - min;
        channel = c;
      }
    }
    if (span <= 0) return null;

    bins.sort(
      (a, b) => _binChannel(a, channel).compareTo(_binChannel(b, channel)),
    );
    var total = 0;
    for (final bin in bins) {
      total += histogram[bin * 4];
    }
    var accumulated = 0;
    var index = 0;
    for (var i = 0; i < bins.length - 1; i++) {
      accumulated += histogram[bins[i] * 4];
      if (accumulated * 2 >= total) {
        index = i + 1;
        break;
      }
    }
    if (index <= 0) index = 1;
    if (index >= bins.length) index = bins.length - 1;
    return (bins.sublist(0, index), bins.sublist(index));
  }

  static int _binChannel(int bin, int channel) {
    return switch (channel) {
      0 => (bin >> 10) & 31,
      1 => (bin >> 5) & 31,
      _ => bin & 31,
    };
  }

  static int _nearest(Uint8List palette, int r, int g, int b) {
    var best = 0;
    var bestDistance = 1 << 30;
    for (var i = 0; i < palette.length; i += 3) {
      final dr = r - palette[i];
      final dg = g - palette[i + 1];
      final db = b - palette[i + 2];
      // 人眼对绿色更敏感，按 2:4:3 加权。
      final distance = dr * dr * 2 + dg * dg * 4 + db * db * 3;
      if (distance < bestDistance) {
        bestDistance = distance;
        best = i ~/ 3;
      }
    }
    return best;
  }

  static int _tableSizeFor(int entries) {
    var size = 2;
    while (size < entries && size < 256) {
      size <<= 1;
    }
    return size;
  }

  // ------------------------------------------------------------------- LZW

  static Uint8List _lzwEncode(Uint8List indices, int minCodeSize) {
    final writer = _GifDataWriter();
    final clear = 1 << minCodeSize;
    final end = clear + 1;
    var codeSize = minCodeSize + 1;
    var next = end + 1;
    var dictionary = <int, int>{};

    writer.writeCode(clear, codeSize);
    if (indices.isEmpty) {
      writer.writeCode(end, codeSize);
      return writer.finish();
    }

    var prefix = indices[0];
    for (var i = 1; i < indices.length; i++) {
      final value = indices[i];
      final key = (prefix << 8) | value;
      final existing = dictionary[key];
      if (existing != null) {
        prefix = existing;
        continue;
      }
      writer.writeCode(prefix, codeSize);
      if (next < 4096) {
        dictionary[key] = next++;
        // 写码之后才提升码宽，与解码端读完当前码再判定保持一致。
        if (next > (1 << codeSize) && codeSize < 12) {
          codeSize++;
        }
      } else {
        writer.writeCode(clear, codeSize);
        dictionary = <int, int>{};
        codeSize = minCodeSize + 1;
        next = end + 1;
      }
      prefix = value;
    }

    writer.writeCode(prefix, codeSize);
    writer.writeCode(end, codeSize);
    return writer.finish();
  }

  static void _writeUint16(BytesBuilder out, int value) {
    out.addByte(value & 0xFF);
    out.addByte((value >> 8) & 0xFF);
  }
}

class _QuantizedFrame {
  const _QuantizedFrame({
    required this.indices,
    required this.table,
    required this.tableBits,
    required this.minCodeSize,
    required this.transparentIndex,
  });

  final Uint8List indices;
  final Uint8List table;
  final int tableBits;
  final int minCodeSize;

  /// 透明色索引；-1 表示该帧不透明。
  final int transparentIndex;
}

/// 按 GIF 规范把 LZW 码流切成不超过 255 字节的数据子块。
class _GifDataWriter {
  final BytesBuilder _output = BytesBuilder(copy: false);
  final Uint8List _block = Uint8List(255);
  int _blockLength = 0;
  int _bitBuffer = 0;
  int _bitCount = 0;

  void writeCode(int code, int codeSize) {
    _bitBuffer |= code << _bitCount;
    _bitCount += codeSize;
    while (_bitCount >= 8) {
      _pushByte(_bitBuffer & 0xFF);
      _bitBuffer >>= 8;
      _bitCount -= 8;
    }
  }

  Uint8List finish() {
    if (_bitCount > 0) {
      _pushByte(_bitBuffer & 0xFF);
      _bitBuffer = 0;
      _bitCount = 0;
    }
    if (_blockLength > 0) {
      _output.addByte(_blockLength);
      _output.add(_block.sublist(0, _blockLength));
      _blockLength = 0;
    }
    _output.addByte(0); // 子块结束符
    return _output.takeBytes();
  }

  void _pushByte(int byte) {
    _block[_blockLength++] = byte;
    if (_blockLength == 255) {
      _output.addByte(255);
      // _block 会被复用，必须拷贝后再交给 builder。
      _output.add(Uint8List.fromList(_block));
      _blockLength = 0;
    }
  }
}

/// 在独立 isolate 中编码一帧，避免量化与 LZW 阻塞界面。
///
/// 顶层函数保证闭包只捕获纯数据参数，不会把 State、BuildContext
/// 等不可发送对象带进 isolate。
Future<Uint8List> encodeGifFrameAsync({
  required Uint8List rgba,
  required int width,
  required int height,
  required int delayMs,
}) {
  return Isolate.run(
    () => GifEncoder.encodeFrame(
      rgba: rgba,
      width: width,
      height: height,
      delayMs: delayMs,
    ),
  );
}
