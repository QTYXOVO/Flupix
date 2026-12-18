import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flupix/core/gif/gif_encoder.dart';
import 'package:flutter_test/flutter_test.dart';

/// 构造纯色 RGBA 帧。
Uint8List _solid(int width, int height, int r, int g, int b, [int a = 255]) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    final offset = i * 4;
    rgba[offset] = r;
    rgba[offset + 1] = g;
    rgba[offset + 2] = b;
    rgba[offset + 3] = a;
  }
  return rgba;
}

int _readUint16(Uint8List data, int offset) {
  return data[offset] | (data[offset + 1] << 8);
}

class _ParsedFrame {
  _ParsedFrame({required this.width, required this.height});

  final int width;
  final int height;
  Uint8List palette = Uint8List(0);
  Uint8List indices = Uint8List(0);
  int transparentIndex = -1;
  int delayMs = 0;
  int disposal = 0;

  List<int> colorAt(int x, int y) {
    final index = indices[y * width + x];
    return [palette[index * 3], palette[index * 3 + 1], palette[index * 3 + 2]];
  }
}

class _ParsedGif {
  int width = 0;
  int height = 0;
  int? loopCount;
  final List<_ParsedFrame> frames = <_ParsedFrame>[];
}

/// 最小 GIF 解析器：只覆盖本项目编码器产生的结构，用于验证字节布局。
_ParsedGif _parseGif(Uint8List data) {
  final header = String.fromCharCodes(data.sublist(0, 6));
  expect(header, 'GIF89a');

  final gif = _ParsedGif();
  gif.width = _readUint16(data, 6);
  gif.height = _readUint16(data, 8);
  var offset = 10;
  final packed = data[offset++];
  offset += 2; // 背景色索引 + 像素宽高比
  if (packed & 0x80 != 0) {
    offset += 3 * (1 << ((packed & 0x07) + 1));
  }

  var pendingDelay = 0;
  var pendingTransparent = -1;
  var pendingDisposal = 0;

  while (offset < data.length) {
    final block = data[offset++];
    if (block == 0x3B) break;
    if (block == 0x21) {
      final label = data[offset++];
      if (label == 0xF9) {
        final size = data[offset++];
        expect(size, 4);
        final control = data[offset++];
        pendingDisposal = (control >> 2) & 0x07;
        pendingDelay = _readUint16(data, offset);
        offset += 2;
        pendingTransparent = control & 0x01 != 0 ? data[offset] : -1;
        offset++;
        expect(data[offset++], 0);
      } else if (label == 0xFF) {
        final size = data[offset++];
        final identifier = String.fromCharCodes(
          data.sublist(offset, offset + size),
        );
        offset += size;
        while (true) {
          final length = data[offset++];
          if (length == 0) break;
          if (identifier == 'NETSCAPE2.0' && length >= 3) {
            gif.loopCount = _readUint16(data, offset + 1);
          }
          offset += length;
        }
      } else {
        while (true) {
          final length = data[offset++];
          if (length == 0) break;
          offset += length;
        }
      }
      continue;
    }
    if (block == 0x2C) {
      final width = _readUint16(data, offset + 4);
      final height = _readUint16(data, offset + 6);
      offset += 8;
      final packedImage = data[offset++];
      final frame = _ParsedFrame(width: width, height: height);
      if (packedImage & 0x80 != 0) {
        final tableSize = 1 << ((packedImage & 0x07) + 1);
        frame.palette = Uint8List.fromList(
          data.sublist(offset, offset + tableSize * 3),
        );
        offset += tableSize * 3;
      }
      final minCodeSize = data[offset++];
      final payload = BytesBuilder(copy: false);
      while (true) {
        final length = data[offset++];
        if (length == 0) break;
        payload.add(data.sublist(offset, offset + length));
        offset += length;
      }
      frame.indices = _lzwDecode(
        payload.takeBytes(),
        minCodeSize,
        width * height,
      );
      frame.delayMs = pendingDelay * 10;
      frame.transparentIndex = pendingTransparent;
      frame.disposal = pendingDisposal;
      gif.frames.add(frame);
      pendingDelay = 0;
      pendingTransparent = -1;
      pendingDisposal = 0;
      continue;
    }
    throw StateError('未知 GIF 块：0x${block.toRadixString(16)}');
  }
  return gif;
}

/// 独立实现的 GIF LZW 解码器（按规范在字典达到 2^codeSize 时提升码宽）。
Uint8List _lzwDecode(Uint8List data, int minCodeSize, int expectedLength) {
  final clear = 1 << minCodeSize;
  final end = clear + 1;

  var dictionary = <int, List<int>>{};
  var codeSize = minCodeSize + 1;
  var next = end + 1;
  var bitBuffer = 0;
  var bitCount = 0;
  var position = 0;
  int? previous;
  final output = <int>[];

  void reset() {
    dictionary = <int, List<int>>{
      for (var i = 0; i < clear; i++) i: <int>[i],
    };
    codeSize = minCodeSize + 1;
    next = end + 1;
    previous = null;
  }

  reset();

  while (true) {
    while (bitCount < codeSize) {
      if (position >= data.length) {
        throw StateError('LZW 数据提前结束');
      }
      bitBuffer |= data[position++] << bitCount;
      bitCount += 8;
    }
    final code = bitBuffer & ((1 << codeSize) - 1);
    bitBuffer >>= codeSize;
    bitCount -= codeSize;

    if (code == clear) {
      reset();
      continue;
    }
    if (code == end) break;

    final List<int> entry;
    if (dictionary.containsKey(code)) {
      entry = dictionary[code]!;
    } else if (previous != null && code == next) {
      final prefix = dictionary[previous]!;
      entry = [...prefix, prefix.first];
    } else {
      throw StateError('非法 LZW 码：$code（next=$next）');
    }

    output.addAll(entry);
    if (previous != null && next < 4096) {
      dictionary[next] = [...dictionary[previous]!, entry.first];
      next++;
      if (next == (1 << codeSize) && codeSize < 12) codeSize++;
    }
    previous = code;
  }

  expect(output.length, expectedLength);
  return Uint8List.fromList(output);
}

void main() {
  test('生成的文件结构、帧数与延迟正确', () {
    final bytes = GifEncoder.encode(
      frames: [
        GifFrame(
          rgba: _solid(4, 3, 255, 0, 0),
          width: 4,
          height: 3,
          delayMs: 120,
        ),
        GifFrame(
          rgba: _solid(4, 3, 0, 0, 255),
          width: 4,
          height: 3,
          delayMs: 300,
        ),
      ],
      loopCount: 0,
    );

    final parsed = _parseGif(bytes);
    expect(parsed.width, 4);
    expect(parsed.height, 3);
    expect(parsed.loopCount, 0);
    expect(parsed.frames, hasLength(2));
    expect(parsed.frames[0].delayMs, 120);
    expect(parsed.frames[1].delayMs, 300);
    expect(parsed.frames[0].disposal, 1);
    expect(bytes.last, 0x3B);
  });

  test('不循环时不写入 NETSCAPE 扩展', () {
    final bytes = GifEncoder.encode(
      frames: [GifFrame(rgba: _solid(2, 2, 10, 20, 30), width: 2, height: 2)],
    );
    expect(_parseGif(bytes).loopCount, isNull);
  });

  test('不超过 256 色时调色板与像素无损', () {
    const colors = [
      [255, 0, 0],
      [0, 255, 0],
      [0, 0, 255],
      [250, 200, 10],
    ];
    const width = 4;
    const height = 2;
    final rgba = Uint8List(width * height * 4);
    for (var i = 0; i < width * height; i++) {
      final color = colors[i % colors.length];
      rgba[i * 4] = color[0];
      rgba[i * 4 + 1] = color[1];
      rgba[i * 4 + 2] = color[2];
      rgba[i * 4 + 3] = 255;
    }
    // 右下角改为完全透明，验证透明索引。
    rgba[(width * height - 1) * 4 + 3] = 0;

    final bytes = GifEncoder.encode(
      frames: [GifFrame(rgba: rgba, width: width, height: height)],
    );
    final frame = _parseGif(bytes).frames.single;

    expect(frame.transparentIndex, isNonNegative);
    expect(frame.disposal, 2);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final offset = (y * width + x) * 4;
        final index = frame.indices[y * width + x];
        if (rgba[offset + 3] < 128) {
          expect(index, frame.transparentIndex);
          continue;
        }
        expect(frame.colorAt(x, y), [
          rgba[offset],
          rgba[offset + 1],
          rgba[offset + 2],
        ]);
      }
    }
  });

  test('多色噪声图可完成量化与 LZW 编码（含字典重置）', () {
    const width = 128;
    const height = 128;
    final rgba = Uint8List(width * height * 4);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final offset = (y * width + x) * 4;
        rgba[offset] = (x * 37 + y * 11) & 0xFF;
        rgba[offset + 1] = (x * 13 + y * 71) & 0xFF;
        rgba[offset + 2] = (x * 5 + y * 29) & 0xFF;
        rgba[offset + 3] = 255;
      }
    }

    final bytes = GifEncoder.encode(
      frames: [GifFrame(rgba: rgba, width: width, height: height)],
    );
    final frame = _parseGif(bytes).frames.single;

    expect(frame.indices, hasLength(width * height));
    expect(frame.transparentIndex, -1);
    expect(frame.palette.length, 256 * 3);
  });

  test('单帧可在独立 isolate 中完成编码', () async {
    const width = 3;
    const height = 2;
    final block = await encodeGifFrameAsync(
      rgba: _solid(width, height, 12, 34, 56),
      width: width,
      height: height,
      delayMs: 200,
    );
    final bytes =
        (BytesBuilder(copy: false)
              ..add(
                GifEncoder.begin(width: width, height: height, loopCount: 0),
              )
              ..add(block)
              ..add(GifEncoder.trailer()))
            .takeBytes();

    final parsed = _parseGif(bytes);
    expect(parsed.frames, hasLength(1));
    expect(parsed.frames.single.delayMs, 200);
    expect(parsed.frames.single.colorAt(0, 0), [12, 34, 56]);
  });

  testWidgets('生成结果可被 Flutter 图像解码器读取', (tester) async {
    const width = 8;
    const height = 8;
    final red = _solid(width, height, 255, 0, 0);
    final blue = _solid(width, height, 0, 0, 255);
    final bytes = GifEncoder.encode(
      frames: [
        GifFrame(rgba: red, width: width, height: height, delayMs: 100),
        GifFrame(rgba: blue, width: width, height: height, delayMs: 100),
      ],
      loopCount: 0,
    );

    final result = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final pixels = data!.buffer.asUint8List();
      final firstPixel = pixels.sublist(0, 4);
      final size = (image.width, image.height);
      final frameCount = codec.frameCount;
      image.dispose();
      codec.dispose();
      return (size: size, frameCount: frameCount, firstPixel: firstPixel);
    });

    expect(result!.frameCount, 2);
    expect(result.size, (width, height));
    expect(result.firstPixel, [255, 0, 0, 255]);
  });
}
