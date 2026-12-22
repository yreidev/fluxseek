import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';

/// Android 高刷新率（90/120/144Hz）解锁服务。
///
/// 在 MIUI/HyperOS、ColorOS、OneUI、OriginOS 等 ROM 上，Flutter 应用若未显式声明
/// 偏好 [DisplayMode]，系统可能默认锁定 60Hz。
/// - 仅在 `Platform.isAndroid` 生效；iOS / Linux / macOS / Windows / Web 均为零开销空操作；
/// - 推荐通过 [scheduleHighRefreshRate] 在首帧后异步执行，避免阻塞冷启动；
/// - 优雅捕获 [PlatformException] / [MissingPluginException] 及 ROM 异常，永不崩溃。
class DisplayModeService {
  DisplayModeService._();

  static Future<void>? _inFlight;

  /// 在首帧渲染完成后异步请求 Android 最高可用刷新率。
  ///
  /// 非 Android 平台直接返回，零额外调度。
  static void scheduleHighRefreshRate() {
    if (kIsWeb || !Platform.isAndroid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(applyHighRefreshRate());
    });
  }

  /// 将 Android 首选显示模式切换为当前分辨率下的最高刷新率。
  static Future<void> applyHighRefreshRate() {
    if (kIsWeb || !Platform.isAndroid) {
      return SynchronousFuture<void>(null);
    }
    final existing = _inFlight;
    if (existing != null) return existing;

    final future = _applyAndroidHighRefreshRate();
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    });
    return future;
  }

  static Future<void> _applyAndroidHighRefreshRate() async {
    try {
      final supported = await FlutterDisplayMode.supported;
      final active = await FlutterDisplayMode.active;

      DisplayMode? bestMode;
      if (active.width > 0 && active.height > 0) {
        bestMode = active;
        for (final mode in supported) {
          if (mode.width == active.width &&
              mode.height == active.height &&
              mode.refreshRate > bestMode!.refreshRate) {
            bestMode = mode;
          }
        }
      }

      if (bestMode != null && bestMode.id != DisplayMode.auto.id) {
        await FlutterDisplayMode.setPreferredMode(bestMode);
        debugPrint('[DisplayModeService] Applied preferred mode: $bestMode');
      } else {
        await FlutterDisplayMode.setHighRefreshRate();
        debugPrint('[DisplayModeService] Applied high refresh rate');
      }
    } on PlatformException catch (e) {
      debugPrint(
        '[DisplayModeService] High refresh rate unsupported on this device/ROM: ${e.code} ${e.message}',
      );
    } on MissingPluginException catch (e) {
      debugPrint('[DisplayModeService] Plugin unavailable: $e');
    } catch (e) {
      debugPrint('[DisplayModeService] Failed to set high refresh rate: $e');
    }
  }
}
