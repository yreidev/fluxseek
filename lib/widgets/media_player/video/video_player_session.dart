import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'playback_position_store.dart';

/// 5-platform video backend strategy & compatibility notes:
///
/// 1. Android / iOS / macOS:
///    Use official `video_player` native backends (`video_player_android`,
///    `video_player_avfoundation`).
///
/// 2. Windows / Linux:
///    Use `video_player_media_kit` (`^2.0.0`) initialized in `lib/main.dart`:
///      `VideoPlayerMediaKit.ensureInitialized(windows: true, linux: true);`
///    - Windows bundles `libmpv-2.dll` via `media_kit_libs_windows_video`
///      (shared with `just_audio_media_kit` if enabled).
///    - Linux uses `media_kit_libs_linux` (`^1.2.1`) to dlopen system
///      `libmpv.so.2` at runtime (e.g. `pacman -S mpv` / `apt install libmpv2`).
///    - OFFLINE / FLATPAK BUILD RISK: `media_kit_libs_linux-1.2.1`
///      `linux/CMakeLists.txt` defaults to `MIMALLOC_USE_STATIC_LIBS=ON` and
///      executes `file(DOWNLOAD ...)` for `mimalloc-2.1.2.tar.gz`
///      (MD5 `5179c8f5cf1237d2300e2d8559a7bc55`) during CMake configure.
///      Offline/Flatpak builds fail unless `scripts/ci/linux/patch_plugins.sh`
///      patches it to a vendored tarball or sets `MIMALLOC_USE_STATIC_LIBS=OFF`.
///
/// 3. `video_player_android` 2.12.4 vs 2.13.0 compatibility note:
///    Upstream `fluxdo`'s vendored `third_party/video_player_android` crop /
///    HDR `VideoSurfaceBridge` + `AndroidHdrSurfaceScope` patch targets
///    `2.12.4` (Java native implementation). `fluxseek` currently locks
///    `video_player_android: 2.13.0`, whose CHANGELOG states:
///      "Converts native implementation code to Kotlin."
///    Do NOT blindly copy the 2.12.4 Java patch over 2.13.0 — either port the
///    bridge to Kotlin 2.13.0 or deliberately pin `2.12.4` and verify AGP 9 /
///    Built-in Kotlin compatibility.

/// Thin abstraction over [VideoPlayerController] enabling pure unit tests.
abstract class VideoControllerHandle {
  ValueListenable<VideoPlayerValue> get valueListenable;
  VideoPlayerValue get value;

  /// Underlying [VideoPlayerController] for rendering [VideoPlayer], or `null`
  /// in headless tests.
  VideoPlayerController? get rawController;

  Future<void> initialize();
  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(Duration position);
  Future<void> setPlaybackSpeed(double speed);
  Future<void> setVolume(double volume);
  Future<void> setLooping(bool looping);
  Future<void> dispose();
}

class _RealVideoControllerHandle implements VideoControllerHandle {
  _RealVideoControllerHandle(this._controller);

  final VideoPlayerController _controller;

  @override
  ValueListenable<VideoPlayerValue> get valueListenable => _controller;

  @override
  VideoPlayerValue get value => _controller.value;

  @override
  VideoPlayerController get rawController => _controller;

  @override
  Future<void> initialize() => _controller.initialize();

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Future<void> setPlaybackSpeed(double speed) =>
      _controller.setPlaybackSpeed(speed);

  @override
  Future<void> setVolume(double volume) => _controller.setVolume(volume);

  @override
  Future<void> setLooping(bool looping) => _controller.setLooping(looping);

  @override
  Future<void> dispose() => _controller.dispose();
}

typedef VideoControllerFactory = VideoControllerHandle Function(String url);
typedef WakelockToggle = Future<void> Function(bool enable);

VideoControllerHandle defaultVideoControllerFactory(String url) {
  final uri = Uri.parse(url);
  return _RealVideoControllerHandle(VideoPlayerController.networkUrl(uri));
}

Future<void> defaultWakelockToggle(bool enable) async {
  try {
    await WakelockPlus.toggle(enable: enable);
  } catch (e) {
    debugPrint('[VideoPlayerSession] WakelockPlus.toggle($enable) failed: $e');
  }
}

/// Idempotent lease returned by [VideoPlayerSession.acquireLease].
///
/// Inline and fullscreen widgets each hold their own lease so list recycling
/// (`cacheExtent` eviction) never disposes a controller still mounted in
/// fullscreen. Calling [release] more than once is a safe no-op.
class VideoSessionLease {
  VideoSessionLease._(this.session);

  final VideoPlayerSession session;
  bool _released = false;

  bool get isReleased => _released;

  void release() {
    if (_released) return;
    _released = true;
    session._releaseLease();
  }
}

/// Global registry indexing active [VideoPlayerSession] instances by URL.
class VideoSessionRegistry {
  VideoSessionRegistry({
    VideoControllerFactory? controllerFactory,
    PlaybackPositionStore? positionStore,
    WakelockToggle? wakelockToggle,
  }) : _controllerFactory = controllerFactory ?? defaultVideoControllerFactory,
       _positionStore = positionStore ?? PlaybackPositionStore.instance,
       _wakelockToggle = wakelockToggle ?? defaultWakelockToggle;

  static final VideoSessionRegistry instance = VideoSessionRegistry();

  /// Cached real aspect ratios keyed by video URL so returning inline widgets
  /// can expand smoothly without layout jumps.
  final Map<String, double> knownAspectRatios = {};

  final Map<String, VideoPlayerSession> _sessions = {};
  final VideoControllerFactory _controllerFactory;
  final PlaybackPositionStore _positionStore;
  final WakelockToggle _wakelockToggle;

  int get activeSessionCount => _sessions.length;

  /// Returns an existing session for [url] or creates a new one, acquiring a
  /// lease immediately.
  VideoSessionLease acquire(String url, {bool loop = false}) {
    final existing = _sessions[url];
    if (existing != null && !existing.isDisposed) {
      return existing.acquireLease();
    }
    final session = VideoPlayerSession._(
      url: url,
      loop: loop,
      registry: this,
      controller: _controllerFactory(url),
      positionStore: _positionStore,
      wakelockToggle: _wakelockToggle,
    );
    _sessions[url] = session;
    return session.acquireLease();
  }

  /// Looks up an active session without modifying its lease count.
  VideoPlayerSession? peek(String url) {
    final session = _sessions[url];
    return (session != null && !session.isDisposed) ? session : null;
  }

  void _remove(String url, VideoPlayerSession session) {
    if (identical(_sessions[url], session)) {
      _sessions.remove(url);
    }
  }
}

/// Single owner of a [VideoControllerHandle] shared across inline & fullscreen
/// tenants via reference-counted [VideoSessionLease]s.
class VideoPlayerSession extends ChangeNotifier {
  VideoPlayerSession._({
    required this.url,
    required this.loop,
    required this._registry,
    required this._controller,
    required this._positionStore,
    required this._wakelockToggle,
  }) {
    _controller.valueListenable.addListener(_onControllerValueChanged);
  }

  /// Standard playback speed presets shown in the speed selector.
  static const List<double> speedPresets = [
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
  ];

  static const Duration saveInterval = Duration(seconds: 10);

  final String url;
  final bool loop;
  final VideoSessionRegistry _registry;
  final VideoControllerHandle _controller;
  final PlaybackPositionStore _positionStore;
  final WakelockToggle _wakelockToggle;

  /// Notifies inline tenants when a fullscreen route is mounted so they avoid
  /// double-attaching the underlying [VideoPlayer] texture.
  final ValueNotifier<bool> fullscreenNotifier = ValueNotifier<bool>(false);

  int _leaseCount = 0;
  bool _disposed = false;
  bool _initializing = false;
  bool _isInitialized = false;
  Future<void>? _initFuture;
  Object? _error;

  double _playbackSpeed = 1.0;
  double? _speedBeforeLongPress;
  double _volume = 1.0;
  double? _volumeBeforeMute;
  Duration? _resumedPosition;
  bool _resumeNoticeShown = false;
  bool _lastKnownPlaying = false;
  bool _lastKnownCompleted = false;
  Timer? _positionSaveTimer;

  VideoControllerHandle get controller => _controller;
  VideoPlayerController? get rawController => _controller.rawController;
  VideoPlayerValue get value => _controller.value;

  int get leaseCount => _leaseCount;
  bool get isDisposed => _disposed;
  bool get isInitializing => _initializing;
  bool get isInitialized => _isInitialized;
  Object? get error => _error;
  bool get hasError => _error != null || _controller.value.hasError;

  bool get isPlaying => _controller.value.isPlaying;
  bool get isBuffering => _controller.value.isBuffering;
  Duration get position => _controller.value.position;
  Duration get duration => _controller.value.duration;

  double get playbackSpeed => _playbackSpeed;
  double? get speedBeforeLongPress => _speedBeforeLongPress;
  bool get isLongPressing => _speedBeforeLongPress != null;

  double get volume => _volume;
  double? get volumeBeforeMute => _volumeBeforeMute;
  bool get isMuted => _volume <= 0.0001;

  Duration? get resumedPosition => _resumedPosition;

  /// Returns true once when a resumable position was restored so the UI can
  /// display a brief toast/pill.
  bool consumeResumeNotice() {
    if (_resumeNoticeShown || _resumedPosition == null) return false;
    _resumeNoticeShown = true;
    return true;
  }

  /// Acquires an additional idempotent lease on this session.
  VideoSessionLease acquireLease() {
    assert(!_disposed, 'Cannot acquire a lease on a disposed session.');
    _leaseCount += 1;
    return VideoSessionLease._(this);
  }

  void _releaseLease() {
    if (_disposed) return;
    if (_leaseCount > 0) {
      _leaseCount -= 1;
    }
    if (_leaseCount == 0) {
      _disposeNow();
    }
  }

  /// Single-flight controller initialization shared across concurrent tenants.
  ///
  /// Uses `.ignore()` on the internal task so unawaited errors do not leak as
  /// uncaught Zone exceptions.
  Future<void> ensureInitialized() {
    if (_isInitialized || _disposed) return Future.value();
    final existing = _initFuture;
    if (existing != null) return existing;

    _error = null;
    _initializing = true;
    notifyListeners();

    final task = _doInitialize();
    _initFuture = task;
    task.ignore();
    return task;
  }

  Future<void> _doInitialize() async {
    try {
      await _controller.initialize();
      if (_disposed) return;
      await _controller.setLooping(loop);
      await _controller.setPlaybackSpeed(_playbackSpeed);
      await _controller.setVolume(_volume);

      final ar = _controller.value.aspectRatio;
      if (ar.isFinite && ar > 0) {
        _registry.knownAspectRatios[url] = ar;
      }

      // Restore previous playback position if valid.
      final saved = await _positionStore.load(url);
      if (!_disposed &&
          saved != null &&
          (_controller.value.duration == Duration.zero ||
              saved < _controller.value.duration)) {
        _resumedPosition = saved;
        await _controller.seekTo(saved);
      }

      _isInitialized = true;
      _error = null;
    } catch (e) {
      _error = e;
      _isInitialized = false;
      // Allow explicit retry to re-attempt initialization.
      _initFuture = null;
    } finally {
      _initializing = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Retries initialization after a failure.
  Future<void> retry() {
    if (_disposed) return Future.value();
    _initFuture = null;
    _error = null;
    return ensureInitialized();
  }

  Future<void> play() async {
    if (_disposed) return;
    if (!_isInitialized) {
      await ensureInitialized();
      if (!_isInitialized || _disposed) return;
    }
    await _controller.play();
  }

  Future<void> pause() async {
    if (_disposed || !_isInitialized) return;
    await _controller.pause();
    await _saveCurrentPosition(immediate: true);
  }

  Future<void> togglePlayPause() async {
    if (isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> seekTo(Duration target) async {
    if (_disposed || !_isInitialized) return;
    final clamped = _clampDuration(target, duration);
    await _controller.seekTo(clamped);
    await _saveCurrentPosition(immediate: false);
    if (!_disposed) notifyListeners();
  }

  Future<void> seekRelative(Duration delta) async {
    await seekTo(position + delta);
  }

  Future<void> setPlaybackSpeed(double speed) async {
    final normalized = speed.clamp(0.25, 4.0);
    _playbackSpeed = normalized;
    _speedBeforeLongPress = null;
    if (!_disposed && _isInitialized) {
      await _controller.setPlaybackSpeed(normalized);
    }
    if (!_disposed) notifyListeners();
  }

  /// Engages temporary 2.0x speed while long-pressing, remembering prior speed.
  Future<void> startLongPressSpeed({double targetSpeed = 2.0}) async {
    if (_disposed || _speedBeforeLongPress != null) return;
    _speedBeforeLongPress = _playbackSpeed;
    _playbackSpeed = targetSpeed;
    if (_isInitialized) {
      await _controller.setPlaybackSpeed(targetSpeed);
    }
    if (!_disposed) notifyListeners();
  }

  /// Restores the speed saved before [startLongPressSpeed].
  Future<void> endLongPressSpeed() async {
    final restore = _speedBeforeLongPress;
    if (restore == null) return;
    _speedBeforeLongPress = null;
    _playbackSpeed = restore;
    if (!_disposed && _isInitialized) {
      await _controller.setPlaybackSpeed(restore);
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    _volume = clamped;
    if (clamped > 0.0001) {
      _volumeBeforeMute = null;
    }
    if (!_disposed && _isInitialized) {
      await _controller.setVolume(clamped);
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> adjustVolume(double delta) => setVolume(_volume + delta);

  Future<void> toggleMute() async {
    if (isMuted) {
      final restore = _volumeBeforeMute ?? 1.0;
      _volumeBeforeMute = null;
      await setVolume(restore > 0.0001 ? restore : 1.0);
    } else {
      _volumeBeforeMute = _volume;
      await setVolume(0.0);
    }
  }

  void setFullscreen(bool active) {
    if (fullscreenNotifier.value == active) return;
    fullscreenNotifier.value = active;
  }

  void _onControllerValueChanged() {
    if (_disposed) return;
    final val = _controller.value;

    final ar = val.aspectRatio;
    if (val.isInitialized && ar.isFinite && ar > 0) {
      _registry.knownAspectRatios[url] = ar;
    }

    if (val.hasError && _error == null) {
      _error = val.errorDescription ?? 'Playback error';
    }

    final playing = val.isPlaying;
    if (playing != _lastKnownPlaying) {
      _lastKnownPlaying = playing;
      unawaited(_wakelockToggle(playing));
      if (playing) {
        _startPositionSaveTimer();
      } else {
        _stopPositionSaveTimer();
        unawaited(_saveCurrentPosition(immediate: true));
      }
    }

    final completed =
        val.isInitialized &&
        val.duration > Duration.zero &&
        val.position >= val.duration &&
        !val.isPlaying;
    if (completed && !_lastKnownCompleted) {
      _lastKnownCompleted = true;
      unawaited(_saveCurrentPosition(immediate: true));
    } else if (!completed) {
      _lastKnownCompleted = false;
    }

    notifyListeners();
  }

  void _startPositionSaveTimer() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = Timer.periodic(saveInterval, (_) {
      unawaited(_saveCurrentPosition(immediate: true));
    });
  }

  void _stopPositionSaveTimer() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;
  }

  Future<void> _saveCurrentPosition({required bool immediate}) async {
    if (!_isInitialized) return;
    try {
      await _positionStore.save(
        url,
        _controller.value.position,
        _controller.value.duration,
        immediate: immediate,
      );
    } catch (e) {
      debugPrint('[VideoPlayerSession] Position save failed: $e');
    }
  }

  Duration _clampDuration(Duration target, Duration max) {
    if (target < Duration.zero) return Duration.zero;
    if (max > Duration.zero && target > max) return max;
    return target;
  }

  void _disposeNow() {
    if (_disposed) return;
    _disposed = true;
    _stopPositionSaveTimer();
    _registry._remove(url, this);
    unawaited(_wakelockToggle(false));
    unawaited(_saveCurrentPosition(immediate: true));
    _controller.valueListenable.removeListener(_onControllerValueChanged);
    unawaited(_controller.dispose());
    fullscreenNotifier.dispose();
    super.dispose();
  }

  /// Formats a [Duration] as `mm:ss` or `hh:mm:ss`.
  static String formatDuration(Duration d) {
    final safe = d < Duration.zero ? Duration.zero : d;
    final totalSeconds = safe.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }

  /// Detects desktop `libmpv` missing / dlopen errors for actionable UI hints.
  static bool isMissingLibmpvError(Object? error) {
    if (error == null) return false;
    final text = error.toString().toLowerCase();
    return text.contains('libmpv') ||
        text.contains('mpv') && text.contains('load') ||
        text.contains('dlopen') ||
        text.contains('unimplementederror') ||
        text.contains('missingpluginexception') ||
        text.contains('no implementation found') ||
        text.contains('media_kit');
  }
}
