import 'dart:ui';

import 'package:flutter/foundation.dart';

/// 模态背景模糊场景分档。
///
/// - [sheet]：底部面板，降为 σ=18（浅 12% / 深 24%）以保留底层上下文；
/// - [dialog]：对话框，维持 σ=25（浅 20% / 深 32%）以突出当前决策。
enum ModalBlurScene { sheet, dialog }

/// 兼容旧调用的默认模糊半径（等同 [ModalBlurScene.dialog]）。
const blurSigma = 25.0;

/// 底部面板模糊半径。
const sheetBlurSigma = 18.0;

/// 对话框模糊半径。
const dialogBlurSigma = 25.0;

/// 饱和度增强系数（1.0 = 无变化，>1.0 增强饱和度）
const saturationBoost = 1.3;

/// 饱和度增强 ColorFilter（基于 BT.709 亮度系数）
final ColorFilter saturationFilter = () {
  const s = saturationBoost;
  const sr = (1 - s) * 0.2126;
  const sg = (1 - s) * 0.7152;
  const sb = (1 - s) * 0.0722;
  return ColorFilter.matrix(<double>[
    sr + s,
    sg,
    sb,
    0,
    0,
    sr,
    sg + s,
    sb,
    0,
    0,
    sr,
    sg,
    sb + s,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);
}();

/// 根据场景返回对应高斯模糊 sigma。
double blurSigmaFor(ModalBlurScene scene) => switch (scene) {
  ModalBlurScene.sheet => sheetBlurSigma,
  ModalBlurScene.dialog => dialogBlurSigma,
};

/// 创建模糊滤镜
///
/// 不叠加饱和度增强 —— `ColorFilter.matrix` 在低精度像素上运算
/// 会放大量化噪声，导致模糊画面出现可见噪点。
ImageFilter createBlurFilter(double sigma) {
  return ImageFilter.blur(
    sigmaX: sigma,
    sigmaY: sigma,
    tileMode: TileMode.mirror,
  );
}

/// 兼容旧调用的默认模糊遮罩颜色。
Color blurBarrierColor(Brightness brightness) {
  return brightness == Brightness.dark
      ? const Color(0x47000000) // ~28% 黑
      : const Color(0x26000000); // ~15% 黑
}

/// 根据当前主题亮度与模态场景返回模糊遮罩颜色。
Color blurBarrierColorFor(Brightness brightness, ModalBlurScene scene) {
  return switch (scene) {
    ModalBlurScene.sheet =>
      brightness == Brightness.dark
          ? const Color(0x3D000000) // ~24% 黑
          : const Color(0x1F000000), // ~12% 黑
    ModalBlurScene.dialog =>
      brightness == Brightness.dark
          ? const Color(0x52000000) // ~32% 黑
          : const Color(0x33000000), // ~20% 黑
  };
}

/// 模态模糊动态内容挂起协调器。
///
/// 模糊路由激活期间将 [suspendDynamicContent] 置为 true，便于底层
/// 高开销动态内容（如动图、持续 shimmer 或着色器动画）在模糊采样期间降载。
class ModalBlurCoordinator {
  ModalBlurCoordinator._();

  static int _activeModalCount = 0;

  /// 是否有带模糊的模态层正在展示或过渡。
  static final ValueNotifier<bool> suspendDynamicContent = ValueNotifier<bool>(
    false,
  );

  /// 全局模糊就绪标记（首个动画帧完成 / 路由未阻塞时为 true）。
  static final ValueNotifier<bool> blurReady = ValueNotifier<bool>(true);

  /// 登记一个模糊模态层，返回释放令牌的回调（幂等）。
  static VoidCallback acquire() {
    _activeModalCount += 1;
    if (!suspendDynamicContent.value) {
      suspendDynamicContent.value = true;
    }
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (_activeModalCount > 0) {
        _activeModalCount -= 1;
      }
      if (_activeModalCount == 0 && suspendDynamicContent.value) {
        suspendDynamicContent.value = false;
      }
    };
  }
}
