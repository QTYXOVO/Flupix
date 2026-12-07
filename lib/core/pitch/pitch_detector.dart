import 'dart:math' as math;
import 'dart:typed_data';

/// 一次音高分析的结果。
class PitchReading {
  const PitchReading({
    required this.frequency,
    required this.clarity,
    required this.levelDb,
  });

  /// 基频（Hz）；0 表示当前帧没有可用的音高。
  final double frequency;

  /// 检测置信度（0–1），越高说明周期越明确。
  final double clarity;

  /// 输入电平（dBFS）。
  final double levelDb;

  bool get hasPitch => frequency > 0;
}

/// 由频率换算出的十二平均律音名与音分偏差。
class PitchNote {
  const PitchNote({
    required this.name,
    required this.octave,
    required this.cents,
    required this.midi,
  });

  static const List<String> _names = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];

  /// 音名（含升号），如 `C#`。
  final String name;

  /// 八度，如 `4`。
  final int octave;

  /// 相对最近半音的音分偏差，范围约 `[-50, 50)`。
  final double cents;

  /// 最近的 MIDI 音高编号。
  final int midi;

  /// 完整音名，如 `A4`。
  String get label => '$name$octave';

  /// 以 [referenceA4] 为基准，把频率换算成音名与音分偏差。
  factory PitchNote.fromFrequency(
    double frequency, {
    double referenceA4 = 440,
  }) {
    assert(frequency > 0, 'frequency 必须为正数');
    final midi = 69 + 12 * math.log(frequency / referenceA4) / math.ln2;
    final nearest = midi.round();
    final index = nearest % 12;
    return PitchNote(
      name: _names[index],
      octave: (nearest - index) ~/ 12 - 1,
      cents: (midi - nearest) * 100,
      midi: nearest,
    );
  }
}

/// 基于 YIN 算法的单音音高检测器。
///
/// 使用 FFT 计算自相关，再按 YIN 的累积均值归一化差分函数寻找基频周期，
/// 适合麦克风实时分析人声与乐器的单音。
class PitchDetector {
  PitchDetector({
    required this.sampleRate,
    this.windowSize = 4096,
    this.minFrequency = 55,
    this.maxFrequency = 2000,
    this.silenceThresholdDb = -50,
    this.yinThreshold = 0.15,
  }) {
    _maxTau = math.min(windowSize ~/ 2, (sampleRate / minFrequency).ceil());
    _minTau = math.max(2, (sampleRate / maxFrequency).floor());
    assert(_maxTau > _minTau, '窗口过短，无法覆盖 $minFrequency–$maxFrequency Hz 的检测范围');
    _fftSize = _nextPowerOfTwo(windowSize * 2);
    _fft = _Fft(_fftSize);
    _work = Float64List(windowSize);
    _re = Float64List(_fftSize);
    _im = Float64List(_fftSize);
    _prefix = Float64List(windowSize + 1);
    _cmndf = Float64List(_maxTau + 2);
  }

  final int sampleRate;
  final int windowSize;
  final double minFrequency;
  final double maxFrequency;

  /// 低于该电平视为静音，不再做音高检测（dBFS）。
  final double silenceThresholdDb;

  /// YIN 的绝对阈值，越小越严格。
  final double yinThreshold;

  late final int _maxTau;
  late final int _minTau;
  late final int _fftSize;
  late final _Fft _fft;
  late final Float64List _work;
  late final Float64List _re;
  late final Float64List _im;
  late final Float64List _prefix;
  late final Float64List _cmndf;

  /// 分析一帧 PCM 采样（[-1, 1]，长度须等于 [windowSize]）。
  ///
  /// 该帧会被原地去除直流分量，调用方应传入副本。
  PitchReading analyze(Float64List frame) {
    assert(
      frame.length == windowSize,
      '需要 $windowSize 个采样，实际 ${frame.length} 个',
    );
    final n = windowSize;

    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      sum += frame[i];
    }
    final mean = sum / n;

    var energy = 0.0;
    for (var i = 0; i < n; i++) {
      final value = frame[i] - mean;
      _work[i] = value;
      energy += value * value;
    }

    final rms = math.sqrt(energy / n);
    final levelDb = rms > 0 ? 20 * math.log(rms) / math.ln10 : -100.0;
    if (levelDb < silenceThresholdDb) {
      return PitchReading(
        frequency: 0,
        clarity: 0,
        levelDb: levelDb.clamp(-100.0, 0.0).toDouble(),
      );
    }

    _prefix[0] = 0;
    for (var i = 0; i < n; i++) {
      _prefix[i + 1] = _prefix[i] + _work[i] * _work[i];
    }

    // 通过 FFT 计算线性自相关：IFFT(|FFT(x)|²)。
    _re.fillRange(0, _fftSize, 0);
    _im.fillRange(0, _fftSize, 0);
    _re.setRange(0, n, _work);
    _fft.forward(_re, _im);
    for (var i = 0; i < _fftSize; i++) {
      final re = _re[i];
      final im = _im[i];
      _re[i] = re * re + im * im;
      _im[i] = 0;
    }
    _fft.inverse(_re, _im);

    final maxTau = _maxTau;
    final minTau = _minTau;
    final totalEnergy = _prefix[n];

    var runningSum = 0.0;
    for (var tau = 1; tau <= maxTau; tau++) {
      // YIN 差分函数：d(τ) = Σ(x[j] − x[j+τ])²。
      final head = _prefix[n - tau];
      final tail = totalEnergy - _prefix[tau];
      var diff = head + tail - 2 * _re[tau];
      if (diff < 0) diff = 0;
      runningSum += diff;
      _cmndf[tau] = runningSum > 0 ? diff * tau / runningSum : 1.0;
    }

    var bestTau = -1;
    for (var tau = minTau; tau <= maxTau; tau++) {
      if (_cmndf[tau] < yinThreshold) {
        while (tau + 1 <= maxTau && _cmndf[tau + 1] < _cmndf[tau]) {
          tau++;
        }
        bestTau = tau;
        break;
      }
    }

    if (bestTau < 0) {
      var bestValue = 1.0;
      for (var tau = minTau; tau <= maxTau; tau++) {
        if (_cmndf[tau] < bestValue) {
          bestValue = _cmndf[tau];
          bestTau = tau;
        }
      }
      if (bestTau < 0 || bestValue > 0.5) {
        return PitchReading(frequency: 0, clarity: 0, levelDb: levelDb);
      }
    }

    final clarity = (1 - _cmndf[bestTau]).clamp(0.0, 1.0).toDouble();

    // 抛物线插值，得到亚采样精度的周期。
    var refinedTau = bestTau.toDouble();
    final y0 = bestTau > minTau ? _cmndf[bestTau - 1] : _cmndf[bestTau];
    final y1 = _cmndf[bestTau];
    final y2 = bestTau < maxTau ? _cmndf[bestTau + 1] : _cmndf[bestTau];
    final denominator = y0 - 2 * y1 + y2;
    if (denominator.abs() > 1e-9) {
      final shift = 0.5 * (y0 - y2) / denominator;
      if (shift.abs() < 1) refinedTau = bestTau + shift;
    }

    final frequency = sampleRate / refinedTau;
    if (frequency < minFrequency || frequency > maxFrequency) {
      return PitchReading(frequency: 0, clarity: clarity, levelDb: levelDb);
    }
    return PitchReading(
      frequency: frequency,
      clarity: clarity,
      levelDb: levelDb,
    );
  }

  static int _nextPowerOfTwo(int value) {
    var result = 1;
    while (result < value) {
      result <<= 1;
    }
    return result;
  }
}

/// 定长基 2 快速傅里叶变换，预先计算位反转表与旋转因子。
class _Fft {
  _Fft(this.size)
    : _reversed = Int32List(size),
      _cos = Float64List(size ~/ 2),
      _sin = Float64List(size ~/ 2) {
    var bits = 0;
    while ((1 << bits) < size) {
      bits++;
    }
    for (var i = 0; i < size; i++) {
      var reversed = 0;
      for (var bit = 0; bit < bits; bit++) {
        if ((i >> bit) & 1 != 0) {
          reversed |= 1 << (bits - 1 - bit);
        }
      }
      _reversed[i] = reversed;
    }
    for (var i = 0; i < size ~/ 2; i++) {
      final angle = -2 * math.pi * i / size;
      _cos[i] = math.cos(angle);
      _sin[i] = math.sin(angle);
    }
  }

  final int size;
  final Int32List _reversed;
  final Float64List _cos;
  final Float64List _sin;

  void forward(Float64List re, Float64List im) {
    final n = size;
    for (var i = 0; i < n; i++) {
      final j = _reversed[i];
      if (j > i) {
        final tmpRe = re[i];
        re[i] = re[j];
        re[j] = tmpRe;
        final tmpIm = im[i];
        im[i] = im[j];
        im[j] = tmpIm;
      }
    }

    for (var length = 2; length <= n; length <<= 1) {
      final half = length >> 1;
      final step = n ~/ length;
      for (var start = 0; start < n; start += length) {
        for (var j = 0; j < half; j++) {
          final cos = _cos[j * step];
          final sin = _sin[j * step];
          final even = start + j;
          final odd = even + half;
          final oddRe = re[odd] * cos - im[odd] * sin;
          final oddIm = re[odd] * sin + im[odd] * cos;
          re[odd] = re[even] - oddRe;
          im[odd] = im[even] - oddIm;
          re[even] += oddRe;
          im[even] += oddIm;
        }
      }
    }
  }

  void inverse(Float64List re, Float64List im) {
    for (var i = 0; i < size; i++) {
      im[i] = -im[i];
    }
    forward(re, im);
    final scale = 1.0 / size;
    for (var i = 0; i < size; i++) {
      re[i] *= scale;
      im[i] *= -scale;
    }
  }
}
