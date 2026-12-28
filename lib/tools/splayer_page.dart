import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/error_log.dart';
import '../core/formatters.dart';
import '../core/splayer/splayer_client.dart';
import '../l10n/l10n.dart';
import '../widgets/ui_kit.dart';

class SPlayerPage extends StatefulWidget {
  const SPlayerPage({super.key});

  @override
  State<SPlayerPage> createState() => _SPlayerPageState();
}

class _SPlayerPageState extends State<SPlayerPage> {
  static const String _endpointKey = 'splayer_endpoint';

  final TextEditingController _endpoint = TextEditingController(
    text: kSPlayerDefaultEndpoint,
  );

  SPlayerClient? _client;
  SPlayerInfo? _info;
  SPlayerStatus? _status;
  SPlayerNowPlaying? _nowPlaying;
  String? _error;

  Timer? _pollTimer;
  bool _connecting = false;
  bool _polling = false;
  int _generation = 0;

  /// 拖动进度条时暂停跟随服务端位置。
  bool _seeking = false;
  double _seekValue = 0;

  /// 跳转请求已发出、等待下次状态同步期间显示的目标位置。
  int? _pendingSeekMs;

  /// 拖动音量条时暂停跟随服务端音量。
  bool _volumeDragging = false;
  double _volumeValue = 0;

  /// 音量请求已发出、等待下次状态同步期间显示的目标音量（0 ~ 100）。
  double? _pendingVolumePercent;

  @override
  void initState() {
    super.initState();
    _restoreEndpoint();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _client?.close();
    _endpoint.dispose();
    super.dispose();
  }

  Future<void> _restoreEndpoint() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_endpointKey);
    if (!mounted) return;
    if (saved != null && saved.trim().isNotEmpty) {
      _endpoint.text = saved;
    }
  }

  Future<void> _connect() async {
    _pollTimer?.cancel();
    final normalized = normalizeSPlayerBaseUrl(_endpoint.text);
    _endpoint.text = normalized;

    final client = SPlayerClient(baseUrl: normalized);
    final previous = _client;
    final generation = ++_generation;

    setState(() {
      _client = client;
      _connecting = true;
      _error = null;
      _info = null;
      _status = null;
      _nowPlaying = null;
    });
    previous?.close();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_endpointKey, normalized);

    await _refresh(generation: generation);
    if (!mounted || generation != _generation) return;
    _pollTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refresh(generation: generation),
    );
  }

  Future<void> _refresh({int? generation}) async {
    final client = _client;
    final currentGeneration = generation ?? _generation;
    if (client == null || _polling) return;
    _polling = true;
    try {
      // 三个接口并行请求；Future.wait 会处理全部错误，避免未等待的请求产生未捕获异常。
      final results = await Future.wait<Object>([
        client.fetchInfo(),
        client.fetchStatus(),
        client.fetchNowPlaying(),
      ]);
      if (!mounted || currentGeneration != _generation) return;
      setState(() {
        _info = results[0] as SPlayerInfo;
        _status = results[1] as SPlayerStatus;
        _nowPlaying = results[2] as SPlayerNowPlaying;
        _error = null;
        _connecting = false;
        if (!_seeking) _pendingSeekMs = null;
        if (!_volumeDragging) _pendingVolumePercent = null;
      });
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted || currentGeneration != _generation) return;
      setState(() {
        _error = _describeError(error);
        _connecting = false;
      });
    } finally {
      _polling = false;
    }
  }

  String _describeError(Object error) {
    final l10n = context.l10n;
    if (error is SPlayerException) {
      return switch (error.kind) {
        SPlayerErrorKind.timeout => l10n.splayerTimeout,
        SPlayerErrorKind.connection => l10n.splayerConnectionFailed,
        SPlayerErrorKind.http => l10n.splayerHttpError(error.statusCode ?? 0),
        SPlayerErrorKind.format => l10n.splayerInvalidResponse,
        SPlayerErrorKind.server => l10n.splayerServerError(error.message ?? ''),
      };
    }
    return l10n.splayerConnectionFailed;
  }

  Future<void> _send(Future<void> Function(SPlayerClient client) action) async {
    final client = _client;
    if (client == null) return;
    try {
      await action(client);
    } catch (error, stack) {
      ErrorLog.instance.reportHandled(error, stack);
      if (!mounted) return;
      setState(() {
        _pendingSeekMs = null;
        _pendingVolumePercent = null;
      });
      final message = _describeError(error);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
    await _refresh();
  }

  void _togglePlay() {
    final playing = _nowPlaying?.playing ?? _status?.state == 'playing';
    _send((client) => playing ? client.pause() : client.play());
  }

  void _seekTo(double value) {
    setState(() {
      _seeking = false;
      _pendingSeekMs = value.round();
    });
    _send((client) => client.seek(value.round()));
  }

  void _setVolume(double value) {
    setState(() {
      _volumeDragging = false;
      _pendingVolumePercent = value;
    });
    _send((client) => client.setVolume(value / 100));
  }

  int get _durationMs => _status?.durationMs ?? 0;

  double get _positionValue {
    if (_seeking) return _seekValue;
    final pending = _pendingSeekMs;
    if (pending != null) return pending.toDouble();
    return (_status?.positionMs ?? 0).toDouble();
  }

  double get _volumePercent {
    if (_volumeDragging) return _volumeValue;
    return _pendingVolumePercent ?? (_status?.volume ?? 0) * 100;
  }

  String _stateLabel(AppLocalizations l10n, String? state) {
    return switch (state) {
      'playing' => l10n.splayerStatePlaying,
      'paused' => l10n.splayerStatePaused,
      'stopped' => l10n.splayerStateStopped,
      'loading' => l10n.splayerStateLoading,
      _ => l10n.splayerStateIdle,
    };
  }

  Color _stateColor(ColorScheme scheme, String? state) {
    return switch (state) {
      'playing' => scheme.primary,
      'paused' => scheme.tertiary,
      _ => scheme.onSurfaceVariant,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final connected = _status != null;

    return ToolPage(
      title: l10n.splayerTitle,
      subtitle: l10n.splayerSubtitle,
      actions: [
        IconButton(
          tooltip: l10n.splayerRefresh,
          onPressed: _client == null ? null : _refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
        const SizedBox(width: 8),
      ],
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          _buildConnectionCard(context, connected),
          const SizedBox(height: 16),
          if (!connected)
            _buildPlaceholderCard(context)
          else
            _buildPlayerCard(context),
          if (_info != null) ...[
            const SizedBox(height: 16),
            SectionCard(
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.splayerInfoLine(
                        _info!.name,
                        _info!.version,
                        _info!.wsClients,
                      ),
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConnectionCard(BuildContext context, bool connected) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final statusColor = _error != null
        ? scheme.error
        : connected
        ? scheme.primary
        : scheme.onSurfaceVariant;
    final statusText = _error != null
        ? l10n.splayerDisconnected
        : _connecting
        ? l10n.splayerConnecting
        : connected
        ? l10n.splayerConnected
        : l10n.splayerDisconnected;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                statusText,
                style: textTheme.labelLarge?.copyWith(color: statusColor),
              ),
              const Spacer(),
              Text(
                l10n.splayerAutoRefresh,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _endpoint,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            onSubmitted: (_) => _connect(),
            decoration: InputDecoration(
              labelText: l10n.splayerEndpointLabel,
              hintText: '127.0.0.1:14558',
              prefixIcon: const Icon(Icons.dns_outlined),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 18,
                  color: scheme.error,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _error!,
                    style: textTheme.bodySmall?.copyWith(color: scheme.error),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            l10n.splayerEndpointHelp,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _connecting ? null : _connect,
              icon: _connecting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cable_rounded),
              label: Text(
                _connecting ? l10n.splayerConnecting : l10n.splayerConnect,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaceholderCard(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SectionCard(
      child: Column(
        children: [
          const SizedBox(height: 12),
          TonalIcon(
            icon: Icons.music_note_rounded,
            size: 64,
            background: scheme.surfaceContainerHighest,
            foreground: scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 16),
          Text(
            _error != null
                ? l10n.splayerDisconnected
                : _connecting
                ? l10n.splayerConnecting
                : l10n.splayerNoTrack,
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            _error != null ? l10n.splayerEndpointHelp : l10n.splayerNoTrackHint,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildPlayerCard(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final track = _nowPlaying?.track;
    final state = _nowPlaying?.state ?? _status?.state;
    final playing = _nowPlaying?.playing ?? false;
    final duration = _durationMs;
    final max = duration > 0 ? duration.toDouble() : 1.0;
    final speed = _nowPlaying?.speed ?? 1;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Cover(track: track),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _stateColor(
                              scheme,
                              state,
                            ).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            _stateLabel(l10n, state),
                            style: textTheme.labelSmall?.copyWith(
                              color: _stateColor(scheme, state),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if ((speed - 1).abs() > 0.001) ...[
                          const SizedBox(width: 8),
                          Text(
                            '${speed.toStringAsFixed(1)}x',
                            style: textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      track?.title ?? l10n.splayerNoTrack,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      (track?.artistLabel.isNotEmpty ?? false)
                          ? track!.artistLabel
                          : l10n.splayerUnknownArtist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (track?.album != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        track!.album!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Slider(
            value: _positionValue.clamp(0, max),
            max: max,
            onChangeStart: (value) => setState(() {
              _seeking = true;
              _seekValue = value;
            }),
            onChanged: (value) => setState(() => _seekValue = value),
            onChangeEnd: _seekTo,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Text(
                  _formatDuration(
                    (_seeking ? _seekValue : _positionValue).round(),
                  ),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                Text(
                  _formatDuration(duration),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton.filledTonal(
                tooltip: l10n.splayerPrevious,
                onPressed: () => _send((client) => client.previous()),
                icon: const Icon(Icons.skip_previous_rounded, size: 28),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 72,
                height: 72,
                child: FilledButton(
                  onPressed: _togglePlay,
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                  ),
                  child: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 38,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              IconButton.filledTonal(
                tooltip: l10n.splayerNext,
                onPressed: () => _send((client) => client.next()),
                icon: const Icon(Icons.skip_next_rounded, size: 28),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: l10n.splayerStop,
                onPressed: () => _send((client) => client.stop()),
                icon: const Icon(Icons.stop_rounded),
              ),
            ],
          ),
          const Divider(height: 28),
          Row(
            children: [
              Icon(
                _volumePercent <= 0
                    ? Icons.volume_off_rounded
                    : _volumePercent < 50
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              Expanded(
                child: Slider(
                  value: _volumePercent.clamp(0, 100),
                  max: 100,
                  onChangeStart: (value) => setState(() {
                    _volumeDragging = true;
                    _volumeValue = value;
                  }),
                  onChanged: (value) => setState(() => _volumeValue = value),
                  onChangeEnd: _setVolume,
                ),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  '${_volumePercent.round()}%',
                  textAlign: TextAlign.end,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.track});

  final SPlayerTrack? track;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(width: 104, height: 104, child: _buildImage(scheme)),
    );
  }

  Widget _buildImage(ColorScheme scheme) {
    final cover = track?.cover;
    if (cover != null) {
      if (cover.startsWith('http://') || cover.startsWith('https://')) {
        return Image.network(
          cover,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _placeholder(scheme),
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : _placeholder(scheme),
        );
      }
      if (cover.startsWith('data:image')) {
        final comma = cover.indexOf(',');
        if (comma > 0) {
          try {
            return Image.memory(
              base64Decode(cover.substring(comma + 1)),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _placeholder(scheme),
            );
          } on FormatException {
            // 损坏的 data URL 按无封面处理。
          }
        }
      }
    }
    return _placeholder(scheme);
  }

  Widget _placeholder(ColorScheme scheme) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primaryContainer, scheme.tertiaryContainer],
        ),
      ),
      child: Icon(
        Icons.music_note_rounded,
        size: 48,
        color: scheme.onPrimaryContainer,
      ),
    );
  }
}

String _formatDuration(int milliseconds) {
  final totalSeconds = (milliseconds < 0 ? 0 : milliseconds) ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${twoDigits(minutes)}:${twoDigits(seconds)}';
  }
  return '${twoDigits(minutes)}:${twoDigits(seconds)}';
}
