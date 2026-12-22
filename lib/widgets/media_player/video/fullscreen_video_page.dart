import 'dart:async';

import 'package:common_ui/common_ui.dart' show InteractionPageRouteBuilder;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:video_player/video_player.dart';
import 'package:volume_controller/volume_controller.dart';
import 'package:window_manager/window_manager.dart';

import '../../../l10n/s.dart';
import '../../../providers/preferences_provider.dart';
import '../../../services/window_state_service.dart';
import '../../../utils/layout_lock.dart';
import '../../../utils/platform_utils.dart';
import 'video_controls_overlay.dart';
import 'video_player_session.dart';

/// Fullscreen route acting as an independent lease tenant of
/// [VideoPlayerSession] so list recycling cannot dispose the active controller.
class FullscreenVideoPage extends StatefulWidget {
  const FullscreenVideoPage({
    super.key,
    required this.url,
    required this.registry,
    this.title,
  });

  final String url;
  final VideoSessionRegistry registry;
  final String? title;

  static Future<void> open(
    BuildContext context, {
    required String url,
    required VideoSessionRegistry registry,
    String? title,
  }) {
    return Navigator.of(context, rootNavigator: true).push(
      InteractionPageRouteBuilder<void>(
        opaque: true,
        barrierColor: Colors.black,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, _, _) =>
            FullscreenVideoPage(url: url, registry: registry, title: title),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  State<FullscreenVideoPage> createState() => _FullscreenVideoPageState();
}

class _FullscreenVideoPageState extends State<FullscreenVideoPage> {
  late final VideoSessionLease _lease;
  VideoPlayerSession get _session => _lease.session;

  bool _controlsVisible = true;
  Timer? _hideTimer;
  Timer? _hudTimer;
  VideoHudFeedback? _hud;

  // Mobile vertical-drag volume / brightness state
  bool _verticalDraggingBrightness = false;
  double _dragStartValue = 0.5;
  double _dragAccumulated = 0.0;
  bool _didChangeBrightness = false;

  // Desktop double-click detection
  Timer? _desktopClickTimer;

  // Horizontal swipe seek state
  bool _horizontalSeeking = false;
  Duration _seekStartPosition = Duration.zero;
  Duration _seekPreviewPosition = Duration.zero;

  Window? _desktopWindow;

  @override
  void initState() {
    super.initState();
    _lease = widget.registry.acquire(widget.url);
    _session.setFullscreen(true);
    _session.addListener(_onSessionChanged);
    LayoutLock.acquire();
    unawaited(_enterFullscreenChrome());
    _scheduleHideControls();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hudTimer?.cancel();
    _desktopClickTimer?.cancel();
    _session.removeListener(_onSessionChanged);
    _session.setFullscreen(false);
    unawaited(_exitFullscreenChrome());
    LayoutLock.release();
    _lease.release();
    super.dispose();
  }

  Future<void> _enterFullscreenChrome() async {
    if (PlatformUtils.isMobile) {
      try {
        VolumeController.instance.showSystemUI = false;
      } catch (_) {}
      try {
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.immersiveSticky,
        );
        final ar = _session.value.aspectRatio;
        if (_session.isInitialized && ar.isFinite && ar >= 1.0) {
          await SystemChrome.setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
        }
      } catch (_) {}
    } else if (PlatformUtils.isDesktop) {
      _desktopWindow = WindowStateService.instance.currentWindow;
      _desktopWindow?.isFullScreen = true;
    }
  }

  Future<void> _exitFullscreenChrome() async {
    if (PlatformUtils.isMobile) {
      if (_didChangeBrightness) {
        try {
          await ScreenBrightness.instance.resetApplicationScreenBrightness();
        } catch (_) {}
      }
      try {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await PreferencesNotifier.restoreOrientationLock();
      } catch (_) {}
    } else if (PlatformUtils.isDesktop) {
      _desktopWindow?.isFullScreen = false;
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    if (!_session.isPlaying) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _session.isPlaying) {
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

  void _showHud(VideoHudFeedback feedback, {bool autoClear = true}) {
    _hudTimer?.cancel();
    if (!mounted) return;
    setState(() => _hud = feedback);
    if (autoClear) {
      _hudTimer = Timer(const Duration(milliseconds: 900), () {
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

  Future<void> _handleDoubleTapZone(
    TapDownDetails details,
    double width,
  ) async {
    if (PlatformUtils.isDesktop) {
      Navigator.of(context).maybePop();
      return;
    }
    final x = details.localPosition.dx;
    if (x < width * 0.35) {
      await _session.seekRelative(const Duration(seconds: -10));
      if (!mounted) return;
      _showHud(
        VideoHudFeedback(
          kind: VideoHudKind.seek,
          label: context.l10n.videoPlayer_seekBackward(10),
        ),
      );
    } else if (x > width * 0.65) {
      await _session.seekRelative(const Duration(seconds: 10));
      if (!mounted) return;
      _showHud(
        VideoHudFeedback(
          kind: VideoHudKind.seek,
          label: context.l10n.videoPlayer_seekForward(10),
        ),
      );
    } else {
      await _session.togglePlayPause();
      _onInteraction();
    }
  }

  Future<void> _onVerticalDragStart(
    DragStartDetails details,
    double width,
  ) async {
    if (!PlatformUtils.isMobile) return;
    _verticalDraggingBrightness = details.localPosition.dx < width / 2;
    _dragAccumulated = 0.0;
    try {
      if (_verticalDraggingBrightness) {
        _dragStartValue = await ScreenBrightness.instance.application;
      } else {
        _dragStartValue = await VolumeController.instance.getVolume();
      }
    } catch (_) {
      _dragStartValue = _session.volume;
    }
  }

  Future<void> _onVerticalDragUpdate(
    DragUpdateDetails details,
    double height,
  ) async {
    if (!PlatformUtils.isMobile || height <= 0) return;
    _dragAccumulated -= details.delta.dy / (height * 0.7);
    final next = (_dragStartValue + _dragAccumulated).clamp(0.0, 1.0);
    final percent = (next * 100).round();
    if (_verticalDraggingBrightness) {
      try {
        await ScreenBrightness.instance.setApplicationScreenBrightness(next);
        _didChangeBrightness = true;
      } catch (_) {}
      if (!mounted) return;
      _showHud(
        VideoHudFeedback(
          kind: VideoHudKind.brightness,
          label: '${context.l10n.videoPlayer_brightnessLabel} $percent%',
          progress: next,
        ),
        autoClear: false,
      );
    } else {
      try {
        await VolumeController.instance.setVolume(next);
      } catch (_) {
        unawaited(_session.setVolume(next));
      }
      if (!mounted) return;
      _showHud(
        VideoHudFeedback(
          kind: VideoHudKind.volume,
          label: '${context.l10n.videoPlayer_volumeLabel} $percent%',
          progress: next,
        ),
        autoClear: false,
      );
    }
  }

  void _onVerticalDragEnd(DragEndDetails _) {
    if (!PlatformUtils.isMobile) return;
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 700), _clearHud);
  }

  void _onHorizontalDragStart(DragStartDetails details, double width) {
    if (!_session.isInitialized || _session.duration == Duration.zero) return;
    // Leave 24px edges free for system back gestures on mobile.
    if (PlatformUtils.isMobile &&
        (details.localPosition.dx < 24 ||
            details.localPosition.dx > width - 24)) {
      return;
    }
    _horizontalSeeking = true;
    _seekStartPosition = _session.position;
    _seekPreviewPosition = _seekStartPosition;
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details, double width) {
    if (!_horizontalSeeking || width <= 0) return;
    final deltaSeconds = (details.delta.dx / width) * 90.0;
    final nextMs =
        _seekPreviewPosition.inMilliseconds + (deltaSeconds * 1000).round();
    final clampedMs = nextMs.clamp(0, _session.duration.inMilliseconds);
    _seekPreviewPosition = Duration(milliseconds: clampedMs);
    _showHud(
      VideoHudFeedback(
        kind: VideoHudKind.seek,
        label:
            '${VideoPlayerSession.formatDuration(_seekPreviewPosition)} / '
            '${VideoPlayerSession.formatDuration(_session.duration)}',
      ),
      autoClear: false,
    );
  }

  void _onHorizontalDragEnd(DragEndDetails _) {
    if (!_horizontalSeeking) return;
    _horizontalSeeking = false;
    unawaited(_session.seekTo(_seekPreviewPosition));
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 600), _clearHud);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (!PlatformUtils.isDesktop || event is! PointerScrollEvent) return;
    final delta = event.scrollDelta.dy > 0 ? -0.05 : 0.05;
    final next = (_session.volume + delta).clamp(0.0, 1.0);
    unawaited(_session.adjustVolume(delta));
    _showHud(
      VideoHudFeedback(
        kind: VideoHudKind.volume,
        label: '${context.l10n.videoPlayer_volumeLabel} ${(next * 100).round()}%',
        progress: next,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final raw = _session.rawController;
    final aspectRatio = _session.value.aspectRatio;
    final safeRatio =
        aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 16 / 9;

    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: LayoutBuilder(
          builder: (context, constraints) {
            return MouseRegion(
              onHover: PlatformUtils.isDesktop
                  ? (_) => _onInteraction()
                  : null,
              onExit: PlatformUtils.isDesktop && _session.isPlaying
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
                          unawaited(_session.togglePlayPause());
                          _onInteraction();
                        },
                      );
                    } else {
                      setState(() => _controlsVisible = !_controlsVisible);
                      if (_controlsVisible) _scheduleHideControls();
                    }
                  },
                  onDoubleTapDown: (details) {
                    _desktopClickTimer?.cancel();
                    unawaited(
                      _handleDoubleTapZone(details, constraints.maxWidth),
                    );
                  },
                  onDoubleTap: () {},
                  onLongPressStart: (_) {
                    if (PlatformUtils.isMobile) {
                      HapticFeedback.lightImpact();
                    }
                    unawaited(_session.startLongPressSpeed());
                    _showHud(
                      VideoHudFeedback(
                        kind: VideoHudKind.speed2x,
                        label: context.l10n.videoPlayer_speed2xHold,
                      ),
                      autoClear: false,
                    );
                  },
                  onLongPressEnd: (_) {
                    unawaited(_session.endLongPressSpeed());
                    _clearHud();
                  },
                  onVerticalDragStart: (d) =>
                      unawaited(_onVerticalDragStart(d, constraints.maxWidth)),
                  onVerticalDragUpdate: (d) => unawaited(
                    _onVerticalDragUpdate(d, constraints.maxHeight),
                  ),
                  onVerticalDragEnd: _onVerticalDragEnd,
                  onHorizontalDragStart: (d) =>
                      _onHorizontalDragStart(d, constraints.maxWidth),
                  onHorizontalDragUpdate: (d) =>
                      _onHorizontalDragUpdate(d, constraints.maxWidth),
                  onHorizontalDragEnd: _onHorizontalDragEnd,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(
                        child: raw != null && _session.isInitialized
                            ? AspectRatio(
                                aspectRatio: safeRatio,
                                child: VideoPlayer(raw),
                              )
                            : const CircularProgressIndicator(
                                color: Colors.white,
                              ),
                      ),
                      VideoControlsOverlay(
                        session: _session,
                        visible: _controlsVisible,
                        isFullscreen: true,
                        title: widget.title,
                        hudFeedback: _hud,
                        onInteraction: _onInteraction,
                        onToggleFullscreen: () =>
                            Navigator.of(context).maybePop(),
                        onBack: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
