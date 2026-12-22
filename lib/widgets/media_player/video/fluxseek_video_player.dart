import 'package:app_icons/app_icons.dart';
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../../l10n/s.dart';
import '../../../services/navigation/app_route_observer.dart';
import '../../../utils/platform_utils.dart';
import 'fullscreen_video_page.dart';
import 'video_controls_overlay.dart';
import 'video_player_session.dart';

/// Cross-platform inline video player powered by [VideoPlayerSession].
///
/// Features:
/// - Reference-counted session lease shared with [FullscreenVideoPage].
/// - Progress scrub preview, playback speed menu (0.5x–2.0x), resume toast.
/// - Mobile double-tap +/-10s seek, long-press 2.0x, fullscreen vertical-drag
///   brightness & volume gestures (via `screen_brightness` &
///   `volume_controller`, guarded by [PlatformUtils.isMobile]).
/// - Desktop hover controls, single-click play/pause, double-click fullscreen,
///   long-press 2.0x, and mouse scroll-wheel volume adjustment.
/// - Actionable error UI when a source fails or `libmpv` is missing on desktop.
class FluxSeekVideoPlayer extends StatefulWidget {
  const FluxSeekVideoPlayer({
    super.key,
    required this.url,
    this.aspectRatio = 16 / 9,
    this.autoResize = true,
    this.autoplay = false,
    this.controls = true,
    this.loop = false,
    this.poster,
    this.title,
    this.loadingBuilder,
    this.errorBuilder,
    this.registry,
  });

  final String url;
  final double aspectRatio;
  final bool autoResize;
  final bool autoplay;
  final bool controls;
  final bool loop;
  final Widget? poster;
  final String? title;
  final Widget Function(BuildContext context, String url, Widget child)?
  loadingBuilder;
  final Widget Function(BuildContext context, String url, dynamic error)?
  errorBuilder;
  final VideoSessionRegistry? registry;

  @override
  State<FluxSeekVideoPlayer> createState() => _FluxSeekVideoPlayerState();
}

class _FluxSeekVideoPlayerState extends State<FluxSeekVideoPlayer>
    with RouteAware {
  late VideoSessionRegistry _registry;
  VideoSessionLease? _lease;
  VideoPlayerSession? get _session => _lease?.session;

  bool _controlsVisible = true;
  bool _pausedByRouteOverlay = false;
  Timer? _hideTimer;
  Timer? _hudTimer;
  Timer? _desktopClickTimer;
  VideoHudFeedback? _hud;

  @override
  void initState() {
    super.initState();
    _registry = widget.registry ?? VideoSessionRegistry.instance;
    _attachSession();
  }

  @override
  void didUpdateWidget(covariant FluxSeekVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.registry != widget.registry) {
      _detachSession();
      _registry = widget.registry ?? VideoSessionRegistry.instance;
      _attachSession();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) {
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    final session = _session;
    // Exempt fullscreen transition so playback continues seamlessly.
    if (session == null || session.fullscreenNotifier.value) return;
    if (session.isPlaying) {
      unawaited(session.pause());
      _pausedByRouteOverlay = true;
    }
  }

  @override
  void didPopNext() {
    if (_pausedByRouteOverlay) {
      _pausedByRouteOverlay = false;
      unawaited(_session?.play());
    }
  }

  void _attachSession() {
    final lease = _registry.acquire(widget.url, loop: widget.loop);
    _lease = lease;
    final session = lease.session;
    session.addListener(_onSessionChanged);
    session.fullscreenNotifier.addListener(_onFullscreenChanged);
    unawaited(_initAndMaybeAutoplay(session));
  }

  Future<void> _initAndMaybeAutoplay(VideoPlayerSession session) async {
    await session.ensureInitialized();
    if (!mounted || !identical(_session, session)) return;
    if (session.consumeResumeNotice()) {
      _showHud(
        VideoHudFeedback(
          kind: VideoHudKind.resume,
          label: context.l10n.videoPlayer_resumedFrom(
            VideoPlayerSession.formatDuration(session.resumedPosition!),
          ),
        ),
        duration: const Duration(seconds: 2),
      );
    }
    if (widget.autoplay && !session.isPlaying && session.isInitialized) {
      await session.play();
    }
  }

  void _detachSession() {
    _hideTimer?.cancel();
    _hudTimer?.cancel();
    _desktopClickTimer?.cancel();
    final session = _session;
    session?.removeListener(_onSessionChanged);
    session?.fullscreenNotifier.removeListener(_onFullscreenChanged);
    _lease?.release();
    _lease = null;
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _detachSession();
    super.dispose();
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  void _onFullscreenChanged() {
    if (mounted) setState(() {});
  }

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    if (_session?.isPlaying != true) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _session?.isPlaying == true) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _onInteraction() {
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _scheduleHideControls();
  }

  void _showHud(
    VideoHudFeedback feedback, {
    Duration duration = const Duration(milliseconds: 900),
    bool autoClear = true,
  }) {
    _hudTimer?.cancel();
    if (!mounted) return;
    setState(() => _hud = feedback);
    if (autoClear) {
      _hudTimer = Timer(duration, () {
        if (mounted) setState(() => _hud = null);
      });
    }
  }

  void _clearHud() {
    _hudTimer?.cancel();
    if (mounted && _hud != null) {
      setState(() => _hud = null);
    }
  }

  void _openFullscreen() {
    unawaited(
      FullscreenVideoPage.open(
        context,
        url: widget.url,
        registry: _registry,
        title: widget.title,
      ),
    );
  }

  void _onPointerSignal(PointerSignalEvent event) {
    final session = _session;
    if (!PlatformUtils.isDesktop ||
        session == null ||
        event is! PointerScrollEvent) {
      return;
    }
    final delta = event.scrollDelta.dy > 0 ? -0.05 : 0.05;
    final next = (session.volume + delta).clamp(0.0, 1.0);
    unawaited(session.adjustVolume(delta));
    _showHud(
      VideoHudFeedback(
        kind: VideoHudKind.volume,
        label: '${context.l10n.videoPlayer_volumeLabel} ${(next * 100).round()}%',
        progress: next,
      ),
    );
  }

  Future<void> _handleDoubleTap(
    TapDownDetails details,
    double width,
  ) async {
    final session = _session;
    if (session == null || !session.isInitialized) return;
    if (PlatformUtils.isDesktop) {
      _openFullscreen();
      return;
    }
    final x = details.localPosition.dx;
    if (x < width * 0.35) {
      await session.seekRelative(const Duration(seconds: -10));
      if (!mounted) return;
      _showHud(
        VideoHudFeedback(
          kind: VideoHudKind.seek,
          label: context.l10n.videoPlayer_seekBackward(10),
        ),
      );
    } else if (x > width * 0.65) {
      await session.seekRelative(const Duration(seconds: 10));
      if (!mounted) return;
      _showHud(
        VideoHudFeedback(
          kind: VideoHudKind.seek,
          label: context.l10n.videoPlayer_seekForward(10),
        ),
      );
    } else {
      await session.togglePlayPause();
      _onInteraction();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final knownRatio = _registry.knownAspectRatios[widget.url];
    final liveRatio = session?.isInitialized == true
        ? session!.value.aspectRatio
        : null;
    final resolvedRatio =
        (widget.autoResize ? (liveRatio ?? knownRatio) : null) ??
        widget.aspectRatio;
    final safeRatio = resolvedRatio.isFinite && resolvedRatio > 0
        ? resolvedRatio
        : 16 / 9;

    return AspectRatio(
      aspectRatio: safeRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: Colors.black,
          child: _buildBody(context, session),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, VideoPlayerSession? session) {
    if (session == null) {
      return const SizedBox.shrink();
    }

    if (session.hasError) {
      return _buildErrorState(context, session);
    }

    if (!session.isInitialized) {
      Widget placeholder = widget.poster != null
          ? Stack(
              fit: StackFit.expand,
              children: [
                Center(child: widget.poster),
                const ColoredBox(
                  color: Colors.black38,
                  child: Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  ),
                ),
              ],
            )
          : const Center(
              child: CircularProgressIndicator(color: Colors.white),
            );
      if (widget.loadingBuilder != null) {
        placeholder = widget.loadingBuilder!(context, widget.url, placeholder);
      }
      return placeholder;
    }

    // Avoid dual-attaching the same VideoPlayer texture while fullscreen owns it.
    if (session.fullscreenNotifier.value) {
      return Center(
        child: InkWell(
          onTap: _openFullscreen,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Symbols.open_in_full_rounded,
                  color: Colors.white70,
                  size: 28,
                ),
                const SizedBox(height: 8),
                Text(
                  context.l10n.videoPlayer_playingInFullscreen,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final raw = session.rawController;
    final videoSurface = raw != null
        ? Center(
            child: AspectRatio(
              aspectRatio:
                  session.value.aspectRatio.isFinite &&
                      session.value.aspectRatio > 0
                  ? session.value.aspectRatio
                  : widget.aspectRatio,
              child: VideoPlayer(raw),
            ),
          )
        : const SizedBox.shrink();

    if (!widget.controls) {
      return videoSurface;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return MouseRegion(
          onHover: PlatformUtils.isDesktop ? (_) => _onInteraction() : null,
          onExit: PlatformUtils.isDesktop && session.isPlaying
              ? (_) => setState(() => _controlsVisible = false)
              : null,
          child: Listener(
            onPointerSignal: _onPointerSignal,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (PlatformUtils.isDesktop) {
                  _desktopClickTimer?.cancel();
                  _desktopClickTimer = Timer(
                    const Duration(milliseconds: 220),
                    () {
                      unawaited(session.togglePlayPause());
                      _onInteraction();
                    },
                  );
                } else {
                  setState(() => _controlsVisible = !_controlsVisible);
                  if (_controlsVisible) _scheduleHideControls();
                }
              },
              onDoubleTapDown: (d) {
                _desktopClickTimer?.cancel();
                unawaited(_handleDoubleTap(d, constraints.maxWidth));
              },
              onDoubleTap: () {},
              onLongPressStart: (_) {
                if (PlatformUtils.isMobile) {
                  HapticFeedback.lightImpact();
                }
                unawaited(session.startLongPressSpeed());
                _showHud(
                  VideoHudFeedback(
                    kind: VideoHudKind.speed2x,
                    label: context.l10n.videoPlayer_speed2xHold,
                  ),
                  autoClear: false,
                );
              },
              onLongPressEnd: (_) {
                unawaited(session.endLongPressSpeed());
                _clearHud();
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  videoSurface,
                  VideoControlsOverlay(
                    session: session,
                    visible: _controlsVisible,
                    isFullscreen: false,
                    title: widget.title,
                    hudFeedback: _hud,
                    onInteraction: _onInteraction,
                    onToggleFullscreen: _openFullscreen,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildErrorState(BuildContext context, VideoPlayerSession session) {
    final err = session.error ?? session.value.errorDescription;
    final missingLibmpv =
        PlatformUtils.isDesktop && VideoPlayerSession.isMissingLibmpvError(err);
    final l10n = context.l10n;
    final detailText = missingLibmpv
        ? l10n.videoPlayer_errorLibmpvMissing
        : l10n.videoPlayer_errorSourceFailed('${err ?? ''}');

    return Container(
      padding: const EdgeInsets.all(16),
      color: const Color(0xFF161618),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              missingLibmpv
                  ? Symbols.extension_off_rounded
                  : Symbols.error_rounded,
              color: Colors.amberAccent,
              size: 32,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.videoPlayer_errorTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              detailText,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => unawaited(session.retry()),
                  icon: const Icon(Symbols.refresh_rounded, size: 16),
                  label: Text(l10n.videoPlayer_errorRetry),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final uri = Uri.tryParse(widget.url);
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                  icon: const Icon(Symbols.open_in_new_rounded, size: 16),
                  label: Text(l10n.videoPlayer_openExternal),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white30),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
