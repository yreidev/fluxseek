import 'package:app_icons/app_icons.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import 'video_player_session.dart';

/// Transient feedback banner displayed during scrub, volume, brightness, or
/// speed gestures.
enum VideoHudKind { volume, brightness, seek, speed2x, resume }

@immutable
class VideoHudFeedback {
  const VideoHudFeedback({
    required this.kind,
    required this.label,
    this.progress,
  });

  final VideoHudKind kind;
  final String label;
  final double? progress;
}

/// Overlay controls rendered on top of the active video surface.
class VideoControlsOverlay extends StatefulWidget {
  const VideoControlsOverlay({
    super.key,
    required this.session,
    required this.visible,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    required this.onInteraction,
    this.onBack,
    this.hudFeedback,
    this.title,
  });

  final VideoPlayerSession session;
  final bool visible;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onInteraction;
  final VoidCallback? onBack;
  final VideoHudFeedback? hudFeedback;
  final String? title;

  @override
  State<VideoControlsOverlay> createState() => _VideoControlsOverlayState();
}

class _VideoControlsOverlayState extends State<VideoControlsOverlay> {
  bool _isScrubbing = false;
  double _scrubRatio = 0.0;
  bool _showVolumeSlider = false;

  void _onScrubStart(double ratio) {
    widget.onInteraction();
    setState(() {
      _isScrubbing = true;
      _scrubRatio = ratio.clamp(0.0, 1.0);
    });
  }

  void _onScrubUpdate(double ratio) {
    widget.onInteraction();
    setState(() {
      _scrubRatio = ratio.clamp(0.0, 1.0);
    });
  }

  void _onScrubEnd(Duration totalDuration) {
    widget.onInteraction();
    final target = Duration(
      milliseconds: (totalDuration.inMilliseconds * _scrubRatio).round(),
    );
    setState(() {
      _isScrubbing = false;
    });
    unawaited(widget.session.seekTo(target));
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final val = session.value;
    final duration = val.duration;
    final position = val.position;
    final durationMs = duration.inMilliseconds;
    final currentRatio = durationMs > 0
        ? (position.inMilliseconds / durationMs).clamp(0.0, 1.0)
        : 0.0;
    final displayRatio = _isScrubbing ? _scrubRatio : currentRatio;
    final previewPosition = Duration(
      milliseconds: (durationMs * displayRatio).round(),
    );

    final bufferedRatio = _computeBufferedRatio(val, durationMs);
    final showControls = widget.visible || _isScrubbing || !session.isPlaying;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Top & bottom scrim + controls
        IgnorePointer(
          ignoring: !showControls,
          child: AnimatedOpacity(
            opacity: showControls ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 180),
            child: Column(
              children: [
                // Top bar
                _buildTopBar(context),
                // Center play/pause & buffering
                Expanded(child: _buildCenterButton(context, session)),
                // Bottom bar
                _buildBottomBar(
                  context,
                  session: session,
                  displayRatio: displayRatio,
                  bufferedRatio: bufferedRatio,
                  previewPosition: previewPosition,
                  duration: duration,
                ),
              ],
            ),
          ),
        ),

        // Buffering spinner shown even when controls auto-hide.
        if (!showControls && session.isBuffering && session.isInitialized)
          const Center(
            child: SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Colors.white70,
              ),
            ),
          ),

        // Gesture / resume HUD feedback.
        if (widget.hudFeedback != null) _buildHudBadge(widget.hudFeedback!),
      ],
    );
  }

  double _computeBufferedRatio(dynamic value, int durationMs) {
    if (durationMs <= 0) return 0.0;
    final ranges = value.buffered as List;
    if (ranges.isEmpty) return 0.0;
    final endMs = (ranges.last.end as Duration).inMilliseconds;
    return (endMs / durationMs).clamp(0.0, 1.0);
  }

  Widget _buildTopBar(BuildContext context) {
    final hasLeading = widget.onBack != null || widget.isFullscreen;
    final hasTitle = widget.title != null && widget.title!.isNotEmpty;
    if (!hasLeading && !hasTitle) return const SizedBox.shrink();

    return Container(
      padding: EdgeInsets.fromLTRB(
        8,
        widget.isFullscreen ? MediaQuery.paddingOf(context).top + 4 : 4,
        12,
        12,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black54, Colors.transparent],
        ),
      ),
      child: Row(
        children: [
          if (hasLeading)
            IconButton(
              icon: const Icon(Symbols.arrow_back_rounded, color: Colors.white),
              tooltip: context.l10n.videoPlayer_exitFullscreen,
              onPressed: () {
                widget.onInteraction();
                (widget.onBack ?? widget.onToggleFullscreen).call();
              },
            ),
          if (hasTitle)
            Expanded(
              child: Text(
                widget.title!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCenterButton(BuildContext context, VideoPlayerSession session) {
    if (session.isBuffering || session.isInitializing) {
      return const Center(
        child: SizedBox(
          width: 40,
          height: 40,
          child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
        ),
      );
    }

    return Center(
      child: Material(
        color: Colors.black45,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            widget.onInteraction();
            unawaited(session.togglePlayPause());
          },
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(
              session.isPlaying
                  ? Symbols.pause_rounded
                  : Symbols.play_arrow_rounded,
              color: Colors.white,
              size: widget.isFullscreen ? 44 : 32,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(
    BuildContext context, {
    required VideoPlayerSession session,
    required double displayRatio,
    required double bufferedRatio,
    required Duration previewPosition,
    required Duration duration,
  }) {
    final l10n = context.l10n;
    final bottomPad = widget.isFullscreen
        ? MediaQuery.paddingOf(context).bottom + 6
        : 4.0;

    return Container(
      padding: EdgeInsets.fromLTRB(8, 12, 8, bottomPad),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Progress scrub bar with floating preview bubble.
          _ScrubProgressBar(
            ratio: displayRatio,
            bufferedRatio: bufferedRatio,
            duration: duration,
            isScrubbing: _isScrubbing,
            previewLabel: VideoPlayerSession.formatDuration(previewPosition),
            onScrubStart: _onScrubStart,
            onScrubUpdate: _onScrubUpdate,
            onScrubEnd: () => _onScrubEnd(duration),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              // Play / Pause
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 22,
                color: Colors.white,
                tooltip: session.isPlaying
                    ? l10n.videoPlayer_pause
                    : l10n.videoPlayer_play,
                icon: Icon(
                  session.isPlaying
                      ? Symbols.pause_rounded
                      : Symbols.play_arrow_rounded,
                ),
                onPressed: () {
                  widget.onInteraction();
                  unawaited(session.togglePlayPause());
                },
              ),
              // Time label
              Text(
                '${VideoPlayerSession.formatDuration(previewPosition)} / '
                '${VideoPlayerSession.formatDuration(duration)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              // Desktop-friendly inline volume slider toggle
              if (_showVolumeSlider)
                SizedBox(
                  width: 84,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 2.5,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 5,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 10,
                      ),
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white30,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      value: session.volume,
                      onChanged: (v) {
                        widget.onInteraction();
                        unawaited(session.setVolume(v));
                      },
                    ),
                  ),
                ),
              // Mute toggle
              MouseRegion(
                onEnter: (_) => setState(() => _showVolumeSlider = true),
                onExit: (_) => setState(() => _showVolumeSlider = false),
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 20,
                  color: Colors.white,
                  tooltip: session.isMuted
                      ? l10n.videoPlayer_unmute
                      : l10n.videoPlayer_mute,
                  icon: Icon(
                    session.isMuted
                        ? Symbols.volume_off_rounded
                        : session.volume < 0.5
                        ? Symbols.volume_down_rounded
                        : Symbols.volume_up_rounded,
                  ),
                  onPressed: () {
                    widget.onInteraction();
                    unawaited(session.toggleMute());
                  },
                ),
              ),
              // Playback speed menu (0.5x – 2.0x)
              PopupMenuButton<double>(
                tooltip: l10n.videoPlayer_speedLabel,
                onOpened: widget.onInteraction,
                onSelected: (speed) {
                  widget.onInteraction();
                  unawaited(session.setPlaybackSpeed(speed));
                },
                itemBuilder: (_) => VideoPlayerSession.speedPresets
                    .map(
                      (speed) => PopupMenuItem<double>(
                        value: speed,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if ((session.playbackSpeed - speed).abs() < 0.01)
                              const Icon(Symbols.check_rounded, size: 16)
                            else
                              const SizedBox(width: 16),
                            const SizedBox(width: 6),
                            Text('${_formatSpeed(speed)}x'),
                          ],
                        ),
                      ),
                    )
                    .toList(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Text(
                    '${_formatSpeed(session.playbackSpeed)}x',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              // Fullscreen button
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 22,
                color: Colors.white,
                tooltip: widget.isFullscreen
                    ? l10n.videoPlayer_exitFullscreen
                    : l10n.videoPlayer_fullscreen,
                icon: Icon(
                  widget.isFullscreen
                      ? Symbols.fullscreen_exit_rounded
                      : Symbols.fullscreen_rounded,
                ),
                onPressed: () {
                  widget.onInteraction();
                  widget.onToggleFullscreen();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHudBadge(VideoHudFeedback feedback) {
    final icon = switch (feedback.kind) {
      VideoHudKind.volume =>
        (feedback.progress ?? 1.0) <= 0.001
            ? Symbols.volume_off_rounded
            : Symbols.volume_up_rounded,
      VideoHudKind.brightness => Symbols.brightness_6_rounded,
      VideoHudKind.seek => Symbols.fast_forward_rounded,
      VideoHudKind.speed2x => Symbols.speed_rounded,
      VideoHudKind.resume => Symbols.history_rounded,
    };

    final alignment = switch (feedback.kind) {
      VideoHudKind.speed2x => const Alignment(0, -0.78),
      VideoHudKind.resume => const Alignment(0, 0.55),
      _ => Alignment.center,
    };

    return IgnorePointer(
      child: Align(
        alignment: alignment,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Text(
                feedback.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (feedback.progress != null) ...[
                const SizedBox(width: 10),
                SizedBox(
                  width: 68,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: feedback.progress!.clamp(0.0, 1.0),
                      minHeight: 4,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation(Colors.white),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _formatSpeed(double speed) {
    if (speed == speed.roundToDouble()) return speed.toStringAsFixed(1);
    return speed.toString();
  }
}

class _ScrubProgressBar extends StatelessWidget {
  const _ScrubProgressBar({
    required this.ratio,
    required this.bufferedRatio,
    required this.duration,
    required this.isScrubbing,
    required this.previewLabel,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  final double ratio;
  final double bufferedRatio;
  final Duration duration;
  final bool isScrubbing;
  final String previewLabel;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final VoidCallback onScrubEnd;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.clamp(1.0, double.infinity);
        final thumbX = (width * ratio).clamp(6.0, width - 6.0);

        double dxToRatio(double dx) => (dx / width).clamp(0.0, 1.0);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) =>
              onScrubStart(dxToRatio(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) =>
              onScrubUpdate(dxToRatio(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => onScrubEnd(),
          onTapUp: (d) {
            onScrubStart(dxToRatio(d.localPosition.dx));
            onScrubEnd();
          },
          child: SizedBox(
            height: 28,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                // Floating scrub preview bubble.
                if (isScrubbing)
                  Positioned(
                    bottom: 26,
                    left: (thumbX - 28).clamp(
                      0.0,
                      (width - 56).clamp(0.0, double.infinity),
                    ),
                    child: Container(
                      width: 56,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        previewLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                // Track background
                Container(
                  height: isScrubbing ? 5 : 3,
                  width: width,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                // Buffered bar
                Container(
                  height: isScrubbing ? 5 : 3,
                  width: width * bufferedRatio,
                  decoration: BoxDecoration(
                    color: Colors.white54,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                // Played bar
                Container(
                  height: isScrubbing ? 5 : 3,
                  width: width * ratio,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                // Thumb
                Positioned(
                  left: thumbX - (isScrubbing ? 7 : 5),
                  child: Container(
                    width: isScrubbing ? 14 : 10,
                    height: isScrubbing ? 14 : 10,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black45,
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
