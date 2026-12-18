import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../core/error_log.dart';
import '../core/pitch/pitch_detector.dart';
import '../l10n/l10n.dart';
import '../widgets/ui_kit.dart';

/// 基于麦克风的实时音调检测器。
class PitchDetectorPage extends StatefulWidget {
  const PitchDetectorPage({super.key});

  @override
  State<PitchDetectorPage> createState() => _PitchDetectorPageState();
}

class _PitchDetectorPageState extends State<PitchDetectorPage>
    with WidgetsBindingObserver {
  static const int _windowSize = 4096;
  static const int _hopSize = 1024;
  static const int _minFrequency = 55;
  static const int _maxFrequency = 2000;

  final AudioRecorder _recorder = AudioRecorder();
  final ValueNotifier<_PitchState> _pitch = ValueNotifier(const _PitchState());
  final List<double> _samples = <double>[];
  final List<double> _recentFrequencies = <double>[];

  StreamSubscription<Uint8List>? _subscription;
  PitchDetector? _detector;
  int _sampleRate = 44100;
  int _channels = 1;
  int _pendingSamples = 0;
  int _pitchMisses = 0;
  bool _running = false;
  bool _starting = false;
  bool _permissionDenied = false;
  String? _error;
  double _referenceA4 = 440;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    _subscription = null;
    unawaited(_recorder.dispose());
    _pitch.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 退到后台时立即释放麦克风，避免持续占用。
    if (state == AppLifecycleState.paused && _running) {
      unawaited(_stop());
    }
  }

  Future<void> _start() async {
    if (_running || _starting) return;
    setState(() {
      _starting = true;
      _permissionDenied = false;
      _error = null;
    });

    try {
      final permitted = await _recorder.hasPermission();
      if (!permitted) {
        if (!mounted) return;
        setState(() {
          _starting = false;
          _permissionDenied = true;
        });
        return;
      }

      await _recorder.setOnConfigChanged((config) {
        if (config.sampleRate > 0) _sampleRate = config.sampleRate;
        if (config.numChannels > 0) _channels = config.numChannels;
      });

      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 44100,
          numChannels: 1,
          autoGain: false,
          echoCancel: false,
          noiseSuppress: false,
        ),
      );

      if (!mounted) {
        unawaited(_recorder.stop());
        return;
      }

      _resetAnalysis();
      setState(() {
        _starting = false;
        _running = true;
      });
      _pitch.value = const _PitchState();
      _subscription = stream.listen(
        _onAudioData,
        onError: (Object error) => _handleStreamEnded(error),
        onDone: _handleStreamEnded,
      );
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      setState(() {
        _starting = false;
        _running = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _stop() async {
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _recorder.stop();
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      // 已经停止或尚未开始时忽略异常。
    }
    _resetAnalysis();
    if (!mounted) return;
    setState(() {
      _running = false;
      _starting = false;
    });
    _pitch.value = const _PitchState();
  }

  void _handleStreamEnded([Object? error]) {
    _subscription?.cancel();
    _subscription = null;
    _resetAnalysis();
    if (!mounted) return;
    setState(() {
      _running = false;
      _starting = false;
      if (error != null) _error = error.toString();
    });
    _pitch.value = const _PitchState();
  }

  void _resetAnalysis() {
    _samples.clear();
    _recentFrequencies.clear();
    _pendingSamples = 0;
    _pitchMisses = 0;
  }

  void _onAudioData(Uint8List bytes) {
    if (!mounted || bytes.length < 2) return;
    final data = ByteData.sublistView(bytes);
    final channels = _channels < 1 ? 1 : _channels;
    final frameBytes = channels * 2;
    final samples = _samples;
    var frames = 0;
    for (
      var offset = 0;
      offset + frameBytes <= bytes.length;
      offset += frameBytes
    ) {
      // 多声道时只取第一声道，避免交错采样拉高有效采样率。
      samples.add(data.getInt16(offset, Endian.little) / 32768.0);
      frames++;
    }
    if (samples.length > _windowSize) {
      samples.removeRange(0, samples.length - _windowSize);
    }
    _pendingSamples += frames;
    if (samples.length >= _windowSize && _pendingSamples >= _hopSize) {
      _pendingSamples = 0;
      _analyze();
    }
  }

  void _analyze() {
    final detector = _detectorFor(_sampleRate);
    final reading = detector.analyze(Float64List.fromList(_samples));

    if (reading.hasPitch && reading.clarity >= 0.55) {
      _pitchMisses = 0;
      _recentFrequencies.add(reading.frequency);
      if (_recentFrequencies.length > 3) {
        _recentFrequencies.removeAt(0);
      }
    } else {
      _pitchMisses++;
      // 连续多帧没有稳定音高时清空历史，避免残留旧读数。
      if (_pitchMisses >= 5) _recentFrequencies.clear();
    }

    double? frequency;
    if (_recentFrequencies.isNotEmpty) {
      final sorted = List<double>.of(_recentFrequencies)..sort();
      frequency = sorted[sorted.length ~/ 2];
    }
    _pitch.value = _PitchState(frequency: frequency, levelDb: reading.levelDb);
  }

  PitchDetector _detectorFor(int sampleRate) {
    final cached = _detector;
    if (cached != null && cached.sampleRate == sampleRate) return cached;
    final detector = PitchDetector(
      sampleRate: sampleRate,
      windowSize: _windowSize,
    );
    _detector = detector;
    return detector;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ToolPage(
      title: l10n.pitchTitle,
      subtitle: l10n.pitchSubtitle,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              SectionCard(
                child: ValueListenableBuilder<_PitchState>(
                  valueListenable: _pitch,
                  builder: (context, state, _) {
                    final frequency = state.frequency;
                    final note = frequency == null
                        ? null
                        : PitchNote.fromFrequency(
                            frequency,
                            referenceA4: _referenceA4,
                          );
                    final cents = note?.cents;
                    final inTune = cents != null && cents.abs() <= 5;
                    final level = ((state.levelDb.clamp(-60.0, 0.0)) + 60) / 60;

                    return Column(
                      children: [
                        SizedBox(
                          width: double.infinity,
                          height: 156,
                          child: CustomPaint(
                            painter: _TuningGaugePainter(
                              cents: cents,
                              inTune: inTune,
                              scheme: scheme,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              note?.label ?? '—',
                              style: textTheme.displayLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (cents != null) ...[
                              const SizedBox(width: 10),
                              Text(
                                '${cents >= 0 ? '+' : '−'}'
                                '${cents.abs().toStringAsFixed(1)} ¢',
                                style: textTheme.titleMedium?.copyWith(
                                  color: inTune
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          frequency == null
                              ? '— Hz'
                              : '${frequency.toStringAsFixed(1)} Hz',
                          style: textTheme.titleSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        _StatusLine(
                          running: _running,
                          hasSignal: note != null,
                          inTune: inTune,
                          sharp: (cents ?? 0) > 0,
                          permissionDenied: _permissionDenied,
                          error: _error,
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Icon(
                              Icons.mic_none_rounded,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: level,
                                  minHeight: 6,
                                  backgroundColor:
                                      scheme.surfaceContainerHighest,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 52,
                              child: Text(
                                state.levelDb <= -99
                                    ? '—'
                                    : '${state.levelDb.round()} dB',
                                textAlign: TextAlign.end,
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _starting
                                ? null
                                : (_running ? _stop : _start),
                            icon: _starting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(
                                    _running
                                        ? Icons.stop_rounded
                                        : Icons.mic_rounded,
                                  ),
                            label: Text(
                              _starting
                                  ? l10n.pitchStarting
                                  : (_running
                                        ? l10n.pitchStop
                                        : l10n.pitchStart),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(l10n.pitchReference, style: textTheme.titleSmall),
                        const Spacer(),
                        Text(
                          '${_referenceA4.toStringAsFixed(1)} Hz',
                          style: textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: _referenceA4,
                      min: 430,
                      max: 450,
                      divisions: 40,
                      label: '${_referenceA4.toStringAsFixed(1)} Hz',
                      onChanged: (value) =>
                          setState(() => _referenceA4 = value),
                    ),
                    Text(
                      l10n.pitchReferenceHint,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const Divider(height: 24),
                    Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.pitchRange(_minFrequency, _maxFrequency),
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PitchState {
  const _PitchState({this.frequency, this.levelDb = -100});

  final double? frequency;
  final double levelDb;
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.running,
    required this.hasSignal,
    required this.inTune,
    required this.sharp,
    required this.permissionDenied,
    required this.error,
  });

  final bool running;
  final bool hasSignal;
  final bool inTune;
  final bool sharp;
  final bool permissionDenied;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final IconData icon;
    final Color color;
    final String message;
    if (permissionDenied) {
      icon = Icons.mic_off_rounded;
      color = scheme.error;
      message = l10n.pitchPermissionDenied;
    } else if (error != null) {
      icon = Icons.error_outline_rounded;
      color = scheme.error;
      message = l10n.pitchStartFailed(error!);
    } else if (!running) {
      icon = Icons.touch_app_outlined;
      color = scheme.onSurfaceVariant;
      message = l10n.pitchStartHint;
    } else if (!hasSignal) {
      icon = Icons.graphic_eq_rounded;
      color = scheme.onSurfaceVariant;
      message = l10n.pitchListeningHint;
    } else if (inTune) {
      icon = Icons.check_circle_rounded;
      color = scheme.primary;
      message = l10n.pitchInTune;
    } else {
      icon = sharp ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded;
      color = scheme.tertiary;
      message = sharp ? l10n.pitchSharp : l10n.pitchFlat;
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// 半圆形音分仪表：从 −50 到 +50 音分，指针实时指示偏差。
class _TuningGaugePainter extends CustomPainter {
  _TuningGaugePainter({
    required this.cents,
    required this.inTune,
    required this.scheme,
  });

  final double? cents;
  final bool inTune;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height - 10);
    final radius = math.min(size.width / 2 - 20, size.height - 32);
    if (radius <= 0) return;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..color = scheme.surfaceContainerHighest;
    canvas.drawArc(rect, math.pi, math.pi, false, track);

    // 中心 ±5 音分范围标记为“准音”区。
    final target = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..color = scheme.primary.withValues(alpha: 0.35);
    final targetStart = _angleFor(-5);
    canvas.drawArc(
      rect,
      targetStart,
      _angleFor(5) - targetStart,
      false,
      target,
    );

    final tick = Paint()
      ..color = scheme.outlineVariant
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (var value = -50; value <= 50; value += 5) {
      final angle = _angleFor(value.toDouble());
      final direction = Offset(math.cos(angle), math.sin(angle));
      final isMajor = value % 25 == 0;
      canvas.drawLine(
        center + direction * (radius - (isMajor ? 22 : 15)),
        center + direction * (radius - 8),
        tick,
      );
    }

    final value = cents;
    if (value == null) return;
    final angle = _angleFor(value.clamp(-50.0, 50.0).toDouble());
    final direction = Offset(math.cos(angle), math.sin(angle));
    final needleColor = inTune ? scheme.primary : scheme.onSurface;
    final needle = Paint()
      ..color = needleColor
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center, center + direction * (radius - 18), needle);
    canvas.drawCircle(center, 6, Paint()..color = needleColor);
    canvas.drawCircle(center, 2.5, Paint()..color = scheme.surface);
  }

  double _angleFor(double cents) {
    return math.pi * (1 + (cents + 50) / 100);
  }

  @override
  bool shouldRepaint(_TuningGaugePainter oldDelegate) {
    return oldDelegate.cents != cents ||
        oldDelegate.inTune != inTune ||
        oldDelegate.scheme.primary != scheme.primary ||
        oldDelegate.scheme.onSurface != scheme.onSurface ||
        oldDelegate.scheme.surfaceContainerHighest !=
            scheme.surfaceContainerHighest ||
        oldDelegate.scheme.outlineVariant != scheme.outlineVariant ||
        oldDelegate.scheme.surface != scheme.surface;
  }
}
