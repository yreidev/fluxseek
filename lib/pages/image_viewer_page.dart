import 'package:common_ui/common_ui.dart' show InteractionPageRouteBuilder;
import 'package:app_icons/app_icons.dart';
import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:cross_file/cross_file.dart';
import 'package:extended_image_lite/extended_image_lite.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jovial_svg/jovial_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_clipboard/super_clipboard.dart';

import '../l10n/s.dart';
import '../models/shortcut_binding.dart';
import '../providers/shortcut_provider.dart';
import '../services/app_cache_manager.dart';
import '../services/image_decode_spec_memo.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';
import '../utils/double_tap_zoom_controller.dart';
import '../utils/hero_visibility_controller.dart';
import '../utils/platform_utils.dart';
import '../utils/screenshot_utils.dart';
import '../utils/share_utils.dart';
import '../utils/svg_utils.dart';
import '../widgets/common/image_context_menu.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/layout/immersive_insets_hold.dart';

/// 图片查看器纯算法与策略工具（供主页面与单元测试复用）。
abstract final class ImageViewerHelpers {
  /// 弹簧缩放阻尼参数：轻微过冲后平滑稳定。
  static const SpringDescription zoomSpring = SpringDescription(
    mass: 1.0,
    stiffness: 280.0,
    damping: 24.0,
  );

  /// 缩放判定阈值。
  static const double zoomedThreshold = 0.1;

  /// 计算解码像素长边上限：`(physicalLongestSide * 3).clamp(2048, 8192)`。
  static int computeDecodeCap(double physicalLongestSide) {
    if (!physicalLongestSide.isFinite || physicalLongestSide <= 0) {
      return 2048;
    }
    return (physicalLongestSide * 3.0).clamp(2048.0, 8192.0).round();
  }

  /// 判断是否为长图（竖长截图/条漫等）。
  static bool isLongImage(Size imageSize, Size viewportSize) {
    if (imageSize.width <= 0 || imageSize.height <= 0) return false;
    final imageAspect = imageSize.width / imageSize.height;
    final tallEnough = imageSize.height / imageSize.width >= 2.2;
    if (!tallEnough) return false;
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return true;
    final viewportAspect = viewportSize.width / viewportSize.height;
    return viewportAspect / imageAspect >= 1.35;
  }

  /// 计算 BoxFit.contain 下的显示矩形。
  static Rect computeContainedRect(Size imageSize, Size viewportSize) {
    if (imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return Offset.zero & viewportSize;
    }
    final fitted = applyBoxFit(BoxFit.contain, imageSize, viewportSize);
    final dx = (viewportSize.width - fitted.destination.width) / 2.0;
    final dy = (viewportSize.height - fitted.destination.height) / 2.0;
    return Rect.fromLTWH(
      dx,
      dy,
      fitted.destination.width,
      fitted.destination.height,
    );
  }

  /// 计算适配视口宽度所需的缩放倍数。
  static double computeFitWidthScale({
    required Size imageSize,
    required Size viewportSize,
    double maxScale = 8.0,
  }) {
    if (imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return 1.0;
    }
    final contained = computeContainedRect(imageSize, viewportSize);
    if (contained.width <= 0) return 1.0;
    return (viewportSize.width / contained.width).clamp(1.0, maxScale);
  }

  /// 计算 1:1 原图像素缩放倍数（桌面端常用）。
  static double computeActualSizeScale({
    required Size imageSize,
    required Size viewportSize,
    required double devicePixelRatio,
    double minScale = 0.5,
    double maxScale = 8.0,
  }) {
    if (imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0 ||
        devicePixelRatio <= 0) {
      return 1.0;
    }
    final contained = computeContainedRect(imageSize, viewportSize);
    final renderedPhysicalWidth = contained.width * devicePixelRatio;
    if (renderedPhysicalWidth <= 0) return 1.0;
    return (imageSize.width / renderedPhysicalWidth).clamp(minScale, maxScale);
  }

  /// 计算双击目标缩放比例与锚点：
  /// - 已放大时还原到 1.0；
  /// - 长图放大到适配视口宽度，并锚定顶部便于从头阅读；
  /// - 常规图片沿用智能缩放比例并锚定双击点。
  static ({double targetScale, Offset anchor, bool isFitWidth})
  computeDoubleTapTarget({
    required double currentScale,
    required Offset tapPosition,
    required Size viewportSize,
    Size? imageSize,
    double maxScale = 4.0,
  }) {
    final center = Offset(viewportSize.width / 2, viewportSize.height / 2);
    if ((currentScale - 1.0).abs() > zoomedThreshold) {
      return (targetScale: 1.0, anchor: center, isFitWidth: false);
    }

    if (imageSize != null && isLongImage(imageSize, viewportSize)) {
      final fitWidth = computeFitWidthScale(
        imageSize: imageSize,
        viewportSize: viewportSize,
        maxScale: maxScale,
      );
      if (fitWidth > 1.05) {
        final rawDest = computeContainedRect(imageSize, viewportSize);
        return (
          targetScale: fitWidth,
          anchor: Offset(viewportSize.width / 2, rawDest.top),
          isFitWidth: true,
        );
      }
    }

    final smartScale = DoubleTapZoomController.calculateTargetScale(
      currentScale: currentScale,
      screenSize: viewportSize,
      imageSize: imageSize,
      maxZoomScale: maxScale,
    );
    return (targetScale: smartScale, anchor: tapPosition, isFitWidth: false);
  }

  /// 按滑动方向规划预加载索引顺序：
  /// - 向前（`lastDirection > 0`）：先预加载前方 `aheadCount` 张，再兜底后方 `behindCount` 张；
  /// - 向后（`lastDirection < 0`）：先预加载后方 `aheadCount` 张，再兜底前方 `behindCount` 张；
  /// - 初始（`lastDirection == 0`）：前后各 1 张。
  static List<int> computePreloadIndices({
    required int currentIndex,
    required int totalCount,
    int lastDirection = 0,
    int aheadCount = 2,
    int behindCount = 1,
  }) {
    if (totalCount <= 1 || currentIndex < 0 || currentIndex >= totalCount) {
      return const [];
    }
    final result = <int>[];
    void addIfValid(int idx) {
      if (idx >= 0 &&
          idx < totalCount &&
          idx != currentIndex &&
          !result.contains(idx)) {
        result.add(idx);
      }
    }

    if (lastDirection > 0) {
      for (var i = 1; i <= aheadCount; i++) {
        addIfValid(currentIndex + i);
      }
      for (var i = 1; i <= behindCount; i++) {
        addIfValid(currentIndex - i);
      }
    } else if (lastDirection < 0) {
      for (var i = 1; i <= aheadCount; i++) {
        addIfValid(currentIndex - i);
      }
      for (var i = 1; i <= behindCount; i++) {
        addIfValid(currentIndex + i);
      }
    } else {
      addIfValid(currentIndex + 1);
      addIfValid(currentIndex - 1);
    }
    return result;
  }

  /// 计算下一个 90° 旋转四分转数（0..3）。
  static int nextQuarterTurn(int current, int delta) =>
      ((current + delta) % 4 + 4) % 4;

  /// 判断点击位置是否落在渲染图片外部的背景空白区域。
  static bool isBackdropTap({
    required Offset tapPosition,
    required Rect? imageRect,
  }) {
    if (imageRect == null || imageRect.isEmpty) return false;
    return !imageRect.contains(tapPosition);
  }

  /// 判断 URL 是否明显为 SVG 资源（避免进入光栅预加载与 ResizeImage）。
  static bool isLikelySvgUrl(String url) {
    final uri = Uri.tryParse(url);
    final path = (uri?.path ?? url).toLowerCase();
    return path.endsWith('.svg') || path.endsWith('.svgz');
  }

  /// 判断 URL 是否明显为 AVIF 资源。
  static bool isLikelyAvifUrl(String url) {
    final uri = Uri.tryParse(url);
    final path = (uri?.path ?? url).toLowerCase();
    return path.endsWith('.avif');
  }

  /// 为常规光栅图片包装 `ResizeImage` 解码上限，防止超大图同步上传纹理卡死 raster 线程。
  static ImageProvider wrapViewerProvider(
    ImageProvider provider, {
    required int maxDimension,
    required bool allowResize,
  }) {
    if (!allowResize || maxDimension <= 0) return provider;
    if (provider is ResizeImage) return provider;
    return ResizeImage(
      provider,
      width: maxDimension,
      height: maxDimension,
      policy: ResizeImagePolicy.fit,
    );
  }

  /// 为画廊缩略图条（44dp）、预览浮窗（88dp）与缩略图网格（120dp）构造有界解码 Provider，
  /// 避免打开 20+ 张图片画廊时一次性全分辨率解码数十张原图。
  static ImageProvider wrapThumbnailProvider(
    String url, {
    required int maxDimension,
  }) {
    final safeDim = maxDimension.clamp(32, 512);
    if (isLikelyAvifUrl(url)) {
      return AvifImageProvider(
        url,
        singleFrame: true,
        targetSize: safeDim,
        headers: contentImageRequestHeaders(url),
      );
    }
    return ResizeImage(
      appImageProvider(url),
      width: safeDim,
      height: safeDim,
      policy: ResizeImagePolicy.fit,
    );
  }
}

class ImageViewerPage extends StatefulWidget {
  final String? imageUrl;
  final Uint8List? imageBytes;
  final String? heroTag;
  final List<String>? galleryImages;

  /// 每张图片对应的 Hero tag 列表，用于切换图片后正确返回原缩略图槽位
  final List<String>? heroTags;
  final int initialIndex;
  final bool enableShare;

  /// 缩略图 URL，加载原图时先显示缩略图避免闪烁
  final String? thumbnailUrl;

  /// 画廊中每张图片的缩略图 URL 列表
  final List<String>? thumbnailUrls;

  /// 画廊中每张图片的文件名列表
  final List<String?>? filenames;

  const ImageViewerPage({
    super.key,
    this.imageUrl,
    this.imageBytes,
    this.heroTag,
    this.galleryImages,
    this.heroTags,
    this.initialIndex = 0,
    this.enableShare = false,
    this.thumbnailUrl,
    this.thumbnailUrls,
    this.filenames,
  }) : assert(imageUrl != null || imageBytes != null);

  static Route<void> _buildTransparentRoute(Widget page) {
    return InteractionPageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 300),
      reverseTransitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(opacity: curved, child: child);
      },
    );
  }

  /// 使用可中断透明过渡路由打开图片查看器
  static void open(
    BuildContext context,
    String imageUrl, {
    String? heroTag,
    List<String>? galleryImages,
    List<String>? heroTags,
    int initialIndex = 0,
    bool enableShare = false,
    String? thumbnailUrl,
    List<String>? thumbnailUrls,
    List<String?>? filenames,
  }) {
    Navigator.push(
      context,
      _buildTransparentRoute(
        ImageViewerPage(
          imageUrl: imageUrl,
          heroTag: heroTag,
          galleryImages: galleryImages,
          heroTags: heroTags,
          initialIndex: initialIndex,
          enableShare: enableShare,
          thumbnailUrl: thumbnailUrl,
          thumbnailUrls: thumbnailUrls,
          filenames: filenames,
        ),
      ),
    );
  }

  /// 打开内存图片查看器
  static void openBytes(BuildContext context, Uint8List bytes) {
    Navigator.push(context, _buildTransparentRoute(ImageViewerPage(imageBytes: bytes)));
  }

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late int currentIndex;
  int _lastSwipeDirection = 0;
  int _rotationTurns = 0;
  bool _isSaving = false;
  bool _isSharing = false;
  bool _showUI = true;
  bool _memoryPressurePaused = false;
  bool _heroEnabled = true;

  /// 系统栏是否被本页隐藏（沉浸模式）。退场起点据此提前恢复并配对释放安全区冻结。
  bool _systemUiHidden = false;
  ModalRoute<dynamic>? _route;
  ValueListenable<bool>? _navUserGesture;

  final AppCacheManager _cacheManager = AppCacheManager();
  final Map<String, Size> _imageSizeCache = {};
  final Map<int, GlobalKey<ExtendedImageGestureState>> _gestureKeys = {};

  GlobalKey<ExtendedImageGestureState> _gestureKeyFor(int index) =>
      _gestureKeys.putIfAbsent(
        index,
        () => GlobalKey<ExtendedImageGestureState>(),
      );

  /// 通知所有缓存页面当前活跃的 Hero 页码变化，确保返回时准确飞回原缩略图槽位
  late final ValueNotifier<int> _activeHeroPage;
  ExtendedPageController? _pageController;

  /// 弹簧缩放动画控制器（用于双击放大 / 适配宽度 / 还原 / 1:1）
  late final AnimationController _springZoomController;
  VoidCallback? _springListener;

  /// 水平滑动预览条拖动状态
  int? _scrubPreviewIndex;
  double _scrubPointerX = 0;
  final ScrollController _scrubScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final images = widget.galleryImages;
    final maxIdx = images != null && images.isNotEmpty ? images.length - 1 : 0;
    currentIndex = widget.initialIndex.clamp(0, maxIdx);
    _activeHeroPage = ValueNotifier(currentIndex);
    if (images != null && images.length > 1) {
      _pageController = ExtendedPageController(
        initialPage: currentIndex,
        pageSpacing: 36,
      );
    }
    _springZoomController = AnimationController.unbounded(vsync: this);
    HeroVisibilityController.instance.setHiddenTagSilent(
      _getHeroTagForIndex(currentIndex),
    );
    _preloadDirectionalImages();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route, _route)) {
      _route?.animation?.removeStatusListener(_onRouteAnimationStatus);
      _route = route;
      _route?.animation?.addStatusListener(_onRouteAnimationStatus);
    }
    final userGesture = route?.navigator?.userGestureInProgressNotifier;
    if (!identical(userGesture, _navUserGesture)) {
      _navUserGesture?.removeListener(_onNavUserGestureChanged);
      _navUserGesture = userGesture;
      _navUserGesture?.addListener(_onNavUserGestureChanged);
    }
    // 若从弹窗/对话框打开（非 PageRoute），关闭 Hero 退化为纯淡入淡出
    _heroEnabled = route is PageRoute;
    if (!_heroEnabled) {
      HeroVisibilityController.instance.setHiddenTagSilent(null);
    }
  }

  /// 退场起点（按钮/程序化 pop）：路由动画转 reverse 的第一帧即恢复系统栏。
  void _onRouteAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.reverse) return;
    _restoreSystemUIForExit();
  }

  /// 退场起点（预测返回/iOS 侧滑返回）：手势置位即恢复系统栏，取消时重新进入沉浸。
  void _onNavUserGestureChanged() {
    if (!(_route?.isCurrent ?? false)) return;
    if (_navUserGesture?.value == true) {
      _restoreSystemUIForExit();
    } else if (!_showUI && !_systemUiHidden) {
      _updateSystemUI();
    }
  }

  /// 退场一开始就恢复系统栏，不等 dispose（退场动画播完才触发）。
  /// 否则整段退场里底下页面都拿着归零的安全区。
  void _restoreSystemUIForExit() {
    if (_systemUiHidden) unawaited(_restoreSystemUI());
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    _memoryPressurePaused = true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _route?.animation?.removeStatusListener(_onRouteAnimationStatus);
    _navUserGesture?.removeListener(_onNavUserGestureChanged);
    _stopSpringAnimation();
    _springZoomController.dispose();
    _pageController?.dispose();
    _scrubScrollController.dispose();
    HeroVisibilityController.instance.clear();
    _activeHeroPage.dispose();
    unawaited(_restoreSystemUI());
    super.dispose();
  }

  String? _getHeroTagForIndex(int index) {
    if (!_heroEnabled) return null;
    if (widget.heroTags != null && index < widget.heroTags!.length) {
      return widget.heroTags![index];
    } else if (index == widget.initialIndex && widget.heroTag != null) {
      return widget.heroTag;
    }
    return null;
  }

  int get _viewerDecodeCap {
    final physicalLongest = View.of(context).physicalSize.longestSide;
    return ImageViewerHelpers.computeDecodeCap(physicalLongest);
  }

  void _stopSpringAnimation() {
    if (_springListener != null) {
      _springZoomController.removeListener(_springListener!);
      _springListener = null;
    }
    _springZoomController.stop();
  }

  /// 启动弹簧缩放与阻尼回弹动画
  void _animateScaleWithSpring({
    required ExtendedImageGestureState state,
    required double targetScale,
    required Offset anchor,
  }) {
    final currentScale = state.gestureDetails?.totalScale ?? 1.0;
    _stopSpringAnimation();
    if ((currentScale - targetScale).abs() < 0.005) {
      state.handleDoubleTap(scale: targetScale, doubleTapPosition: anchor);
      return;
    }

    final simulation = SpringSimulation(
      ImageViewerHelpers.zoomSpring,
      currentScale,
      targetScale,
      0.0,
    );

    _springListener = () {
      if (!mounted || !state.mounted) {
        _stopSpringAnimation();
        return;
      }
      final value = _springZoomController.value.clamp(0.65, 9.5);
      state.handleDoubleTap(scale: value, doubleTapPosition: anchor);
    };
    _springZoomController.addListener(_springListener!);
    _springZoomController.animateWith(simulation);
  }

  void _handleDoubleTap(ExtendedImageGestureState state, {String? imageUrl}) {
    _hideUI();
    final tapPos =
        state.pointerDownPosition ??
        Offset(
          MediaQuery.sizeOf(context).width / 2,
          MediaQuery.sizeOf(context).height / 2,
        );
    final currentScale = state.gestureDetails?.totalScale ?? 1.0;
    final viewportSize = MediaQuery.sizeOf(context);
    final imageSize = imageUrl != null ? _imageSizeCache[imageUrl] : null;
    final maxScale = PlatformUtils.isDesktop ? 8.0 : 4.0;

    final plan = ImageViewerHelpers.computeDoubleTapTarget(
      currentScale: currentScale,
      tapPosition: tapPos,
      viewportSize: viewportSize,
      imageSize: imageSize,
      maxScale: maxScale,
    );
    _animateScaleWithSpring(
      state: state,
      targetScale: plan.targetScale,
      anchor: plan.anchor,
    );
  }

  ExtendedImageGestureState? get _activeGestureState =>
      _gestureKeys[currentIndex]?.currentState;

  void _zoomToFitWidth() {
    final state = _activeGestureState;
    if (state == null || !state.mounted) return;
    final imageUrl = widget.imageBytes == null ? _currentImageUrl : null;
    final imageSize = imageUrl != null
        ? _imageSizeCache[imageUrl]
        : _sizeFromImageInfo(state.widget.extendedImageState.extendedImageInfo);
    if (imageSize == null) return;
    final viewportSize = MediaQuery.sizeOf(context);
    final maxScale = PlatformUtils.isDesktop ? 8.0 : 4.0;
    final target = ImageViewerHelpers.computeFitWidthScale(
      imageSize: imageSize,
      viewportSize: viewportSize,
      maxScale: maxScale,
    );
    final currentScale = state.gestureDetails?.totalScale ?? 1.0;
    final rawDest = ImageViewerHelpers.computeContainedRect(
      imageSize,
      viewportSize,
    );
    final shouldReset = (currentScale - target).abs() < 0.05 || target <= 1.05;
    _animateScaleWithSpring(
      state: state,
      targetScale: shouldReset ? 1.0 : target,
      anchor: shouldReset
          ? Offset(viewportSize.width / 2, viewportSize.height / 2)
          : Offset(viewportSize.width / 2, rawDest.top),
    );
  }

  void _zoomToActualSize() {
    final state = _activeGestureState;
    if (state == null || !state.mounted) return;
    final imageUrl = widget.imageBytes == null ? _currentImageUrl : null;
    final imageSize = imageUrl != null
        ? _imageSizeCache[imageUrl]
        : _sizeFromImageInfo(state.widget.extendedImageState.extendedImageInfo);
    if (imageSize == null) return;
    final viewportSize = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final target = ImageViewerHelpers.computeActualSizeScale(
      imageSize: imageSize,
      viewportSize: viewportSize,
      devicePixelRatio: dpr,
      maxScale: PlatformUtils.isDesktop ? 8.0 : 4.0,
    );
    _animateScaleWithSpring(
      state: state,
      targetScale: target,
      anchor: Offset(viewportSize.width / 2, viewportSize.height / 2),
    );
  }

  void _resetZoom() {
    final state = _activeGestureState;
    if (state == null || !state.mounted) return;
    final viewportSize = MediaQuery.sizeOf(context);
    _animateScaleWithSpring(
      state: state,
      targetScale: 1.0,
      anchor: Offset(viewportSize.width / 2, viewportSize.height / 2),
    );
  }

  void _rotateBy(int deltaTurns) {
    _stopSpringAnimation();
    setState(() {
      _rotationTurns = ImageViewerHelpers.nextQuarterTurn(
        _rotationTurns,
        deltaTurns,
      );
    });
  }

  Size? _sizeFromImageInfo(ImageInfo? info) {
    if (info == null) return null;
    return Size(info.image.width.toDouble(), info.image.height.toDouble());
  }

  void _toggleUI() {
    setState(() => _showUI = !_showUI);
    _updateSystemUI();
  }

  void _hideUI() {
    if (!_showUI) return;
    setState(() => _showUI = false);
    _updateSystemUI();
  }

  void _updateSystemUI() {
    if (_showUI) {
      unawaited(_restoreSystemUI());
    } else {
      if (_systemUiHidden || !mounted) return;
      // 用 immersiveSticky 而非 manual+overlays:[]。
      // Android 15+ 默认 edge-to-edge，manual 模式会被系统忽略导致隐藏后
      // 无法恢复。immersiveSticky 是专为 fullscreen 设计的模式，Android 15+
      // 仍正常工作，且边缘上滑可临时显示 system bars。
      _systemUiHidden = true;
      ImmersiveInsetsHold.begin(MediaQuery.of(context));
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
  }

  Future<void> _restoreSystemUI() async {
    // 未进入沉浸模式，或已在退场起点恢复时，不再切换系统栏模式。
    // 多余的 manual → edgeToEdge 切换也会触发安全区变化；普通查看时
    // 没有启用安全区冻结，会让底下的输入框在 dispose 后上下跳动。
    if (!_systemUiHidden) return;
    _systemUiHidden = false;
    ImmersiveInsetsHold.release();
    // Flutter 3.41+ 引擎在 setSystemChromeEnabledSystemUIMode 的 EDGE_TO_EDGE
    // 分支不清除前一个模式（immersiveSticky）设的 SYSTEM_UI_FLAG_FULLSCREEN
    // 和 SYSTEM_UI_FLAG_HIDE_NAVIGATION，导致直接切 edgeToEdge 不能恢复 bars。
    //
    // 解决：先走 manual+all overlays 路径（对应 setSystemChromeEnabledSystemUIOverlays），
    // 该路径会显式清除上述 immersive flags 并显示 bars；然后再切回 edgeToEdge
    // 恢复全局 edge-to-edge 布局。
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    if (_systemUiHidden) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _handleSingleTap(TapUpDetails details) {
    // 桌面端点击图片外的黑色空白背景直接关闭查看器
    if (PlatformUtils.isDesktop) {
      final state = _activeGestureState;
      final rect = state?.gestureDetails?.destinationRect;
      if (ImageViewerHelpers.isBackdropTap(
        tapPosition: details.globalPosition,
        imageRect: rect,
      )) {
        Navigator.of(context).pop();
        return;
      }
    }
    _toggleUI();
  }

  void _showContextMenu(BuildContext context, {Offset? position}) {
    ImageContextMenu.show(
      context: context,
      imageUrl: _currentImageUrl,
      showViewFullImage: false,
      position: position,
      onClose: () => Navigator.of(context).pop(),
    );
  }

  void _jumpToPage(int targetIndex) {
    final images = widget.galleryImages;
    if (images == null || images.length <= 1) return;
    final clamped = targetIndex.clamp(0, images.length - 1);
    if (clamped == currentIndex) return;
    _lastSwipeDirection = clamped > currentIndex ? 1 : -1;
    _stopSpringAnimation();
    setState(() {
      currentIndex = clamped;
      _rotationTurns = 0;
    });
    _activeHeroPage.value = clamped;
    HeroVisibilityController.instance.setHiddenTag(_getHeroTagForIndex(clamped));
    _pageController?.jumpToPage(clamped);
    _preloadDirectionalImages();
    _scrollScrubToCurrent();
  }

  void _scrollScrubToCurrent() {
    if (!_scrubScrollController.hasClients) return;
    const tileExtent = 48.0;
    final viewport = _scrubScrollController.position.viewportDimension;
    final target = (currentIndex * tileExtent - (viewport - tileExtent) / 2)
        .clamp(0.0, _scrubScrollController.position.maxScrollExtent);
    _scrubScrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _preloadDirectionalImages() {
    if (_memoryPressurePaused) return;
    final images = widget.galleryImages;
    if (images == null || images.length <= 1) return;

    final indices = ImageViewerHelpers.computePreloadIndices(
      currentIndex: currentIndex,
      totalCount: images.length,
      lastDirection: _lastSwipeDirection,
    );
    final urls = [
      for (final idx in indices)
        if (!ImageViewerHelpers.isLikelySvgUrl(images[idx])) images[idx],
    ];
    if (urls.isNotEmpty) {
      _cacheManager.preloadImages(urls);
    }
  }

  String get _currentImageUrl {
    final images = widget.galleryImages ?? [widget.imageUrl!];
    return images[currentIndex];
  }

  String? get _currentFilename {
    final filenames = widget.filenames;
    if (filenames == null || currentIndex >= filenames.length) return null;
    return filenames[currentIndex];
  }

  String? _getThumbnailForIndex(int index) {
    if (widget.thumbnailUrls != null && index < widget.thumbnailUrls!.length) {
      return widget.thumbnailUrls![index];
    } else if (index == widget.initialIndex && widget.thumbnailUrl != null) {
      return widget.thumbnailUrl;
    }
    return null;
  }

  Future<void> _saveCurrentImage() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      final imageUrl = _currentImageUrl;
      final imageBytes = await _cacheManager.getImageBytes(imageUrl);
      if (imageBytes == null || imageBytes.isEmpty) {
        throw Exception(S.current.image_fetchFailed);
      }

      final fallbackName =
          _currentFilename ??
          'fluxseek_${DateTime.now().millisecondsSinceEpoch}';
      final saved = await ScreenshotUtils.saveToGallery(
        imageBytes,
        filename: fallbackName,
      );
      if (!mounted) return;
      if (saved) {
        ToastService.showSuccess(S.current.imageViewer_imageSaved);
      } else if (!PlatformUtils.isDesktop) {
        ToastService.showInfo(S.current.imageViewer_grantPermission);
      }
    } catch (e) {
      debugPrint('[ImageViewerPage] Save image error: $e');
      if (mounted) {
        ToastService.showError(S.current.imageViewer_saveFailedRetry);
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _saveMemoryImage() async {
    final bytes = widget.imageBytes;
    if (_isSaving || bytes == null) return;
    setState(() => _isSaving = true);
    try {
      final saved = await ScreenshotUtils.saveToGallery(
        bytes,
        filename: 'fluxseek_${DateTime.now().millisecondsSinceEpoch}',
      );
      if (!mounted) return;
      if (saved) {
        ToastService.showSuccess(S.current.imageViewer_imageSaved);
      } else if (!PlatformUtils.isDesktop) {
        ToastService.showInfo(S.current.imageViewer_grantPermission);
      }
    } catch (e) {
      debugPrint('[ImageViewerPage] saveMemoryImage error: $e');
      if (mounted) {
        ToastService.showError(S.current.imageViewer_saveFailedRetry);
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _copyMemoryImage() async {
    final bytes = widget.imageBytes;
    if (bytes == null || bytes.isEmpty) return;
    try {
      final clipboard = SystemClipboard.instance;
      if (clipboard == null) {
        ToastService.showError(S.current.common_clipboardUnavailable);
        return;
      }
      final item = DataWriterItem();
      item.add(Formats.png(bytes));
      await clipboard.write([item]);
      if (mounted) ToastService.showSuccess(S.current.image_copied);
    } catch (e) {
      debugPrint('[ImageViewerPage] copyMemoryImage error: $e');
      if (mounted) ToastService.showError(S.current.image_copyFailed);
    }
  }

  Future<void> _shareMemoryImage() async {
    final bytes = widget.imageBytes;
    if (bytes == null || bytes.isEmpty) return;
    try {
      await ScreenshotUtils.shareImage(bytes);
    } catch (e) {
      debugPrint('[ImageViewerPage] shareMemoryImage error: $e');
      if (mounted) ToastService.showError(S.current.common_shareFailed);
    }
  }

  Future<void> _shareImage() async {
    if (_isSharing) return;
    setState(() => _isSharing = true);
    try {
      final imageUrl = _currentImageUrl;
      final file = await _cacheManager.getSingleFile(imageUrl);
      final ext = _getExtensionFromUrl(imageUrl);
      await ShareUtils.shareOrSaveFile(
        XFile(file.path, mimeType: 'image/$ext'),
      );
    } catch (e) {
      debugPrint('[ImageViewerPage] Share image error: $e');
      if (mounted) ToastService.showError(S.current.common_shareFailed);
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  String _getExtensionFromUrl(String url) {
    try {
      final path = Uri.parse(url).path;
      final lastDot = path.lastIndexOf('.');
      if (lastDot != -1 && lastDot < path.length - 1) {
        return path.substring(lastDot + 1).toLowerCase();
      }
    } catch (_) {}
    return 'jpg';
  }

  void _openThumbnailGrid(List<String> images) {
    showAppBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14161B),
      isScrollControlled: true,
      builder: (ctx) {
        final maxHeight = MediaQuery.sizeOf(ctx).height * 0.72;
        return SafeArea(
          child: SizedBox(
            height: maxHeight,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      Text(
                        ctx.l10n.imageViewer_thumbnailsTitle(images.length),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Symbols.close_rounded, color: Colors.white70),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Colors.white12, height: 1),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 120,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                    itemCount: images.length,
                    itemBuilder: (context, index) {
                      final isSelected = index == currentIndex;
                      final thumbUrl =
                          _getThumbnailForIndex(index) ?? images[index];
                      final dpr = MediaQuery.devicePixelRatioOf(context);
                      final gridThumbPx = (120 * dpr).round().clamp(120, 360);
                      return GestureDetector(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _jumpToPage(index);
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.white12,
                              width: isSelected ? 2.5 : 1,
                            ),
                            color: Colors.white10,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image(
                                image: ImageViewerHelpers.wrapThumbnailProvider(
                                  thumbUrl,
                                  maxDimension: gridThumbPx,
                                ),
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.low,
                                errorBuilder: (_, _, _) => const Icon(
                                  Symbols.broken_image_rounded,
                                  color: Colors.white38,
                                ),
                              ),
                              Positioned(
                                right: 4,
                                bottom: 4,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.68),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    '${index + 1}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showBytesContextMenu(BuildContext context, {Offset? position}) {
    if (widget.imageBytes == null) return;
    final saveLabel = PlatformUtils.isDesktop
        ? S.current.imageViewer_saveImageToFile
        : S.current.share_saveToGallery;

    if (PlatformUtils.isDesktop && position != null) {
      final overlayRenderObject = Overlay.of(
        context,
      ).context.findRenderObject();
      if (overlayRenderObject is RenderBox && overlayRenderObject.hasSize) {
        final relativeRect = RelativeRect.fromRect(
          position & Size.zero,
          Offset.zero & overlayRenderObject.size,
        );
        showMenu<String>(
          context: context,
          position: relativeRect,
          items: [
            PopupMenuItem(
              value: 'save',
              child: _BytesMenuRow(icon: Symbols.save_alt_rounded, label: saveLabel),
            ),
            PopupMenuItem(
              value: 'copy',
              child: _BytesMenuRow(
                icon: Symbols.content_copy_rounded,
                label: S.current.image_copyImage,
              ),
            ),
            PopupMenuItem(
              value: 'share',
              child: _BytesMenuRow(
                icon: Symbols.share_rounded,
                label: S.current.common_shareImage,
              ),
            ),
          ],
        ).then((value) {
          switch (value) {
            case 'save':
              _saveMemoryImage();
            case 'copy':
              _copyMemoryImage();
            case 'share':
              _shareMemoryImage();
          }
        });
        return;
      }
    }

    showAppBottomSheet(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Symbols.save_alt_rounded),
                title: Text(saveLabel),
                onTap: () {
                  Navigator.pop(ctx);
                  _saveMemoryImage();
                },
              ),
              ListTile(
                leading: const Icon(Symbols.content_copy_rounded),
                title: Text(S.current.image_copyImage),
                onTap: () {
                  Navigator.pop(ctx);
                  _copyMemoryImage();
                },
              ),
              ListTile(
                leading: const Icon(Symbols.share_rounded),
                title: Text(S.current.common_shareImage),
                onTap: () {
                  Navigator.pop(ctx);
                  _shareMemoryImage();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _wrapDesktopShortcuts(BuildContext context, Widget child) {
    if (!PlatformUtils.isDesktop) return child;
    final isGallery =
        widget.galleryImages != null && widget.galleryImages!.length > 1;
    return Consumer(
      builder: (context, ref, _) {
        final binding = ref
            .read(shortcutProvider.notifier)
            .getBinding(ShortcutAction.closeOverlay);
        return CallbackShortcuts(
          bindings: {
            if (binding != null)
              binding.activator: () => Navigator.of(context).pop(),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
              if (isGallery && currentIndex > 0) _jumpToPage(currentIndex - 1);
            },
            const SingleActivator(LogicalKeyboardKey.arrowRight): () {
              if (isGallery && currentIndex < widget.galleryImages!.length - 1) {
                _jumpToPage(currentIndex + 1);
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyR): () => _rotateBy(1),
            const SingleActivator(LogicalKeyboardKey.keyR, shift: true): () =>
                _rotateBy(-1),
            const SingleActivator(LogicalKeyboardKey.digit1): _zoomToActualSize,
            const SingleActivator(LogicalKeyboardKey.digit2): _zoomToFitWidth,
            const SingleActivator(LogicalKeyboardKey.keyW): _zoomToFitWidth,
            const SingleActivator(LogicalKeyboardKey.digit0): _resetZoom,
          },
          child: Focus(autofocus: true, child: child),
        );
      },
    );
  }

  /// 工具栏在退出路由时提前淡出，避免 Hero 飞行过程中按钮残影重叠
  Widget _buildChromeFade(Widget child) {
    final routeAnimation = ModalRoute.of(context)?.animation;
    final uiLayer = IgnorePointer(
      ignoring: !_showUI,
      child: AnimatedOpacity(
        opacity: _showUI ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        child: child,
      ),
    );
    if (routeAnimation == null) return uiLayer;
    return AnimatedBuilder(
      animation: routeAnimation,
      builder: (context, inner) {
        final status = routeAnimation.status;
        final opacity = status == AnimationStatus.reverse
            ? Curves.easeIn.transform(
                ((routeAnimation.value - 0.55) / 0.45).clamp(0.0, 1.0),
              )
            : routeAnimation.value.clamp(0.0, 1.0);
        return Opacity(opacity: opacity, child: inner);
      },
      child: uiLayer,
    );
  }

  Widget _buildHero(String? heroTag, Widget child) {
    if (heroTag == null || !_heroEnabled) return child;
    return Hero(
      tag: heroTag,
      flightShuttleBuilder:
          (flightContext, animation, direction, fromContext, toContext) {
            void statusListener(AnimationStatus status) {
              if (status == AnimationStatus.completed ||
                  status == AnimationStatus.dismissed) {
                animation.removeStatusListener(statusListener);
                if (direction == HeroFlightDirection.pop) {
                  HeroVisibilityController.instance.startPopping();
                }
              }
            }

            animation.addStatusListener(statusListener);
            return child;
          },
      child: child,
    );
  }

  Widget _buildDesktopToolbar() {
    if (!PlatformUtils.isDesktop) return const SizedBox.shrink();
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '${l10n.imageViewer_rotateLeft} (Shift+R)',
            icon: const Icon(Symbols.rotate_left_rounded, color: Colors.white, size: 20),
            onPressed: () => _rotateBy(-1),
          ),
          IconButton(
            tooltip: '${l10n.imageViewer_rotateRight} (R)',
            icon: const Icon(Symbols.rotate_right_rounded, color: Colors.white, size: 20),
            onPressed: () => _rotateBy(1),
          ),
          IconButton(
            tooltip: '${l10n.imageViewer_actualSize} (1)',
            icon: const Text(
              '1:1',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: _zoomToActualSize,
          ),
          IconButton(
            tooltip: '${l10n.imageViewer_fitWidth} (W / 2)',
            icon: const Icon(
              Symbols.fit_screen_rounded,
              color: Colors.white,
              size: 20,
            ),
            onPressed: _zoomToFitWidth,
          ),
          IconButton(
            tooltip: '${l10n.imageViewer_resetZoom} (0)',
            icon: const Icon(
              Symbols.zoom_out_map_rounded,
              color: Colors.white,
              size: 20,
            ),
            onPressed: _resetZoom,
          ),
        ],
      ),
    );
  }

  /// 画廊底部水平缩略图预览与长按/拖拽快速跳转条
  Widget _buildScrubBar(List<String> images) {
    const tileWidth = 44.0;
    const tileSpacing = 4.0;
    const itemExtent = tileWidth + tileSpacing;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final stripThumbPx = (tileWidth * dpr).round().clamp(88, 256);
    final previewThumbPx = (88 * dpr).round().clamp(120, 320);

    return LayoutBuilder(
      builder: (context, constraints) {
        final stripWidth = math.min(
          constraints.maxWidth - 24,
          images.length * itemExtent + 12,
        );
        int indexFromDx(double dx) {
          final offset = _scrubScrollController.hasClients
              ? _scrubScrollController.offset
              : 0.0;
          final raw = ((dx + offset - 6) / itemExtent).floor();
          return raw.clamp(0, images.length - 1);
        }

        final previewIdx = _scrubPreviewIndex;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (previewIdx != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Transform.translate(
                    offset: Offset(
                      (_scrubPointerX - 48).clamp(
                        12.0,
                        math.max(12.0, constraints.maxWidth - 108),
                      ),
                      0,
                    ),
                    child: Container(
                      width: 96,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xE614161B),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: SizedBox(
                              width: 88,
                              height: 64,
                              child: Image(
                                image: ImageViewerHelpers.wrapThumbnailProvider(
                                  _getThumbnailForIndex(previewIdx) ??
                                      images[previewIdx],
                                  maxDimension: previewThumbPx,
                                ),
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.low,
                                errorBuilder: (_, _, _) => const Icon(
                                  Symbols.broken_image_rounded,
                                  color: Colors.white38,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${previewIdx + 1} / ${images.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            GestureDetector(
              onHorizontalDragStart: (d) {
                setState(() {
                  _scrubPointerX = d.globalPosition.dx;
                  _scrubPreviewIndex = indexFromDx(d.localPosition.dx);
                });
              },
              onHorizontalDragUpdate: (d) {
                setState(() {
                  _scrubPointerX = d.globalPosition.dx;
                  _scrubPreviewIndex = indexFromDx(d.localPosition.dx);
                });
              },
              onHorizontalDragEnd: (_) {
                final target = _scrubPreviewIndex;
                setState(() => _scrubPreviewIndex = null);
                if (target != null) _jumpToPage(target);
              },
              onHorizontalDragCancel: () =>
                  setState(() => _scrubPreviewIndex = null),
              onLongPressStart: (d) {
                setState(() {
                  _scrubPointerX = d.globalPosition.dx;
                  _scrubPreviewIndex = indexFromDx(d.localPosition.dx);
                });
              },
              onLongPressMoveUpdate: (d) {
                setState(() {
                  _scrubPointerX = d.globalPosition.dx;
                  _scrubPreviewIndex = indexFromDx(d.localPosition.dx);
                });
              },
              onLongPressEnd: (_) {
                final target = _scrubPreviewIndex;
                setState(() => _scrubPreviewIndex = null);
                if (target != null) _jumpToPage(target);
              },
              child: Container(
                height: 54,
                width: stripWidth,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.56),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: ListView.builder(
                  controller: _scrubScrollController,
                  scrollDirection: Axis.horizontal,
                  itemCount: images.length,
                  itemBuilder: (context, index) {
                    final active =
                        index == (_scrubPreviewIndex ?? currentIndex);
                    final thumb =
                        _getThumbnailForIndex(index) ?? images[index];
                    return GestureDetector(
                      onTap: () => _jumpToPage(index),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: tileWidth,
                        margin: const EdgeInsets.symmetric(
                          horizontal: tileSpacing / 2,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: active ? Colors.white : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Opacity(
                          opacity: active ? 1.0 : 0.62,
                          child: Image(
                            image: ImageViewerHelpers.wrapThumbnailProvider(
                              thumb,
                              maxDimension: stripThumbPx,
                            ),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.low,
                            errorBuilder: (_, _, _) => Container(
                              color: Colors.white12,
                              child: const Icon(
                                Symbols.image_not_supported_rounded,
                                size: 14,
                                color: Colors.white38,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  GestureConfig _buildGestureConfig({required bool inPageView}) {
    final isDesktop = PlatformUtils.isDesktop;
    return GestureConfig(
      minScale: 0.9,
      animationMinScale: 0.65,
      maxScale: isDesktop ? 8.0 : 4.0,
      animationMaxScale: isDesktop ? 9.0 : 4.6,
      speed: 1.0,
      inertialSpeed: 500.0,
      initialScale: 1.0,
      inPageView: inPageView,
      initialAlignment: InitialAlignment.center,
    );
  }

  Widget _buildMemoryViewer(BuildContext context) {
    final maxDim = _viewerDecodeCap;
    final provider = ImageViewerHelpers.wrapViewerProvider(
      MemoryImage(widget.imageBytes!),
      maxDimension: maxDim,
      allowResize: true,
    );
    return _wrapDesktopShortcuts(
      context,
      AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
        child: ExtendedImageSlidePage(
          slideAxis: SlideAxis.vertical,
          slideType: SlideType.onlyImage,
          resetPageDuration: const Duration(milliseconds: 260),
          slidePageBackgroundHandler: (offset, pageSize) {
            final progress = (offset.dy.abs() / (pageSize.height / 2)).clamp(
              0.0,
              1.0,
            );
            return Colors.black.withValues(alpha: 1.0 - progress);
          },
          slideScaleHandler: (offset, {ExtendedImageSlidePageState? state}) {
            final progress = (offset.dy.abs() / 600).clamp(0.0, 0.25);
            return 1.0 - progress;
          },
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTapUp: _handleSingleTap,
                  onLongPress: () => _showBytesContextMenu(context),
                  onSecondaryTapUp: (details) => _showBytesContextMenu(
                    context,
                    position: details.globalPosition,
                  ),
                  child: RotatedBox(
                    quarterTurns: _rotationTurns,
                    child: ExtendedImage(
                      image: provider,
                      width: double.infinity,
                      height: double.infinity,
                      fit: BoxFit.contain,
                      mode: ExtendedImageMode.gesture,
                      enableSlideOutPage: true,
                      extendedImageGestureKey: _gestureKeyFor(0),
                      initGestureConfigHandler: (_) {
                        return _buildGestureConfig(inPageView: false);
                      },
                      onDoubleTap: (state) => _handleDoubleTap(state),
                    ),
                  ),
                ),
                _buildChromeFade(
                  Stack(
                    children: [
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 100,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.6),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: MediaQuery.paddingOf(context).top + 10,
                        right: 20,
                        child: CircleAvatar(
                          backgroundColor: Colors.black.withValues(alpha: 0.5),
                          child: IconButton(
                            icon: const Icon(Symbols.close_rounded, color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ),
                      ),
                      Positioned(
                        top: MediaQuery.paddingOf(context).top + 10,
                        left: 20,
                        child: CircleAvatar(
                          backgroundColor: Colors.black.withValues(alpha: 0.5),
                          child: _isSaving
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  ),
                                )
                              : IconButton(
                                  icon: const Icon(
                                    Symbols.save_alt_rounded,
                                    color: Colors.white,
                                  ),
                                  onPressed: _saveMemoryImage,
                                ),
                        ),
                      ),
                      if (PlatformUtils.isDesktop)
                        Positioned(
                          bottom: MediaQuery.paddingOf(context).bottom + 20,
                          left: 0,
                          right: 0,
                          child: Center(child: _buildDesktopToolbar()),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNetworkImage({
    required int index,
    required String url,
    required String? thumbUrl,
    required String? heroTag,
    required bool inPageView,
  }) {
    final maxDim = _viewerDecodeCap;
    final isAvif = ImageViewerHelpers.isLikelyAvifUrl(url);
    final baseProvider = isAvif
        ? appImageProvider(url, maxWidth: maxDim, maxHeight: maxDim)
        : appImageProvider(url);
    final provider = ImageViewerHelpers.wrapViewerProvider(
      baseProvider,
      maxDimension: maxDim,
      allowResize: !isAvif,
    );

    return RotatedBox(
      quarterTurns: index == currentIndex ? _rotationTurns : 0,
      child: ExtendedImage(
        image: provider,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.contain,
        mode: ExtendedImageMode.gesture,
        enableSlideOutPage: true,
        extendedImageGestureKey: _gestureKeyFor(index),
        heroBuilderForSlidingPage: heroTag != null
            ? (child) => _buildHero(heroTag, child)
            : null,
        initGestureConfigHandler: (_) =>
            _buildGestureConfig(inPageView: inPageView),
        onDoubleTap: (state) => _handleDoubleTap(state, imageUrl: url),
        loadStateChanged: (state) {
          if (state.extendedImageLoadState == LoadState.loading) {
            final memo =
                (thumbUrl != null ? ImageDecodeSpecMemo.peek(thumbUrl) : null) ??
                ImageDecodeSpecMemo.peek(url);
            if (memo != null) {
              // 直接复用源图登记的精确 provider 实例，切勿重包 ResizeImage/wrapViewerProvider，
              // 否则会破坏 ImageCache key 导致 miss。
              return Image(image: memo, fit: BoxFit.contain);
            }
            if (thumbUrl != null && thumbUrl != url) {
              return Image(
                image: ImageViewerHelpers.wrapViewerProvider(
                  appImageProvider(thumbUrl),
                  maxDimension: maxDim,
                  allowResize: !ImageViewerHelpers.isLikelyAvifUrl(thumbUrl),
                ),
                fit: BoxFit.contain,
              );
            }
            return const Center(child: LoadingSpinner());
          }
          if (state.extendedImageLoadState == LoadState.failed) {
            return _ImageDecodeFallback(
              imageUrl: url,
              cacheManager: _cacheManager,
              maxDecodeDimension: maxDim,
            );
          }
          if (state.extendedImageLoadState == LoadState.completed) {
            final info = state.extendedImageInfo;
            if (info != null) {
              _imageSizeCache[url] = Size(
                info.image.width.toDouble(),
                info.image.height.toDouble(),
              );
            }
          }
          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.imageBytes != null) {
      return _buildMemoryViewer(context);
    }

    final images = widget.galleryImages ?? [widget.imageUrl!];
    final isGallery = images.length > 1;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return _wrapDesktopShortcuts(
      context,
      AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
        child: ExtendedImageSlidePage(
          slideAxis: SlideAxis.vertical,
          slideType: SlideType.onlyImage,
          resetPageDuration: const Duration(milliseconds: 260),
          slidePageBackgroundHandler: (offset, pageSize) {
            final progress = (offset.dy.abs() / (pageSize.height / 2)).clamp(
              0.0,
              1.0,
            );
            return Colors.black.withValues(alpha: 1.0 - progress);
          },
          slideScaleHandler: (offset, {ExtendedImageSlidePageState? state}) {
            final progress = (offset.dy.abs() / 600).clamp(0.0, 0.25);
            return 1.0 - progress;
          },
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                if (!isGallery)
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: _handleSingleTap,
                    onLongPress: () => _showContextMenu(context),
                    onSecondaryTapUp: (details) => _showContextMenu(
                      context,
                      position: details.globalPosition,
                    ),
                    child: _buildNetworkImage(
                      index: 0,
                      url: widget.imageUrl!,
                      thumbUrl: widget.thumbnailUrl,
                      heroTag: _getHeroTagForIndex(0),
                      inPageView: false,
                    ),
                  )
                else
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: _handleSingleTap,
                    onLongPress: () => _showContextMenu(context),
                    onSecondaryTapUp: (details) => _showContextMenu(
                      context,
                      position: details.globalPosition,
                    ),
                    child: ExtendedImageGesturePageView.builder(
                      itemCount: images.length,
                      physics: const BouncingScrollPhysics(),
                      controller: _pageController,
                      onPageChanged: (index) {
                        _lastSwipeDirection = index > currentIndex ? 1 : -1;
                        _stopSpringAnimation();
                        setState(() {
                          currentIndex = index;
                          _rotationTurns = 0;
                        });
                        _activeHeroPage.value = index;
                        HeroVisibilityController.instance.setHiddenTag(
                          _getHeroTagForIndex(index),
                        );
                        _preloadDirectionalImages();
                        _scrollScrubToCurrent();
                      },
                      itemBuilder: (context, index) {
                        final url = images[index];
                        final thumbUrl = _getThumbnailForIndex(index);
                        return ValueListenableBuilder<int>(
                          valueListenable: _activeHeroPage,
                          builder: (context, activePage, _) {
                            final heroTag = index == activePage
                                ? _getHeroTagForIndex(index)
                                : null;
                            return _buildNetworkImage(
                              index: index,
                              url: url,
                              thumbUrl: thumbUrl,
                              heroTag: heroTag,
                              inPageView: true,
                            );
                          },
                        );
                      },
                    ),
                  ),

                _buildChromeFade(
                  Stack(
                    children: [
                      // 顶部渐变阴影
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 100,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.6),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),

                      // 顶部页码指示器（点击打开缩略图网格）
                      if (isGallery)
                        Positioned(
                          top: topPad + 14,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: Material(
                              color: Colors.black.withValues(alpha: 0.52),
                              borderRadius: BorderRadius.circular(20),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => _openThumbnailGrid(images),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${currentIndex + 1} / ${images.length}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Symbols.grid_view_rounded,
                                        color: Colors.white70,
                                        size: 14,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),

                      // 关闭按钮
                      Positioned(
                        top: topPad + 10,
                        right: 20,
                        child: CircleAvatar(
                          backgroundColor: Colors.black.withValues(alpha: 0.5),
                          child: IconButton(
                            icon: const Icon(Symbols.close_rounded, color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ),
                      ),

                      // 保存按钮（移动端相册 / 桌面端另存为）
                      Positioned(
                        top: topPad + 10,
                        left: 20,
                        child: CircleAvatar(
                          backgroundColor: Colors.black.withValues(alpha: 0.5),
                          child: _isSaving
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  ),
                                )
                              : IconButton(
                                  tooltip: PlatformUtils.isDesktop
                                      ? context.l10n.imageViewer_saveImageToFile
                                      : context.l10n.share_saveToGallery,
                                  icon: const Icon(
                                    Symbols.save_alt_rounded,
                                    color: Colors.white,
                                  ),
                                  onPressed: _saveCurrentImage,
                                ),
                        ),
                      ),

                      // 分享按钮
                      if (widget.enableShare)
                        Positioned(
                          top: topPad + 10,
                          left: 70,
                          child: CircleAvatar(
                            backgroundColor: Colors.black.withValues(
                              alpha: 0.5,
                            ),
                            child: _isSharing
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    ),
                                  )
                                : IconButton(
                                    icon: const Icon(
                                      Symbols.share_rounded,
                                      color: Colors.white,
                                    ),
                                    onPressed: _shareImage,
                                  ),
                          ),
                        ),

                      // 底部：桌面工具栏 + 画廊缩略图预览条 + 文件名
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: Container(
                          padding: EdgeInsets.only(
                            left: 12,
                            right: 12,
                            top: 16,
                            bottom: bottomPad + 12,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.65),
                                Colors.transparent,
                              ],
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isGallery) ...[
                                _buildScrubBar(images),
                                const SizedBox(height: 8),
                              ],
                              if (PlatformUtils.isDesktop) ...[
                                _buildDesktopToolbar(),
                                const SizedBox(height: 8),
                              ],
                              if (_currentFilename != null &&
                                  _currentFilename!.isNotEmpty)
                                Text(
                                  _currentFilename!,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 图片解码 fallback 组件（SVG / AVIF）
class _ImageDecodeFallback extends StatefulWidget {
  final String imageUrl;
  final AppCacheManager cacheManager;
  final int maxDecodeDimension;

  const _ImageDecodeFallback({
    required this.imageUrl,
    required this.cacheManager,
    required this.maxDecodeDimension,
  });

  @override
  State<_ImageDecodeFallback> createState() => _ImageDecodeFallbackState();
}

class _ImageDecodeFallbackState extends State<_ImageDecodeFallback> {
  ScalableImage? _svgSi;
  bool _checked = false;
  bool _isSvg = false;
  bool _isAvif = false;

  @override
  void initState() {
    super.initState();
    _detectAndDecode();
  }

  Future<void> _detectAndDecode() async {
    try {
      final file = await widget.cacheManager.getSingleFile(widget.imageUrl);
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || !mounted) return;

      if (_isSvgContent(bytes)) {
        final svgString = SvgUtils.sanitize(String.fromCharCodes(bytes));
        final si = ScalableImage.fromSvgString(svgString, warnF: (_) {});
        if (mounted) {
          setState(() {
            _svgSi = si;
            _isSvg = true;
            _checked = true;
          });
        }
        return;
      }

      if (_isAvifContent(bytes)) {
        if (mounted) {
          setState(() {
            _isAvif = true;
            _checked = true;
          });
        }
        return;
      }

      if (mounted) setState(() => _checked = true);
    } catch (_) {
      if (mounted) setState(() => _checked = true);
    }
  }

  bool _isSvgContent(List<int> bytes) {
    if (bytes.length < 5) return false;
    var start = 0;
    while (start < bytes.length &&
        (bytes[start] <= 32 ||
            bytes[start] == 0xEF ||
            bytes[start] == 0xBB ||
            bytes[start] == 0xBF)) {
      start++;
    }
    if (start >= bytes.length - 4) return false;
    final prefix = String.fromCharCodes(bytes.sublist(start, start + 5));
    return prefix.startsWith('<svg') || prefix.startsWith('<?xml');
  }

  bool _isAvifContent(List<int> bytes) {
    if (bytes.length < 12) return false;
    final ftyp = String.fromCharCodes(bytes.sublist(4, 8));
    if (ftyp != 'ftyp') return false;
    final brand = String.fromCharCodes(bytes.sublist(8, 12));
    return brand == 'avif' || brand == 'avis' || brand == 'mif1';
  }

  @override
  Widget build(BuildContext context) {
    if (_isSvg && _svgSi != null) {
      return Center(
        child: ScalableImageWidget(si: _svgSi!, fit: BoxFit.contain),
      );
    }
    if (_isAvif) {
      return Center(
        child: Image(
          image: AvifImageProvider(
            widget.imageUrl,
            targetWidth: widget.maxDecodeDimension,
            targetHeight: widget.maxDecodeDimension,
          ),
          fit: BoxFit.contain,
        ),
      );
    }
    if (!_checked) {
      return const Center(child: LoadingSpinner());
    }
    return const Center(
      child: Icon(Symbols.broken_image_rounded, size: 64, color: Colors.white54),
    );
  }
}

class _BytesMenuRow extends StatelessWidget {
  final IconData icon;
  final String label;

  const _BytesMenuRow({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)],
    );
  }
}
