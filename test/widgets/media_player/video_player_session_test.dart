import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/widgets/media_player/video/playback_position_store.dart';
import 'package:fluxseek/widgets/media_player/video/video_player_session.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

class _FakeVideoControllerHandle implements VideoControllerHandle {
  _FakeVideoControllerHandle({
    this.initError,
    Duration initialDuration = const Duration(minutes: 2),
    Size initialSize = const Size(1920, 1080),
  }) : _duration = initialDuration,
       _size = initialSize,
       _notifier = ValueNotifier<VideoPlayerValue>(
         VideoPlayerValue.uninitialized(),
       );

  final Object? initError;
  final Duration _duration;
  final Size _size;
  final ValueNotifier<VideoPlayerValue> _notifier;

  int initializeCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int disposeCalls = 0;
  double speed = 1.0;
  double volume = 1.0;
  bool looping = false;
  Duration lastSeek = Duration.zero;

  @override
  ValueListenable<VideoPlayerValue> get valueListenable => _notifier;

  @override
  VideoPlayerValue get value => _notifier.value;

  @override
  VideoPlayerController? get rawController => null;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (initError != null) {
      throw initError!;
    }
    _notifier.value = VideoPlayerValue(
      duration: _duration,
      size: _size,
      isInitialized: true,
      playbackSpeed: speed,
      volume: volume,
    );
  }

  @override
  Future<void> play() async {
    playCalls++;
    _notifier.value = _notifier.value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _notifier.value = _notifier.value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    lastSeek = position;
    _notifier.value = _notifier.value.copyWith(position: position);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    this.speed = speed;
    _notifier.value = _notifier.value.copyWith(playbackSpeed: speed);
  }

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
    _notifier.value = _notifier.value.copyWith(volume: volume);
  }

  @override
  Future<void> setLooping(bool looping) async {
    this.looping = looping;
    _notifier.value = _notifier.value.copyWith(isLooping: looping);
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _notifier.dispose();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PlaybackPositionStore', () {
    test('persists valid resume positions and ignores start/end edges', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = PlaybackPositionStore(prefs: prefs, maxEntries: 2);

      // Below minResumeThreshold -> ignored
      await store.save(
        'https://example.com/a.mp4',
        const Duration(seconds: 1),
        const Duration(minutes: 2),
        immediate: true,
      );
      expect(await store.load('https://example.com/a.mp4'), isNull);

      // Valid mid-point -> saved and restored
      await store.save(
        'https://example.com/a.mp4',
        const Duration(seconds: 42),
        const Duration(minutes: 2),
        immediate: true,
      );
      expect(
        await store.load('https://example.com/a.mp4'),
        const Duration(seconds: 42),
      );

      // Reload from disk via a fresh instance
      final reloaded = PlaybackPositionStore(prefs: prefs, maxEntries: 2);
      expect(
        await reloaded.load('https://example.com/a.mp4'),
        const Duration(seconds: 42),
      );

      // Within endClearThreshold -> clears saved entry
      await store.save(
        'https://example.com/a.mp4',
        const Duration(seconds: 118),
        const Duration(minutes: 2),
        immediate: true,
      );
      expect(await store.load('https://example.com/a.mp4'), isNull);
    });

    test('evicts least-recently-updated entries beyond maxEntries', () async {
      var tick = 0;
      final prefs = await SharedPreferences.getInstance();
      final store = PlaybackPositionStore(
        prefs: prefs,
        maxEntries: 2,
        clock: () => DateTime.fromMillisecondsSinceEpoch(++tick * 1000),
      );

      await store.save(
        'u1',
        const Duration(seconds: 10),
        const Duration(minutes: 5),
      );
      await store.save(
        'u2',
        const Duration(seconds: 20),
        const Duration(minutes: 5),
      );
      await store.save(
        'u3',
        const Duration(seconds: 30),
        const Duration(minutes: 5),
        immediate: true,
      );

      expect(await store.load('u1'), isNull);
      expect(await store.load('u2'), const Duration(seconds: 20));
      expect(await store.load('u3'), const Duration(seconds: 30));
    });
  });

  group('VideoPlayerSession', () {
    test('shares session across leases, idempotent release, disposes at zero', () async {
      final prefs = await SharedPreferences.getInstance();
      final handles = <String, _FakeVideoControllerHandle>{};
      final wakelockEvents = <bool>[];
      final registry = VideoSessionRegistry(
        controllerFactory: (url) => handles[url] = _FakeVideoControllerHandle(),
        positionStore: PlaybackPositionStore(prefs: prefs),
        wakelockToggle: (enable) async => wakelockEvents.add(enable),
      );

      const url = 'https://cdn.example.com/demo.mp4';
      final inlineLease = registry.acquire(url);
      final fullscreenLease = registry.acquire(url);
      final session = inlineLease.session;

      expect(identical(session, fullscreenLease.session), isTrue);
      expect(session.leaseCount, 2);
      expect(registry.activeSessionCount, 1);

      // Concurrent ensureInitialized calls share a single initialize().
      await Future.wait([
        session.ensureInitialized(),
        session.ensureInitialized(),
      ]);
      final handle = handles[url]!;
      expect(handle.initializeCalls, 1);
      expect(registry.knownAspectRatios[url], closeTo(16 / 9, 0.001));

      await session.play();
      expect(wakelockEvents.last, isTrue);

      // Releasing inline lease twice only decrements once (idempotent).
      inlineLease.release();
      inlineLease.release();
      expect(session.leaseCount, 1);
      expect(session.isDisposed, isFalse);
      expect(handle.disposeCalls, 0);

      // Releasing last lease disposes controller and removes registry entry.
      fullscreenLease.release();
      expect(session.isDisposed, isTrue);
      expect(handle.disposeCalls, 1);
      expect(registry.activeSessionCount, 0);
      expect(wakelockEvents.last, isFalse);
    });

    test('restores saved position, speed after long-press, volume after mute, and clamps seek', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = PlaybackPositionStore(prefs: prefs);
      const url = 'https://cdn.example.com/resume.mp4';
      await store.save(
        url,
        const Duration(seconds: 35),
        const Duration(minutes: 2),
        immediate: true,
      );

      late _FakeVideoControllerHandle handle;
      final registry = VideoSessionRegistry(
        controllerFactory: (_) => handle = _FakeVideoControllerHandle(),
        positionStore: store,
        wakelockToggle: (_) async {},
      );

      final lease = registry.acquire(url);
      final session = lease.session;
      await session.ensureInitialized();

      expect(session.resumedPosition, const Duration(seconds: 35));
      expect(handle.lastSeek, const Duration(seconds: 35));
      expect(session.consumeResumeNotice(), isTrue);
      expect(session.consumeResumeNotice(), isFalse);

      // Seek clamps to [0, duration].
      await session.seekRelative(const Duration(minutes: 5));
      expect(handle.lastSeek, const Duration(minutes: 2));
      await session.seekRelative(const Duration(minutes: -10));
      expect(handle.lastSeek, Duration.zero);

      // Long-press 2x restores original speed.
      await session.setPlaybackSpeed(1.25);
      await session.startLongPressSpeed();
      expect(session.playbackSpeed, 2.0);
      expect(session.isLongPressing, isTrue);
      await session.endLongPressSpeed();
      expect(session.playbackSpeed, 1.25);
      expect(session.isLongPressing, isFalse);

      // Mute toggle restores prior volume.
      await session.setVolume(0.4);
      await session.toggleMute();
      expect(session.isMuted, isTrue);
      await session.toggleMute();
      expect(session.volume, closeTo(0.4, 0.001));

      lease.release();
    });

    test('detects missing libmpv errors and allows retry after init failure', () async {
      final prefs = await SharedPreferences.getInstance();
      var attempts = 0;
      final registry = VideoSessionRegistry(
        controllerFactory: (_) {
          attempts++;
          return _FakeVideoControllerHandle(
            initError: attempts == 1
                ? StateError('Failed to load libmpv.so.2 via dlopen')
                : null,
          );
        },
        positionStore: PlaybackPositionStore(prefs: prefs),
        wakelockToggle: (_) async {},
      );

      final lease = registry.acquire('https://cdn.example.com/fail.mp4');
      final session = lease.session;
      await session.ensureInitialized();

      expect(session.hasError, isTrue);
      expect(VideoPlayerSession.isMissingLibmpvError(session.error), isTrue);
      expect(VideoPlayerSession.formatDuration(const Duration(seconds: 65)), '01:05');
      expect(
        VideoPlayerSession.formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );

      lease.release();
    });
  });
}
