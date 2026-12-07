import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flupix/core/pitch/pitch_detector.dart';
import 'package:flutter_test/flutter_test.dart';

const int _sampleRate = 44100;
const int _windowSize = 4096;

Float64List _tone(
  double frequency, {
  double amplitude = 0.5,
  double phase = 0,
}) {
  final samples = Float64List(_windowSize);
  for (var i = 0; i < samples.length; i++) {
    samples[i] =
        amplitude * math.sin(2 * math.pi * frequency * i / _sampleRate + phase);
  }
  return samples;
}

void main() {
  group('PitchDetector', () {
    late PitchDetector detector;

    setUp(() {
      detector = PitchDetector(sampleRate: _sampleRate);
    });

    test('识别 440 Hz 标准音', () {
      final reading = detector.analyze(_tone(440));

      expect(reading.hasPitch, isTrue);
      expect(reading.frequency, closeTo(440, 1));
      expect(reading.clarity, greaterThan(0.9));
      // 振幅 0.5 的正弦波 RMS 约为 -9 dBFS。
      expect(reading.levelDb, closeTo(-9.03, 0.5));
    });

    test('识别常见音高', () {
      for (final frequency in [65.41, 261.63, 523.25, 1046.5]) {
        final reading = detector.analyze(_tone(frequency));
        expect(reading.hasPitch, isTrue, reason: '$frequency Hz 未被识别');
        expect(
          reading.frequency,
          closeTo(frequency, frequency * 0.01),
          reason: '$frequency Hz 检测偏差过大',
        );
      }
    });

    test('加入相位偏移后仍能识别', () {
      final reading = detector.analyze(_tone(220, phase: 1.2));

      expect(reading.hasPitch, isTrue);
      expect(reading.frequency, closeTo(220, 2));
    });

    test('静音返回无音高', () {
      final reading = detector.analyze(Float64List(_windowSize));

      expect(reading.hasPitch, isFalse);
      expect(reading.levelDb, lessThan(-90));
    });

    test('低于静音门限的输入不检测', () {
      final reading = detector.analyze(_tone(440, amplitude: 0.001));

      expect(reading.hasPitch, isFalse);
    });
  });

  group('PitchNote', () {
    test('A4 = 440 Hz', () {
      final note = PitchNote.fromFrequency(440);

      expect(note.name, 'A');
      expect(note.octave, 4);
      expect(note.label, 'A4');
      expect(note.cents, closeTo(0, 0.001));
    });

    test('C4 与升号音名', () {
      expect(PitchNote.fromFrequency(261.6256).label, 'C4');

      final sharp = PitchNote.fromFrequency(277.18);
      expect(sharp.name, 'C#');
      expect(sharp.octave, 4);
    });

    test('基准音可调整', () {
      final note = PitchNote.fromFrequency(440, referenceA4: 442);

      expect(note.label, 'A4');
      expect(note.cents, lessThan(0));
      expect(note.cents, closeTo(-7.85, 0.1));
    });

    test('音分偏差始终落在半个半音内', () {
      for (final frequency in [110.0, 220.0, 329.63, 880.0]) {
        final cents = PitchNote.fromFrequency(frequency).cents;
        expect(cents, greaterThanOrEqualTo(-50));
        expect(cents, lessThanOrEqualTo(50));
      }
    });
  });
}
