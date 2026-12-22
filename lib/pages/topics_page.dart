import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui show lerpDouble;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        ClipRectLayer,
        LayerHandle,
        PaintingContext,
        RenderProxyBox,
        ScrollCacheExtent;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/category.dart';
import '../models/search_filter.dart';
import '../models/shortcut_binding.dart';
import '../models/topic.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/app_state_refresher.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/pinned_categories_provider.dart';
import '../providers/preferences_provider.dart';
import '../providers/read_later_provider.dart';
import '../providers/selected_topic_provider.dart';
import '../providers/shortcut_provider.dart';
import '../providers/theme_provider.dart';
import '../services/clipboard_topic_link_service.dart';
import '../services/toast_service.dart';
import '../theme/app_colors.dart';
import '../utils/blocked_user_filter.dart';
import '../utils/dialog_utils.dart';
import '../utils/platform_utils.dart';
import '../utils/responsive.dart';
import '../widgets/common/error_view.dart';
import '../widgets/common/fading_edge_scroll_view.dart';
import '../widgets/common/loading_dialog.dart';
import '../widgets/common/notification_icon_button.dart';
import '../widgets/common/search_capsule.dart';
import '../widgets/common/tag_selection_sheet.dart';
import '../widgets/common/topic_badges.dart';
import '../widgets/layout/adaptive_scaffold.dart' show BottomNavClearance;
import '../widgets/layout/master_detail_layout.dart';
import '../widgets/offline_indicator.dart';
import '../widgets/read_later/read_later_feed_entry.dart';
import '../widgets/topic/category_drawer.dart';
import '../widgets/topic/category_tab_manager_sheet.dart';
import '../widgets/topic/filter_dropdown.dart';
import '../widgets/topic/keyword_filter_hint_bar.dart';
import '../widgets/topic/pinned_topics_header.dart';
import '../widgets/topic/topic_item_builder.dart';
import '../widgets/topic/topic_list_skeleton.dart';
import 'category_topics_page.dart';
import 'search_page.dart';
import 'topic_detail_page/topic_detail_page.dart';
import 'webview_login_page.dart';

class ScrollToTopNotifier extends StateNotifier<int> {
  ScrollToTopNotifier() : super(0);

  void trigger() => state++;
}

final scrollToTopProvider = StateNotifierProvider<ScrollToTopNotifier, int>((
  ref,
) {
  return ScrollToTopNotifier();
});

/// 顶栏/底栏可见性控制器（0.0 = 完全隐藏, 1.0 = 完全显示）。
///
/// 滚动期间通过 [setScrollVisibility] 直接更新内部 [listenable]，驱动
/// `AdaptiveScaffold` 内局部 `FractionalTranslation` 做 paint-only 位移，
/// 避免逐帧重建整棵 `AdaptiveScaffold`；同时保留兼容 `state = 1.0` 复位接口。
class BarVisibilityController extends StateController<double> {
  BarVisibilityController() : super(1.0);

  final ValueNotifier<double> listenable = ValueNotifier<double>(1.0);

  void setScrollVisibility(double value) {
    final clamped = value.clamp(0.0, 1.0);
    final current = listenable.value;
    final atEdge =
        (clamped == 0.0 && current != 0.0) ||
        (clamped == 1.0 && current != 1.0);
    if (!atEdge && (clamped - current).abs() <= 0.002) return;
    listenable.value = clamped;
  }

  @override
  double get state => listenable.value;

  @override
  set state(double value) {
    final clamped = value.clamp(0.0, 1.0);
    listenable.value = clamped;
    if (super.state != clamped) {
      super.state = clamped;
    }
  }

  @override
  void dispose() {
    listenable.dispose();
    super.dispose();
  }
}

/// 顶栏/底栏可见性进度（0.0 = 完全隐藏, 1.0 = 完全显示）
final barVisibilityProvider =
    StateNotifierProvider<BarVisibilityController, double>((ref) {
      return BarVisibilityController();
    });

/// 供 `AdaptiveScaffold` 局部订阅的可见性 [ValueListenable<double>]，
/// 滚动期间零 `AdaptiveScaffold` 整树重建。
final barVisibilityListenableProvider = Provider<ValueListenable<double>>((
  ref,
) {
  return ref.watch(barVisibilityProvider.notifier).listenable;
});

/// FAB 是否处于刷新模式（用户正在向上滚动时为 true）
final fabRefreshModeProvider = StateProvider<bool>((ref) => false);

/// FAB 触发刷新信号
final fabRefreshSignalProvider =
    StateNotifierProvider<ScrollToTopNotifier, int>((ref) {
      return ScrollToTopNotifier();
    });

/// Header 区域常量。
///
/// 顶部 = 常驻工具栏 48px（☰ + 聚合筛选菜单标题「最新 ▾」+ 右簇搜索落位·🔔）。
/// 可折叠段三段式：搜索胶囊行 48 → 分类 chips 行 40 → 条件标签行 36。
const _toolbarRowHeight = 48.0;
const _capsuleRowHeight = 48.0;
const _navRowHeight = 40.0;
const _tagsRowHeight = 36.0;

final SpringDescription _kHeaderSpring = kDrawerMotionSpring.description;

/// 顶栏收放控制器：胶囊段位置驱动 + 弹簧跟随器，工具段 enterAlways 增量驱动。
class _HeaderCollapseController extends ChangeNotifier {
  _HeaderCollapseController({
    required this._vsync,
    required this.onVisibilityChanged,
    required this._locked,
    required double extent,
  }) {
    _applyExtent(extent);
  }

  final TickerProvider _vsync;
  final ValueChanged<double> onVisibilityChanged;

  AnimationController? _snapAnim;
  double _capsuleOffset = 0.0;
  double _barOffset = 0.0;
  double _barExtent = _capsuleRowHeight;
  double _extent = _capsuleRowHeight;
  bool _locked;
  double _lastReportedVisibility = 1.0;

  double gestureStartPixels = 0.0;
  double gestureStartBarOffset = 0.0;

  void noteGestureStart(double pixels) {
    gestureStartPixels = pixels;
    gestureStartBarOffset = _barOffset;
  }

  Ticker? _morphTicker;
  double _morph = 0.0;
  double _morphVelocity = 0.0;
  Duration? _lastMorphTick;

  double get morphProgress => _morph;

  double get rowProgress {
    final raw = (_capsuleOffset / _capsuleRowHeight).clamp(0.0, 1.0);
    return raw > _morph ? raw : _morph;
  }

  double get _morphTarget =>
      (_capsuleOffset / _capsuleRowHeight).clamp(0.0, 1.0);

  void _syncMorph() {
    if ((_morphTarget - _morph).abs() < 0.001) return;
    final ticker = _morphTicker ??= _vsync.createTicker(_onMorphTick);
    if (!ticker.isActive) {
      _lastMorphTick = null;
      ticker.start();
    }
  }

  void _onMorphTick(Duration elapsed) {
    final last = _lastMorphTick;
    _lastMorphTick = elapsed;
    final dt =
        ((last == null ? 16.7 : (elapsed - last).inMicroseconds / 1000.0) /
                1000.0)
            .clamp(0.0, 0.05);
    final target = _morphTarget;
    final spring = SpringSimulation(
      _kHeaderSpring,
      _morph,
      target,
      _morphVelocity,
    );
    _morph = spring.x(dt).clamp(0.0, 1.0);
    _morphVelocity = spring.dx(dt);
    if ((target - _morph).abs() < 0.003 && _morphVelocity.abs() < 0.05) {
      _morph = target;
      _morphVelocity = 0.0;
      _morphTicker?.stop();
      _lastMorphTick = null;
    }
    notifyListeners();
  }

  double get capsuleOffset => _capsuleOffset;
  double get barOffset => _barOffset;
  double get barExtent => _barExtent;

  double get barProgress =>
      _barExtent <= 0 ? 0.0 : (_barOffset / _barExtent).clamp(0.0, 1.0);

  double get chipFlightProgress => barProgress;
  double get extent => _extent;

  set extent(double value) {
    if (_extent == value) return;
    _applyExtent(value);
    stopSnap();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setBarOffset(_barOffset.clamp(0.0, _barExtent), force: true);
    });
  }

  void _applyExtent(double value) {
    _extent = value;
    final rest = value - _capsuleRowHeight;
    _barExtent = rest > 0 ? rest : _capsuleRowHeight;
  }

  bool get isSnapping => _snapAnim?.isAnimating ?? false;

  set locked(bool value) {
    if (_locked == value) return;
    _locked = value;
    if (value) {
      stopSnap();
      _setCapsuleOffset(0.0, instantMorph: true);
      _setBarOffset(0.0, force: true);
    }
  }

  void handleScroll(double delta, double pixels, {bool accumulateBar = true}) {
    if (_locked) return;
    stopSnap();
    final posOffset = pixels.clamp(0.0, _capsuleRowHeight);
    if (posOffset > _capsuleOffset || delta < 0) {
      _setCapsuleOffset(posOffset);
    }
    final cap = (pixels - _capsuleRowHeight).clamp(0.0, _barExtent);
    final next = accumulateBar
        ? (_barOffset + delta).clamp(0.0, cap)
        : _barOffset.clamp(0.0, cap);
    _setBarOffset(next);
  }

  void snapBar(double target, {double velocity = 0, Duration? duration}) {
    if (_locked) return;
    stopSnap();
    if (duration == Duration.zero) {
      _setBarOffset(target);
      return;
    }
    if (_barOffset == target && velocity == 0) return;
    final controller = AnimationController.unbounded(vsync: _vsync);
    _snapAnim = controller;
    controller.addListener(() {
      _setBarOffset(controller.value.clamp(0.0, _barExtent));
    });
    controller
        .animateWith(
          SpringSimulation(_kHeaderSpring, _barOffset, target, velocity),
        )
        .whenComplete(() {
          if (identical(_snapAnim, controller)) {
            _snapAnim = null;
            _setBarOffset(target);
          }
          controller.dispose();
        });
  }

  void snapBarToNearest({double velocity = 0, double? listPixels}) {
    if (_locked) return;
    if (_barOffset <= 0 || _barOffset >= _barExtent) return;
    double target = _barOffset > _barExtent / 2 ? _barExtent : 0.0;
    if (target >= _barExtent && listPixels != null) {
      final cap = (listPixels - _capsuleRowHeight).clamp(0.0, _barExtent);
      if (cap < _barExtent) target = 0.0;
    }
    snapBar(target, velocity: velocity);
  }

  double visibleExtentFor(double tabExtent) {
    final capsuleVisible = _capsuleRowHeight * (1.0 - rowProgress);
    final rest = tabExtent - _capsuleRowHeight;
    final barVisible = rest > 0 ? rest * (1.0 - barProgress) : 0.0;
    return capsuleVisible + barVisible;
  }

  double collapsedAnchorFor(double tabExtent) {
    final rest = tabExtent - _capsuleRowHeight;
    final barCollapsed = rest > 0 ? rest * barProgress : 0.0;
    return _capsuleOffset + barCollapsed;
  }

  void expand({bool animate = true}) {
    if (_locked) {
      _setCapsuleOffset(0.0, instantMorph: true);
      _setBarOffset(0.0);
      return;
    }
    _setCapsuleOffset(0.0, instantMorph: !animate);
    if (animate) {
      snapBar(0.0);
    } else {
      stopSnap();
      _setBarOffset(0.0);
    }
  }

  void stopSnap() {
    final anim = _snapAnim;
    if (anim == null) return;
    _snapAnim = null;
    anim.stop();
    anim.dispose();
  }

  void _setCapsuleOffset(double value, {bool instantMorph = false}) {
    if (_capsuleOffset != value) {
      _capsuleOffset = value;
      if (instantMorph) {
        _morphTicker?.stop();
        _lastMorphTick = null;
        _morph = _morphTarget;
      } else {
        _syncMorph();
      }
      notifyListeners();
    } else if (instantMorph && _morph != _morphTarget) {
      _morphTicker?.stop();
      _lastMorphTick = null;
      _morph = _morphTarget;
      notifyListeners();
    }
  }

  void _setBarOffset(double value, {bool force = false}) {
    if (_barOffset == value && !force) return;
    _barOffset = value;
    notifyListeners();
    final visibility = (1.0 - barProgress).clamp(0.0, 1.0);
    if (visibility != _lastReportedVisibility &&
        ((visibility - _lastReportedVisibility).abs() > 0.01 ||
            visibility == 0.0 ||
            visibility == 1.0 ||
            force)) {
      _lastReportedVisibility = visibility;
      onVisibilityChanged(visibility);
    }
  }

  @override
  void dispose() {
    stopSnap();
    _morphTicker?.dispose();
    super.dispose();
  }
}

/// 顶带 + 深区工具段的吸附物理（耦合收尾）。
class _TopSnapScrollPhysics extends ScrollPhysics {
  const _TopSnapScrollPhysics({required this.controller, super.parent});

  final _HeaderCollapseController controller;

  @override
  _TopSnapScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _TopSnapScrollPhysics(
      controller: controller,
      parent: buildParent(ancestor),
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final base = super.createBallisticSimulation(position, velocity);
    if (position.outOfRange) return base;

    final endPixels = base?.x(100.0) ?? position.pixels;
    if (!endPixels.isFinite) return base;
    const band = _capsuleRowHeight;

    if (endPixels > 0 && endPixels < band) {
      final fromDeep = controller.gestureStartPixels >= band;
      double target;
      if (fromDeep) {
        target = endPixels < band / 4 ? 0.0 : band;
      } else {
        target = endPixels > band * 3 / 4 ? band : 0.0;
      }
      if (target > position.maxScrollExtent) target = 0.0;
      if (target == position.pixels &&
          velocity.abs() < toleranceFor(position).velocity) {
        return null;
      }
      return ScrollSpringSimulation(
        _kHeaderSpring,
        position.pixels,
        target,
        velocity,
        tolerance: toleranceFor(position),
      );
    }

    final barExtent = controller.barExtent;
    final barOffset = controller.barOffset;
    if (position.pixels >= band &&
        barExtent > 0 &&
        barOffset > 0.5 &&
        barOffset < barExtent - 0.5) {
      final predicted = (barOffset + (endPixels - position.pixels)).clamp(
        0.0,
        barExtent,
      );
      if (predicted <= 0.5 || predicted >= barExtent - 0.5) return base;

      final startBar = controller.gestureStartBarOffset;
      double targetBar;
      if (startBar >= barExtent - 0.5) {
        targetBar = barOffset <= barExtent * 0.25 ? 0.0 : barExtent;
      } else if (startBar <= 0.5) {
        targetBar = barOffset >= barExtent * 0.75 ? barExtent : 0.0;
      } else {
        targetBar = barOffset > barExtent / 2 ? barExtent : 0.0;
      }
      var listTarget = position.pixels + (targetBar - barOffset);
      if (targetBar > barOffset && listTarget > position.maxScrollExtent) {
        listTarget = position.pixels - barOffset;
      }
      listTarget = listTarget.clamp(band, position.maxScrollExtent);
      if (listTarget == position.pixels &&
          velocity.abs() < toleranceFor(position).velocity) {
        return null;
      }
      return ScrollSpringSimulation(
        _kHeaderSpring,
        position.pixels,
        listTarget,
        velocity,
        tolerance: toleranceFor(position),
      );
    }

    return base;
  }
}

/// 抽屉拖拽桥：TabBarView physics 与 State 间的可变通道。
class _DrawerPullBridge {
  bool dragging = false;
  bool pulling = false;
}

/// 首页 TabBarView 首缘右滑拉出分类抽屉物理。
class _DrawerPullPagerPhysics extends ScrollPhysics {
  const _DrawerPullPagerPhysics({
    required this.bridge,
    required this.onPull,
    required this.onPullEnd,
    super.parent,
  });

  final _DrawerPullBridge bridge;
  final ValueChanged<double> onPull;
  final ValueChanged<double> onPullEnd;

  @override
  _DrawerPullPagerPhysics applyTo(ScrollPhysics? ancestor) {
    return _DrawerPullPagerPhysics(
      bridge: bridge,
      onPull: onPull,
      onPullEnd: onPullEnd,
      parent: buildParent(ancestor),
    );
  }

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) => true;

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (bridge.pulling) {
      onPull(offset);
      return 0;
    }
    return super.applyPhysicsToUserOffset(position, offset);
  }

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    if (bridge.dragging &&
        value < position.minScrollExtent &&
        position.pixels <= position.minScrollExtent + precisionErrorTolerance) {
      if (!bridge.pulling) bridge.pulling = true;
      onPull(position.minScrollExtent - value);
      return value - position.minScrollExtent;
    }
    if (bridge.pulling) {
      return value - position.pixels;
    }
    return super.applyBoundaryConditions(position, value);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (bridge.pulling) {
      bridge.pulling = false;
      onPullEnd(-velocity);
      return null;
    }
    return super.createBallisticSimulation(position, velocity);
  }
}

/// tab 列表滚动控制器：初始位置与 attach 后自动贴齐折叠锚位。
class _TabListScrollController extends ScrollController {
  _TabListScrollController({
    required this.initialOffsetResolver,
    required this.onAttachPosition,
  });

  final double Function() initialOffsetResolver;
  final void Function(ScrollPosition position) onAttachPosition;

  @override
  double get initialScrollOffset => initialOffsetResolver();

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    onAttachPosition(position);
  }
}

// ─── TopicsPage ───

/// 帖子列表页面 - 动态折叠头部 + 搜索胶囊 morph + 分类 Chips + 置顶分组
class TopicsPage extends ConsumerStatefulWidget {
  const TopicsPage({super.key, this.isActive = true});

  /// 是否为当前活跃主 tab（用于控制剪贴板链接检测与快捷键生效）
  final bool isActive;

  @override
  ConsumerState<TopicsPage> createState() => _TopicsPageState();
}

class _TopicsPageState extends ConsumerState<TopicsPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late TabController _tabController;

  final GlobalKey _selectedChipKey = GlobalKey();
  final GlobalKey _titlePrefixAnchorKey = GlobalKey();
  final GlobalKey _headerRootKey = GlobalKey();

  late final ShortcutScopeBinding _tabShortcutBinding = ShortcutScopeBinding(
    ref: ref,
    scope: ShortcutScope.master,
  );
  int _tabLength = 1;
  int _currentTabIndex = 0;
  List<int> _visiblePinnedIds = [];

  late final _HeaderCollapseController _headerController;
  bool _invalidateScheduled = false;
  Timer? _pointerScrollIdleTimer;
  bool _pointerScrolling = false;
  bool _pageTransitioning = false;

  final _DrawerPullBridge _drawerPullBridge = _DrawerPullBridge();
  late final _DrawerPullPagerPhysics _pagerPhysics = _DrawerPullPagerPhysics(
    bridge: _drawerPullBridge,
    onPull: CategoryDrawerHost.dragBy,
    onPullEnd: CategoryDrawerHost.settle,
    parent: const ClampingScrollPhysics(),
  );

  final Map<int?, ScrollController> _listControllers = {};
  final List<ScrollController> _pendingDisposeControllers = [];
  bool _pendingDisposeScheduled = false;

  ScrollController _listControllerFor(int? categoryId) {
    double anchor() => _headerController.collapsedAnchorFor(
      _collapsibleExtentFor(
        _visiblePinnedIds,
        ref.read(tabTagsProvider(categoryId)),
      ),
    );
    return _listControllers.putIfAbsent(
      categoryId,
      () => _TabListScrollController(
        initialOffsetResolver: anchor,
        onAttachPosition: (position) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final target = anchor();
            if (target <= 0) return;
            if (!position.hasPixels || !position.hasContentDimensions) {
              return;
            }
            if (position.pixels < target) {
              position.jumpTo(target.clamp(0.0, position.maxScrollExtent));
            }
          });
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _visiblePinnedIds = ref.read(pinnedCategoriesProvider);
    _tabLength = 1 + _visiblePinnedIds.length;
    _tabController = TabController(length: _tabLength, vsync: this);
    _tabController.addListener(_handleTabChange);
    _headerController = _HeaderCollapseController(
      vsync: this,
      locked: !ref.read(preferencesProvider).hideBarOnScroll,
      extent: _collapsibleExtentFor(
        _visiblePinnedIds,
        ref.read(tabTagsProvider(null)),
      ),
      onVisibilityChanged: (v) =>
          ref.read(barVisibilityProvider.notifier).setScrollVisibility(v),
    );
  }

  static double _collapsibleExtentFor(List<int> pinnedIds, List<String> tags) =>
      _capsuleRowHeight +
      (pinnedIds.isEmpty ? 0.0 : _navRowHeight) +
      (tags.isEmpty ? 0.0 : _tagsRowHeight);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!mounted || !widget.isActive) return;
    if (!ref.read(preferencesProvider).clipboardTopicLinkDetection) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    unawaited(ClipboardTopicLinkService.checkAndPrompt(context));
  }

  void _registerTabShortcuts() {
    if (!mounted || !widget.isActive) return;
    _tabShortcutBinding.register(context, {
      ShortcutAction.previousTab: () {
        if (_tabController.index > 0) {
          _tabController.animateTo(_tabController.index - 1);
        }
      },
      ShortcutAction.nextTab: () {
        if (_tabController.index < _tabController.length - 1) {
          _tabController.animateTo(_tabController.index + 1);
        }
      },
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _headerController.dispose();
    _pointerScrollIdleTimer?.cancel();
    for (final controller in _listControllers.values) {
      controller.dispose();
    }
    _listControllers.clear();
    _flushPendingDisposeControllers();
    _tabController.removeListener(_handleTabChange);
    _tabController.dispose();
    if (PlatformUtils.isDesktop) {
      _tabShortcutBinding.disposeDeferred();
    }
    super.dispose();
  }

  void _invalidateTopicTabs(List<int> pinnedIds) {
    if (_invalidateScheduled) return;
    _invalidateScheduled = true;
    Future.microtask(() {
      _invalidateScheduled = false;
      if (!mounted) return;
      final currentCategoryId = _currentCategoryId(pinnedIds);
      ref.read(topicListProvider(currentCategoryId).notifier).refresh();
      final staleTabs = <int?>{};
      for (final categoryId in [null, ...pinnedIds]) {
        if (categoryId == currentCategoryId) continue;
        staleTabs.add(categoryId);
      }
      final existing = ref.read(staleTabsProvider);
      ref.read(staleTabsProvider.notifier).state = {...existing, ...staleTabs};
    });
  }

  void _handleTabChange() {
    if (_tabController.indexIsChanging) return;
    if (_currentTabIndex == _tabController.index) return;
    setState(() {
      _currentTabIndex = _tabController.index;
    });
    final categoryId = _currentCategoryId();

    final staleTabs = ref.read(staleTabsProvider);
    if (staleTabs.contains(categoryId)) {
      ref.read(topicListProvider(categoryId).notifier).refresh();
      ref.read(staleTabsProvider.notifier).state = staleTabs.difference({
        categoryId,
      });
    }

    ref.read(currentTabCategoryIdProvider.notifier).state = categoryId;
    ref.read(activeSidebarCategoryIdProvider.notifier).state = categoryId;
  }

  void _pruneRemovedListControllers(List<int> pinnedIds) {
    if (_listControllers.isEmpty) return;
    final activeIds = pinnedIds.isEmpty ? const <int>{} : pinnedIds.toSet();
    List<int?>? removedKeys;
    for (final categoryId in _listControllers.keys) {
      if (categoryId != null && !activeIds.contains(categoryId)) {
        (removedKeys ??= <int?>[]).add(categoryId);
      }
    }
    if (removedKeys == null) return;

    for (final categoryId in removedKeys) {
      final controller = _listControllers.remove(categoryId);
      if (controller == null) continue;
      if (!controller.hasClients) {
        controller.dispose();
      } else {
        _pendingDisposeControllers.add(controller);
      }
    }
    if (_pendingDisposeControllers.isNotEmpty && !_pendingDisposeScheduled) {
      _pendingDisposeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pendingDisposeScheduled = false;
        _flushPendingDisposeControllers();
      });
    }
  }

  void _flushPendingDisposeControllers() {
    if (_pendingDisposeControllers.isEmpty) return;
    final toDispose = List<ScrollController>.of(_pendingDisposeControllers);
    _pendingDisposeControllers.clear();
    for (final controller in toDispose) {
      controller.dispose();
    }
  }

  void _syncTabsIfNeeded(List<int> pinnedIds) {
    final desiredLength = 1 + pinnedIds.length;
    _visiblePinnedIds = pinnedIds;
    _pruneRemovedListControllers(pinnedIds);
    if (desiredLength == _tabLength) return;

    final oldIndex = _tabController.index;
    _tabController.removeListener(_handleTabChange);
    _tabController.dispose();
    _tabLength = desiredLength;
    _tabController = TabController(length: _tabLength, vsync: this);
    _tabController.addListener(_handleTabChange);
    _currentTabIndex = oldIndex < _tabLength ? oldIndex : 0;
    _tabController.index = _currentTabIndex;
  }

  Future<void> _goToLogin() async {
    final result = await Navigator.of(context).push<bool>(
      InteractionPageRoute(builder: (_) => const WebViewLoginPage()),
    );
    if (result == true && mounted) {
      LoadingDialog.show(context, message: context.l10n.common_loadingData);
      AppStateRefresher.refreshAll(ref);

      try {
        await Future.wait([
          ref.read(currentUserProvider.future),
          ref.read(topicListProvider(null).future),
        ]).timeout(const Duration(seconds: 10));
      } catch (_) {}

      if (mounted) {
        LoadingDialog.hide(context);
      }
    }
  }

  void _showTopicIdDialog(BuildContext context) {
    final controller = TextEditingController();
    showAppDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.topics_jumpToTopic),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: InputDecoration(
            labelText: context.l10n.topics_topicId,
            hintText: context.l10n.topics_topicIdHint,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              final id = int.tryParse(controller.text.trim());
              Navigator.pop(context);
              if (id != null) {
                Navigator.push(
                  context,
                  InteractionPageRoute(
                    builder: (_) => TopicDetailPage(
                      topicId: id,
                      autoSwitchToMasterDetail: true,
                    ),
                  ),
                );
              }
            },
            child: Text(context.l10n.topics_jump),
          ),
        ],
      ),
    );
  }

  void _openCategoryDrawer() {
    CategoryDrawerHost.open();
  }

  Future<void> _openCategoryManager() async {
    final categoryId = await showAppBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const CategoryTabManagerSheet(),
    );

    if (categoryId != null && mounted) {
      final tabIndex = _visiblePinnedIds.indexOf(categoryId);
      if (tabIndex >= 0) {
        _tabController.animateTo(tabIndex + 1);
      }
    }
  }

  Future<void> _openTagSelection() async {
    final categoryId = _currentCategoryId();
    final currentTags = ref.read(tabTagsProvider(categoryId));
    final tagsAsync = ref.read(tagsProvider);
    final availableTags = tagsAsync.when(
      data: (tags) => tags,
      loading: () => <String>[],
      error: (e, s) => <String>[],
    );

    final result = await showAppBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => TagSelectionSheet(
        categoryId: categoryId,
        availableTags: availableTags,
        selectedTags: currentTags,
        maxTags: 99,
      ),
    );

    if (result != null && mounted) {
      ref.read(tabTagsProvider(categoryId).notifier).state = result;
    }
  }

  Category? _getCurrentCategory(
    List<int> pinnedIds,
    Map<int, Category>? categoryMap,
  ) {
    if (_currentTabIndex == 0 || categoryMap == null) return null;
    if (_currentTabIndex - 1 >= pinnedIds.length) return null;
    final categoryId = pinnedIds[_currentTabIndex - 1];
    return categoryMap[categoryId];
  }

  int? _currentCategoryId([List<int>? pinnedIds]) {
    if (_currentTabIndex == 0) return null;
    final List<int> ids = pinnedIds ?? _visiblePinnedIds;
    if (_currentTabIndex - 1 < ids.length) {
      return ids[_currentTabIndex - 1];
    }
    return null;
  }

  void _showDismissConfirmDialog(TopicListFilter currentFilter) {
    final label = currentFilter == TopicListFilter.newTopics
        ? context.l10n.topics_newTopics
        : context.l10n.topics_unreadTopics;
    showAppDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.topics_dismissConfirmTitle),
        content: Text(context.l10n.topics_dismissConfirmContent(label)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              _doDismiss();
            },
            child: Text(context.l10n.common_confirm),
          ),
        ],
      ),
    );
  }

  Future<void> _doDismiss() async {
    final categoryId = _currentCategoryId();
    try {
      await ref.read(topicListProvider(categoryId).notifier).dismissAll();
    } catch (e) {
      if (mounted) {
        ToastService.showError(S.current.common_operationFailed(e.toString()));
      }
    }
  }

  void _openSearch() {
    final pinnedIds = _visiblePinnedIds;
    final categoryMap = ref.read(categoryMapProvider).value;
    final currentCategory = _getCurrentCategory(pinnedIds, categoryMap);
    SearchFilter? filter;
    if (currentCategory != null) {
      String? parentSlug;
      if (currentCategory.parentCategoryId != null) {
        parentSlug = categoryMap?[currentCategory.parentCategoryId]?.slug;
      }
      filter = SearchFilter(
        categoryId: currentCategory.id,
        categorySlug: currentCategory.slug,
        categoryName: currentCategory.name,
        parentCategorySlug: parentSlug,
      );
    }
    Navigator.push(
      context,
      InteractionPageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, _, _) =>
            SearchPage(initialFilter: filter, heroCapsule: true),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformUtils.isDesktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _registerTabShortcuts();
      });
    }

    final topPadding = MediaQuery.paddingOf(context).top;
    final isLoggedIn = ref.watch(currentUserProvider).value != null;
    final allPinnedIds = ref.watch(pinnedCategoriesProvider);
    final categoryMapAsync = ref.watch(categoryMapProvider);
    final categoryMap = categoryMapAsync.value;
    final topicCategoryMap = categoryMap ?? const <int, Category>{};
    final visibleIds = ref.watch(visibleCategoryIdsProvider);
    final pinnedIds = visibleIds != null
        ? allPinnedIds.where((id) => visibleIds.contains(id)).toList()
        : allPinnedIds;
    final currentFilter = ref.watch(topicFilterProvider);
    _syncTabsIfNeeded(pinnedIds);

    ref.listen(activeSidebarCategoryIdProvider, (prev, next) {
      if (next == null && _tabController.index != 0) {
        _tabController.animateTo(0);
      } else if (next != null) {
        final latestVisibleIds = ref.read(visibleCategoryIdsProvider);
        final latestPinnedIds = ref.read(pinnedCategoriesProvider);
        final effectivePinnedIds = latestVisibleIds != null
            ? latestPinnedIds
                  .where((id) => latestVisibleIds.contains(id))
                  .toList()
            : latestPinnedIds;
        final targetIndex = effectivePinnedIds.indexOf(next);
        if (targetIndex >= 0 && _tabController.index != targetIndex + 1) {
          _tabController.animateTo(targetIndex + 1);
        }
      }
    });

    final currentCategoryId = _currentCategoryId(pinnedIds);
    final currentTags = ref.watch(tabTagsProvider(currentCategoryId));

    ref.listen(topicListGlobalParamsSignal, (_, _) {
      _invalidateTopicTabs(pinnedIds);
    });

    ref.listen(preferencesProvider.select((p) => p.hideBarOnScroll), (
      prev,
      next,
    ) {
      _headerController.locked = !next;
      if (!next) {
        ref.read(barVisibilityProvider.notifier).setScrollVisibility(1.0);
      }
    });

    ref.listen(scrollToTopProvider, (previous, next) {
      _headerController.expand();
    });

    ref.listen(barVisibilityProvider, (prev, next) {
      if (next == 1.0 && _headerController.barOffset > 0) {
        _headerController.snapBar(0.0, duration: Duration.zero);
      }
    });

    _headerController.extent = _collapsibleExtentFor(pinnedIds, currentTags);

    String? tabNameOf(int index) {
      if (index <= 0 || index - 1 >= pinnedIds.length) return null;
      return categoryMap?[pinnedIds[index - 1]]?.name;
    }

    final titlePrefix = _TitleTabPrefix(
      headerController: _headerController,
      tabController: _tabController,
      nameResolver: tabNameOf,
      anchorKey: _titlePrefixAnchorKey,
    );
    final filterMenu = _buildFilterMenu(isLoggedIn, currentFilter, titlePrefix);

    final drawerCategories = categoryMap?.values.toList() ?? const <Category>[];
    final quickTags = ref.watch(tagsProvider).value ?? const <String>[];

    return ControlledCategoryDrawer(
      categories: drawerCategories,
      selectedCategoryId: currentCategoryId,
      selectedTags: currentTags,
      quickTags: quickTags,
      enableEdgeSwipe: !Responsive.showNavigationRail(context),
      onSelectCategory: (selectedId) {
        if (selectedId == null) {
          _tabController.animateTo(0);
          return;
        }
        final tabIndex = pinnedIds.indexOf(selectedId);
        if (tabIndex >= 0) {
          _tabController.animateTo(tabIndex + 1);
          return;
        }
        final category = categoryMap?[selectedId];
        if (category != null) {
          Navigator.of(context).push(
            InteractionPageRoute(
              builder: (_) => CategoryTopicsPage(category: category),
            ),
          );
        }
      },
      onToggleTag: (tag) {
        final existing = ref.read(tabTagsProvider(currentCategoryId));
        final next = existing.contains(tag)
            ? existing.where((t) => t != tag).toList()
            : [...existing, tag];
        ref.read(tabTagsProvider(currentCategoryId).notifier).state = next;
      },
      onClearTags: () {
        ref.read(tabTagsProvider(currentCategoryId).notifier).state = const [];
      },
      onManageCategories: _openCategoryManager,
      child: Listener(
        onPointerDown: (_) => _cancelSnap(cancelPointerScrollSession: true),
        onPointerSignal: (event) {
          if (event is PointerScrollEvent &&
              _shouldHandlePointerScroll(event)) {
            _onPointerScroll(event);
          }
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false, overscroll: false),
            child: Stack(
              children: [
                Positioned.fill(
                  top: topPadding + _toolbarRowHeight,
                  child: DirectionalTabBarView(
                    controller: _tabController,
                    physics: _pagerPhysics,
                    children: [
                      _buildTabPage(null, topicCategoryMap),
                      for (final id in pinnedIds)
                        _buildTabPage(id, topicCategoryMap),
                    ],
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _CollapsibleHeader(
                    key: _headerRootKey,
                    controller: _headerController,
                    statusBarHeight: topPadding,
                    toolbarChild: _buildToolbar(isLoggedIn, filterMenu),
                    onSearchTap: _openSearch,
                    bellVisible:
                        isLoggedIn && !Responsive.showNavigationRail(context),
                    flightLabel: _ChipFlightLabel(
                      headerController: _headerController,
                      tabController: _tabController,
                      nameResolver: tabNameOf,
                      chipKey: _selectedChipKey,
                      anchorKey: _titlePrefixAnchorKey,
                      headerKey: _headerRootKey,
                    ),
                    collapsibleChild: Column(
                      children: [
                        if (pinnedIds.isNotEmpty)
                          _buildNavRow(pinnedIds, categoryMap),
                        if (currentTags.isNotEmpty) _buildTagsRow(currentTags),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 常驻工具栏（48px）：☰ + 聚合筛选标题「最新 ▾」+ 搜索落位格 + 🔔 + Debug。
  Widget _buildToolbar(bool isLoggedIn, Widget filterMenu) {
    return SizedBox(
      height: _toolbarRowHeight,
      child: TopBarIconScope(
        child: Row(
          children: [
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Symbols.menu_rounded),
              onPressed: _openCategoryDrawer,
              tooltip: context.l10n.topics_browseCategories,
              visualDensity: VisualDensity.compact,
            ),
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: filterMenu),
            ),
            _SearchSlotSpacer(controller: _headerController),
            if (isLoggedIn && !Responsive.showNavigationRail(context))
              const NotificationIconButton(compact: true),
            if (kDebugMode)
              IconButton(
                icon: const Icon(Symbols.bug_report_rounded),
                visualDensity: VisualDensity.compact,
                onPressed: () => _showTopicIdDialog(context),
                tooltip: context.l10n.topics_debugJump,
              ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildNavRow(List<int> pinnedIds, Map<int, Category>? categoryMap) {
    return SizedBox(
      height: _navRowHeight,
      child: FadingEdgeScrollView(
        child: _CategoryChipsRow(
          tabController: _tabController,
          pinnedIds: pinnedIds,
          categoryMap: categoryMap,
          onReselect: () => ref.read(scrollToTopProvider.notifier).trigger(),
          onManageCategories: _openCategoryDrawer,
          headerController: _headerController,
          selectedChipKey: _selectedChipKey,
        ),
      ),
    );
  }

  Widget _buildTagsRow(List<String> currentTags) {
    final colorScheme = Theme.of(context).colorScheme;
    final currentCategoryId = _currentCategoryId();
    return SizedBox(
      height: _tagsRowHeight,
      child: Align(
        alignment: Alignment.topLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              for (final tag in currentTags)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: RemovableTagBadge(
                    name: tag,
                    onDeleted: () {
                      final tags = ref.read(tabTagsProvider(currentCategoryId));
                      ref
                          .read(tabTagsProvider(currentCategoryId).notifier)
                          .state = tags
                          .where((t) => t != tag)
                          .toList();
                    },
                    size: const BadgeSize(
                      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      radius: 6,
                      iconSize: 12,
                      fontSize: 12,
                    ),
                  ),
                ),
              InkWell(
                onTap: _openTagSelection,
                customBorder: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(6),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: ShapeDecoration(
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(6),
                      side: BorderSide(
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.5,
                        ),
                      ),
                    ),
                  ),
                  child: Icon(
                    Symbols.add_rounded,
                    size: 14,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterMenu(
    bool isLoggedIn,
    TopicListFilter currentFilter,
    Widget titlePrefix,
  ) {
    final showDismiss =
        isLoggedIn &&
        (currentFilter == TopicListFilter.newTopics ||
            currentFilter == TopicListFilter.unread);
    return Consumer(
      builder: (context, ref, _) {
        final order = ref.watch(topicSortOrderProvider);
        final ascending = ref.watch(topicSortAscendingProvider);
        final tagCount = ref
            .watch(tabTagsProvider(_currentCategoryId()))
            .length;
        return TopicFilterMenuButton(
          currentFilter: currentFilter,
          isLoggedIn: isLoggedIn,
          titleStyle: true,
          titlePrefix: titlePrefix,
          onFilterChanged: (filter) {
            ref.read(topicFilterProvider.notifier).setFilter(filter);
          },
          currentOrder: order,
          ascending: ascending,
          onOrderChanged: (o) =>
              ref.read(topicSortOrderProvider.notifier).setOrder(o),
          onToggleAscending: () =>
              ref.read(topicSortAscendingProvider.notifier).toggle(),
          onSelectTags: _openTagSelection,
          selectedTagCount: tagCount,
          onDismissAll: showDismiss
              ? () => _showDismissConfirmDialog(currentFilter)
              : null,
        );
      },
    );
  }

  bool _shouldHandlePointerScroll(PointerScrollEvent event) {
    if (kIsWeb) return false;
    if (!Platform.isMacOS) return false;
    final dx = event.scrollDelta.dx.abs();
    final dy = event.scrollDelta.dy.abs();
    return dy > dx;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) {
      if (notification.metrics is PageMetrics) {
        if (notification is ScrollStartNotification) {
          _pageTransitioning = true;
          _drawerPullBridge.dragging = notification.dragDetails != null;
          _alignAttachedListsToAnchor();
        }
        if (notification is ScrollEndNotification) {
          _pageTransitioning = false;
          _drawerPullBridge.dragging = false;
          if (_drawerPullBridge.pulling) {
            _drawerPullBridge.pulling = false;
            CategoryDrawerHost.settle(
              notification.dragDetails?.velocity.pixelsPerSecond.dx ?? 0,
            );
          }
          _alignAttachedListsToAnchor();
        }
      }
      return false;
    }

    if (_pageTransitioning) {
      final userDriven =
          notification is UserScrollNotification ||
          (notification is ScrollStartNotification &&
              notification.dragDetails != null) ||
          (notification is ScrollUpdateNotification &&
              notification.dragDetails != null) ||
          (notification is ScrollEndNotification &&
              notification.dragDetails != null);
      if (!userDriven) return false;
    }

    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta;
      final metrics = notification.metrics;
      final beyondBottom =
          metrics.pixels > metrics.maxScrollExtent ||
          (delta != null && metrics.pixels - delta > metrics.maxScrollExtent);
      if (delta != null && delta != 0) {
        _headerController.handleScroll(
          delta,
          metrics.pixels,
          accumulateBar: !beyondBottom,
        );
      }
      _publishHomeScrollProgress(metrics.pixels);
    }

    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _pointerScrollIdleTimer?.cancel();
      _pointerScrolling = false;
      _headerController.noteGestureStart(notification.metrics.pixels);
    }

    if (notification is ScrollEndNotification) {
      if (_pointerScrolling) return false;
      _headerController.snapBarToNearest(
        velocity: -(notification.dragDetails?.velocity.pixelsPerSecond.dy ?? 0),
        listPixels: notification.metrics.pixels,
      );
    }

    return false;
  }

  void _onPointerScroll(PointerScrollEvent event) {
    _headerController.stopSnap();
    if (!_pointerScrolling) {
      final c = _listControllers[_currentCategoryId()];
      if (c != null && c.hasClients && c.positions.length == 1) {
        _headerController.noteGestureStart(c.position.pixels);
      }
    }
    _pointerScrolling = true;
    _pointerScrollIdleTimer?.cancel();
    final delay = event.kind == PointerDeviceKind.mouse
        ? const Duration(milliseconds: 450)
        : const Duration(milliseconds: 250);
    _pointerScrollIdleTimer = Timer(delay, () {
      _pointerScrolling = false;
      if (!mounted) return;
      _snapAfterPointerScroll();
    });
  }

  void _cancelSnap({bool cancelPointerScrollSession = false}) {
    if (cancelPointerScrollSession) {
      _pointerScrollIdleTimer?.cancel();
      _pointerScrolling = false;
    }
    _headerController.stopSnap();
  }

  void _alignAttachedListsToAnchor() {
    for (final entry in _listControllers.entries) {
      final c = entry.value;
      if (!c.hasClients) continue;
      final anchor = _headerController.collapsedAnchorFor(
        _collapsibleExtentFor(
          _visiblePinnedIds,
          ref.read(tabTagsProvider(entry.key)),
        ),
      );
      if (anchor <= 0) continue;
      final position = c.position;
      if (!position.hasPixels || !position.hasContentDimensions) continue;
      if (position.pixels < anchor) {
        position.jumpTo(anchor.clamp(0.0, position.maxScrollExtent));
      }
    }
  }

  void _snapAfterPointerScroll() {
    if (_headerController.isSnapping) return;

    final controller = _listControllers[_currentCategoryId()];
    final hasList =
        controller != null &&
        controller.hasClients &&
        controller.positions.length == 1;

    if (hasList) {
      final position = controller.position;
      final pixels = position.pixels;
      if (pixels > 0 && pixels < _capsuleRowHeight) {
        final fromDeep =
            _headerController.gestureStartPixels >= _capsuleRowHeight;
        double target;
        if (fromDeep) {
          target = pixels < _capsuleRowHeight / 4 ? 0.0 : _capsuleRowHeight;
        } else {
          target = pixels > _capsuleRowHeight * 3 / 4 ? _capsuleRowHeight : 0.0;
        }
        if (target > position.maxScrollExtent) target = 0.0;
        if (target != pixels) {
          position.animateTo(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
        return;
      }

      final barExtent = _headerController.barExtent;
      final barOffset = _headerController.barOffset;
      if (pixels >= _capsuleRowHeight &&
          barExtent > 0 &&
          barOffset > 0.5 &&
          barOffset < barExtent - 0.5) {
        final startBar = _headerController.gestureStartBarOffset;
        double targetBar;
        if (startBar >= barExtent - 0.5) {
          targetBar = barOffset <= barExtent * 0.25 ? 0.0 : barExtent;
        } else if (startBar <= 0.5) {
          targetBar = barOffset >= barExtent * 0.75 ? barExtent : 0.0;
        } else {
          targetBar = barOffset > barExtent / 2 ? barExtent : 0.0;
        }
        var listTarget = pixels + (targetBar - barOffset);
        if (targetBar > barOffset && listTarget > position.maxScrollExtent) {
          listTarget = pixels - barOffset;
        }
        listTarget = listTarget.clamp(
          _capsuleRowHeight,
          position.maxScrollExtent,
        );
        if (listTarget != pixels) {
          position.animateTo(
            listTarget,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
          return;
        }
      }
    }

    _headerController.snapBarToNearest(
      listPixels: hasList ? controller.position.pixels : null,
    );
  }

  void _publishHomeScrollProgress(double pixels) {
    final progress = pixels < 0 ? 0.0 : pixels;
    final current = ref.read(navScrollProgressProvider(NavEntryIds.home));
    final atZero = progress == 0 && current != 0;
    final crossed =
        (progress >= navScrollIconThreshold) !=
        (current >= navScrollIconThreshold);
    if (!atZero && !crossed) return;
    ref.read(navScrollProgressProvider(NavEntryIds.home).notifier).state =
        progress;
  }

  Widget _buildTabPage(int? categoryId, Map<int, Category> categoryMap) {
    final tags = ref.watch(tabTagsProvider(categoryId));
    return Padding(
      padding: const EdgeInsets.only(left: 12, right: 12),
      child: _TopicList(
        key: ValueKey(categoryId),
        categoryId: categoryId,
        categoryMap: categoryMap,
        scrollController: _listControllerFor(categoryId),
        topInset: _collapsibleExtentFor(_visiblePinnedIds, tags),
        headerController: _headerController,
        onLoginRequired: _goToLogin,
        parentActive: widget.isActive,
      ),
    );
  }
}

// ─── Collapsible Header ───

class _CollapsibleHeader extends StatelessWidget {
  const _CollapsibleHeader({
    super.key,
    required this.controller,
    required this.statusBarHeight,
    required this.toolbarChild,
    required this.collapsibleChild,
    required this.onSearchTap,
    required this.bellVisible,
    this.flightLabel,
  });

  final _HeaderCollapseController controller;
  final double statusBarHeight;
  final Widget toolbarChild;
  final Widget collapsibleChild;
  final VoidCallback onSearchTap;
  final bool bellVisible;
  final Widget? flightLabel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final p1 = controller.morphProgress;
        final pRow = controller.rowProgress;
        final pRest = controller.barProgress;

        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final expandedRect = Rect.fromLTWH(
              12,
              statusBarHeight + _toolbarRowHeight + 4,
              width - 24,
              40,
            );
            final debugW = kDebugMode ? 40.0 : 0.0;
            final bellW = bellVisible ? 40.0 : 0.0;
            final slotRight = width - 8 - debugW - bellW;
            final collapsedRect = Rect.fromLTWH(
              slotRight - 40,
              statusBarHeight + (_toolbarRowHeight - 40) / 2,
              40,
              40,
            );
            final t = Curves.easeInOutCubic.transform(p1);
            final capsuleRect = Rect.lerp(expandedRect, collapsedRect, t)!;

            return Stack(
              children: [
                Column(
                  children: [
                    PageBackdrop(
                      child: Column(
                        children: [
                          SizedBox(height: statusBarHeight),
                          toolbarChild,
                          SizedBox(height: _capsuleRowHeight * (1.0 - pRow)),
                          _CollapsibleBandBox(
                            key: const ValueKey('home-collapsible-band'),
                            factor: 1.0 - pRest,
                            child: IgnorePointer(
                              ignoring: pRest >= 1.0,
                              child: ExcludeFocus(
                                excluding: pRest >= 1.0,
                                child: ExcludeSemantics(
                                  excluding: pRest >= 1.0,
                                  child: collapsibleChild,
                                ),
                              ),
                            ),
                          ),
                          const OfflineIndicator(),
                        ],
                      ),
                    ),
                  ],
                ),
                Positioned.fromRect(
                  rect: capsuleRect,
                  child: Hero(
                    tag: kSearchCapsuleHeroTag,
                    transitionOnUserGestures: true,
                    flightShuttleBuilder: searchCapsuleFlightShuttle,
                    child: SearchCapsule(
                      onTap: onSearchTap,
                      hintOpacity: (1.0 - t * 1.6).clamp(0.0, 1.0),
                      iconSize: 20 + 4 * t,
                      iconLeftPadding: 16 - 8 * t,
                      backgroundOpacity: (1.0 - (t - 0.55) / 0.4).clamp(
                        0.0,
                        1.0,
                      ),
                    ),
                  ),
                ),
                if (flightLabel != null) Positioned.fill(child: flightLabel!),
              ],
            );
          },
        );
      },
    );
  }
}

/// chip→标题的飞行标签：折叠时选中分类名从 chip 文字位实测 rect 连续飞入标题前缀。
class _ChipFlightLabel extends StatelessWidget {
  const _ChipFlightLabel({
    required this.headerController,
    required this.tabController,
    required this.nameResolver,
    required this.chipKey,
    required this.anchorKey,
    required this.headerKey,
  });

  final _HeaderCollapseController headerController;
  final TabController tabController;
  final String? Function(int index) nameResolver;
  final GlobalKey chipKey;
  final GlobalKey anchorKey;
  final GlobalKey headerKey;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([
        headerController,
        tabController.animation ?? tabController,
      ]),
      builder: (context, _) {
        final p = headerController.chipFlightProgress;
        if (p <= 0.001 || p >= 0.98) return const SizedBox.shrink();

        final index =
            (tabController.animation?.value ?? tabController.index.toDouble())
                .round()
                .clamp(0, tabController.length - 1);
        final name = nameResolver(index);
        if (name == null) return const SizedBox.shrink();

        final headerBox =
            headerKey.currentContext?.findRenderObject() as RenderBox?;
        final chipBox =
            chipKey.currentContext?.findRenderObject() as RenderBox?;
        final anchorBox =
            anchorKey.currentContext?.findRenderObject() as RenderBox?;
        if (headerBox == null ||
            !headerBox.attached ||
            chipBox == null ||
            !chipBox.attached ||
            anchorBox == null ||
            !anchorBox.attached) {
          return const SizedBox.shrink();
        }
        final chipTopLeft = chipBox.localToGlobal(
          Offset.zero,
          ancestor: headerBox,
        );
        final anchorTopLeft = anchorBox.localToGlobal(
          Offset.zero,
          ancestor: headerBox,
        );

        final t = Curves.easeInOutCubic.transform(p);
        final appear = (p / 0.10).clamp(0.0, 1.0);
        final handoff = 1.0 - ((p - 0.86) / 0.12).clamp(0.0, 1.0);
        final opacity = appear * handoff;
        final fontSize = ui.lerpDouble(13.0, 17.0, t)!;
        final weight = FontWeight.lerp(FontWeight.w500, FontWeight.w700, t)!;
        final color = Color.lerp(
          colorScheme.onSecondaryContainer,
          colorScheme.onSurface,
          t,
        )!;
        final endTop = anchorTopLeft.dy - fontSize * 1.2 / 2;
        final pos = Offset(
          ui.lerpDouble(chipTopLeft.dx, anchorTopLeft.dx, t)!,
          ui.lerpDouble(chipTopLeft.dy, endTop, t)!,
        );

        return IgnorePointer(
          child: Stack(
            children: [
              Positioned(
                left: pos.dx,
                top: pos.dy,
                child: Opacity(
                  opacity: opacity,
                  child: Text(
                    name,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: fontSize,
                      height: 1.2,
                      fontWeight: weight,
                      color: color,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 可折叠内容段的稳定单层容器：全程保活内部横向滚动 State，完全展开/隐藏时零裁剪层。
class _CollapsibleBandBox extends SingleChildRenderObjectWidget {
  const _CollapsibleBandBox({
    super.key,
    required this.factor,
    required super.child,
  });

  final double factor;

  @override
  _RenderCollapsibleBandBox createRenderObject(BuildContext context) =>
      _RenderCollapsibleBandBox(factor: factor);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCollapsibleBandBox renderObject,
  ) {
    renderObject.factor = factor;
  }
}

class _RenderCollapsibleBandBox extends RenderProxyBox {
  _RenderCollapsibleBandBox({required double factor})
    : _factor = factor.clamp(0.0, 1.0);

  double _factor;
  final LayerHandle<ClipRectLayer> _clipRectLayer =
      LayerHandle<ClipRectLayer>();

  set factor(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (_factor == clamped) return;
    _factor = clamped;
    markNeedsLayout();
    markNeedsPaint();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    if (_factor >= 1.0) {
      size = constraints.constrain(child.size);
    } else if (_factor <= 0.0) {
      size = constraints.constrain(Size(child.size.width, 0.0));
    } else {
      size = constraints.constrain(
        Size(child.size.width, child.size.height * _factor),
      );
    }
  }

  double get _childOffsetY =>
      child == null ? 0.0 : size.height - child!.size.height;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_factor <= 0.0) return false;
    return super.hitTest(result, position: position);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null || _factor <= 0.0) return false;
    if (_factor >= 1.0) {
      return child.hitTest(result, position: position);
    }
    return result.addWithPaintOffset(
      offset: Offset(0, _childOffsetY),
      position: position,
      hitTest: (BoxHitTestResult result, Offset transformed) =>
          child.hitTest(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_factor < 1.0) {
      transform.multiply(Matrix4.translationValues(0.0, _childOffsetY, 0.0));
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null || _factor <= 0.0) {
      _clipRectLayer.layer = null;
      return;
    }
    if (_factor >= 1.0) {
      _clipRectLayer.layer = null;
      context.paintChild(child, offset);
      return;
    }
    final childOffset = Offset(0, _childOffsetY);
    _clipRectLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (PaintingContext context, Offset offset) {
        context.paintChild(child, offset + childOffset);
      },
      oldLayer: _clipRectLayer.layer,
    );
  }

  @override
  void dispose() {
    _clipRectLayer.layer = null;
    super.dispose();
  }
}

/// 列表顶部消隐纱：钉在头部下缘，内容被裁切时由 PageBackdrop → 透明平滑消散。
class _TopEdgeFade extends StatefulWidget {
  const _TopEdgeFade({
    required this.headerController,
    required this.scrollController,
    required this.topInset,
  });

  final _HeaderCollapseController headerController;
  final ScrollController scrollController;
  final double topInset;

  @override
  State<_TopEdgeFade> createState() => _TopEdgeFadeState();
}

typedef _TopEdgeFadeStateValue = ({double seam, double cut});

class _TopEdgeFadeState extends State<_TopEdgeFade> {
  static const _backdrop = PageBackdrop();

  late _TopEdgeFadeStateValue _fadeState;
  double? _cachedCut;
  ShaderCallback? _cachedShaderCallback;

  @override
  void initState() {
    super.initState();
    _fadeState = _computeFadeState();
    widget.headerController.addListener(_handleSourceChanged);
    widget.scrollController.addListener(_handleSourceChanged);
  }

  @override
  void didUpdateWidget(covariant _TopEdgeFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.headerController, widget.headerController)) {
      oldWidget.headerController.removeListener(_handleSourceChanged);
      widget.headerController.addListener(_handleSourceChanged);
    }
    if (!identical(oldWidget.scrollController, widget.scrollController)) {
      oldWidget.scrollController.removeListener(_handleSourceChanged);
      widget.scrollController.addListener(_handleSourceChanged);
    }
    _fadeState = _computeFadeState();
  }

  @override
  void dispose() {
    widget.headerController.removeListener(_handleSourceChanged);
    widget.scrollController.removeListener(_handleSourceChanged);
    super.dispose();
  }

  _TopEdgeFadeStateValue _computeFadeState() {
    final seam = widget.headerController.visibleExtentFor(widget.topInset);
    final collapsed = widget.topInset - seam;
    final pixels =
        widget.scrollController.hasClients &&
            widget.scrollController.positions.length == 1
        ? widget.scrollController.position.pixels
        : 0.0;
    final rawCut = ((pixels - collapsed) / 8.0).clamp(0.0, 1.0);
    if (rawCut <= 0.004) {
      return (seam: 0.0, cut: 0.0);
    }
    return (seam: seam, cut: rawCut);
  }

  void _handleSourceChanged() {
    final next = _computeFadeState();
    if (next == _fadeState) return;
    setState(() => _fadeState = next);
  }

  ShaderCallback _shaderCallbackFor(double cut) {
    if (_cachedCut == cut && _cachedShaderCallback != null) {
      return _cachedShaderCallback!;
    }
    _cachedCut = cut;
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.white.withValues(alpha: cut),
        Colors.white.withValues(alpha: 0.85 * cut),
        Colors.white.withValues(alpha: 0.5 * cut),
        Colors.white.withValues(alpha: 0.15 * cut),
        Colors.white.withValues(alpha: 0.0),
      ],
      stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
    );
    return _cachedShaderCallback = gradient.createShader;
  }

  @override
  Widget build(BuildContext context) {
    final (:seam, :cut) = _fadeState;
    if (cut <= 0.0) return const SizedBox.shrink();
    return Positioned(
      top: seam,
      left: 0,
      right: 0,
      height: 24,
      child: IgnorePointer(
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: _shaderCallbackFor(cut),
          child: _backdrop,
        ),
      ),
    );
  }
}

/// 折叠态标题前缀：chips 收起后将当前分类名迁入标题（「分类 · 最新 ▾」）。
class _TitleTabPrefix extends StatelessWidget {
  const _TitleTabPrefix({
    required this.headerController,
    required this.tabController,
    required this.nameResolver,
    required this.anchorKey,
  });

  final _HeaderCollapseController headerController;
  final TabController tabController;
  final String? Function(int index) nameResolver;
  final GlobalKey anchorKey;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final anchor = SizedBox(key: anchorKey, width: 0, height: 0);
    return ListenableBuilder(
      listenable: Listenable.merge([
        headerController,
        tabController.animation ?? tabController,
      ]),
      builder: (context, _) {
        final pRaw = headerController.barProgress;
        final p = Curves.easeInOutCubic.transform(pRaw);
        if (p <= 0.001) {
          return Row(mainAxisSize: MainAxisSize.min, children: [anchor]);
        }

        final index =
            (tabController.animation?.value ?? tabController.index.toDouble())
                .round()
                .clamp(0, tabController.length - 1);
        final name = nameResolver(index);

        final nameOpacity = ((pRaw - 0.86) / 0.12).clamp(0.0, 1.0);
        final label = name == null
            ? const SizedBox.shrink(key: ValueKey('none'))
            : Row(
                key: ValueKey(name),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: nameOpacity >= 1.0
                              ? colorScheme.onSurface
                              : colorScheme.onSurface.withValues(
                                  alpha: colorScheme.onSurface.a * nameOpacity,
                                ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Text(
                      '·',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w400,
                        color: colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.55,
                        ),
                      ),
                    ),
                  ),
                ],
              );

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            anchor,
            Transform.translate(
              offset: Offset(0, (1.0 - p) * 12),
              child: ClipRect(
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: p,
                  child: Opacity(
                    opacity: p,
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.centerLeft,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              alignment: Alignment.centerLeft,
                              children: [...previousChildren, ?currentChild],
                            ),
                        child: label,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 工具栏搜索落位 spacer：展开态零宽，折叠时随 morph 同曲线张开到 44px。
class _SearchSlotSpacer extends StatelessWidget {
  const _SearchSlotSpacer({required this.controller});

  final _HeaderCollapseController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final t = Curves.easeInOutCubic.transform(controller.morphProgress);
        return SizedBox(width: 44 * t);
      },
    );
  }
}

/// YouTube 式圆角药丸分类 chips 导航行：全部 + 已 pin 分类 + ＋（抽屉入口）。
class _CategoryChipsRow extends StatelessWidget {
  const _CategoryChipsRow({
    required this.tabController,
    required this.pinnedIds,
    required this.categoryMap,
    required this.onReselect,
    required this.onManageCategories,
    required this.headerController,
    required this.selectedChipKey,
  });

  final TabController tabController;
  final List<int> pinnedIds;
  final Map<int, Category>? categoryMap;
  final VoidCallback onReselect;
  final VoidCallback onManageCategories;
  final _HeaderCollapseController headerController;
  final GlobalKey selectedChipKey;

  @override
  Widget build(BuildContext context) {
    final labels = <String>[
      S.current.common_all,
      for (final id in pinnedIds) categoryMap?[id]?.name ?? '...',
    ];

    return AnimatedBuilder(
      animation: Listenable.merge([
        tabController.animation ?? tabController,
        headerController,
      ]),
      builder: (context, _) {
        final selected = (tabController.animation?.value ?? 0).round().clamp(
          0,
          labels.length - 1,
        );
        final flying =
            selected > 0 && headerController.chipFlightProgress > 0.001;
        return ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _CategoryChip(
                  label: labels[i],
                  selected: i == selected,
                  labelKey: i == selected ? selectedChipKey : null,
                  labelOpacity: i == selected && flying
                      ? (1.0 - headerController.chipFlightProgress / 0.4).clamp(
                          0.0,
                          1.0,
                        )
                      : 1.0,
                  onTap: () {
                    if (i == tabController.index) {
                      onReselect();
                    } else {
                      tabController.animateTo(i);
                    }
                  },
                ),
              ),
            _CategoryChip(
              label: '＋',
              selected: false,
              isAction: true,
              tooltip: S.current.topics_browseCategories,
              onTap: onManageCategories,
            ),
          ],
        );
      },
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.isAction = false,
    this.tooltip,
    this.labelKey,
    this.labelOpacity = 1.0,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool isAction;
  final String? tooltip;
  final Key? labelKey;
  final double labelOpacity;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final Color bg;
    final Color fg;
    if (selected) {
      bg = colorScheme.secondaryContainer;
      fg = colorScheme.onSecondaryContainer;
    } else if (isAction) {
      bg = colorScheme.surfaceContainerHighest.withValues(alpha: 0.35);
      fg = colorScheme.onSurfaceVariant.withValues(alpha: 0.8);
    } else {
      bg = colorScheme.surfaceContainerHigh;
      fg = colorScheme.onSurface.withValues(alpha: 0.85);
    }
    final chip = Material(
      color: bg,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(context.shapes.radius(9999)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Text(
            label,
            key: labelKey,
            style: TextStyle(
              fontSize: 13,
              height: 1.0,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: labelOpacity >= 1.0
                  ? fg
                  : fg.withValues(alpha: fg.a * labelOpacity),
            ),
          ),
        ),
      ),
    );
    final sized = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: chip,
    );
    return tooltip == null ? sized : Tooltip(message: tooltip!, child: sized);
  }
}

// ─── TopicList ───

class _TopicList extends ConsumerStatefulWidget {
  final VoidCallback onLoginRequired;
  final int? categoryId;
  final Map<int, Category> categoryMap;
  final ScrollController scrollController;
  final double topInset;
  final _HeaderCollapseController headerController;
  final bool parentActive;

  const _TopicList({
    super.key,
    required this.onLoginRequired,
    required this.scrollController,
    required this.topInset,
    required this.headerController,
    required this.categoryMap,
    required this.parentActive,
    this.categoryId,
  });

  @override
  ConsumerState<_TopicList> createState() => _TopicListState();
}

class _TopicListState extends ConsumerState<_TopicList>
    with AutomaticKeepAliveClientMixin {
  final _refreshIndicatorKey = GlobalKey<M3eRefreshIndicatorState>();
  late final ShortcutScopeBinding _listShortcutBinding = ShortcutScopeBinding(
    ref: ref,
    scope: ShortcutScope.master,
  );

  AsyncValue<List<Topic>>? _cachedTopicsAsync;
  List<Topic>? _lastSplitTopics;
  List<String> _lastSplitKeywords = const [];
  List<String> _lastSplitBlocked = const [];
  List<Topic> _cachedVisibleTopics = const [];
  List<Topic> _cachedPinnedTopics = const [];
  List<Topic> _cachedRegularTopics = const [];
  int _cachedHiddenCount = 0;
  int _cachedHiddenByBlocked = 0;
  bool _pinnedExpanded = false;
  bool _markingPinnedRead = false;

  bool? _lastShortcutTabActive;
  AsyncValue<List<Topic>>? _lastShortcutTopicsAsync;
  int _keyboardFocusIndex = -1;
  DateTime _lastKeyNavTime = DateTime(0);

  ScrollController get _scrollController => widget.scrollController;

  @override
  bool get wantKeepAlive => true;

  BorderRadius get _topBorderRadius => BorderRadius.only(
    topLeft: context.shapes.radius(12),
    topRight: context.shapes.radius(12),
  );

  @override
  void initState() {
    super.initState();
    if (PlatformUtils.isDesktop) {
      masterRefreshNotifier.addListener(_onDesktopRefreshSignal);
    }
  }

  @override
  void dispose() {
    if (PlatformUtils.isDesktop) {
      masterRefreshNotifier.removeListener(_onDesktopRefreshSignal);
      _listShortcutBinding.disposeDeferred();
    }
    super.dispose();
  }

  void _onDesktopRefreshSignal() {
    if (!mounted || !widget.parentActive) return;
    if (ref.read(currentTabCategoryIdProvider) != widget.categoryId) return;
    _refreshIndicatorKey.currentState?.show();
  }

  void scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _moveKeyboardFocus(int delta, AsyncValue<List<Topic>> topicsAsync) {
    final now = DateTime.now();
    if (now.difference(_lastKeyNavTime).inMilliseconds < 150) return;
    _lastKeyNavTime = now;

    final topics = topicsAsync.asData?.value;
    if (topics == null || topics.isEmpty) return;

    final anchorIndex = _resolveKeyboardAnchorIndex(topics);
    final newIndex = (anchorIndex + delta).clamp(0, topics.length - 1);
    if (newIndex == _keyboardFocusIndex) return;

    setState(() => _keyboardFocusIndex = newIndex);

    final topic = topics[newIndex];
    _openTopic(topic);

    if (_scrollController.hasClients) {
      final estimatedPosition = newIndex * 84.0;
      final viewport = _scrollController.position.viewportDimension;
      final current = _scrollController.position.pixels;

      if (estimatedPosition < current ||
          estimatedPosition > current + viewport - 84) {
        _scrollController.animateTo(
          estimatedPosition.clamp(
            0.0,
            _scrollController.position.maxScrollExtent,
          ),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    }
  }

  void _openFocusedTopic(AsyncValue<List<Topic>> topicsAsync) {
    final topics = topicsAsync.asData?.value;
    if (topics == null || topics.isEmpty) return;
    final focusIndex = _resolveKeyboardAnchorIndex(topics);
    if (focusIndex < 0 || focusIndex >= topics.length) return;

    final topic = topics[focusIndex];
    _openInNewPage(topic);
  }

  int _resolveKeyboardAnchorIndex(List<Topic> topics) {
    final selectedTopicId = ref.read(selectedTopicProvider).topicId;
    final selectedIndex = selectedTopicId == null
        ? -1
        : topics.indexWhere((topic) => topic.id == selectedTopicId);

    if (_keyboardFocusIndex >= 0 && _keyboardFocusIndex < topics.length) {
      if (selectedIndex != -1 &&
          topics[_keyboardFocusIndex].id != selectedTopicId) {
        return selectedIndex;
      }
      return _keyboardFocusIndex;
    }

    if (selectedIndex != -1) {
      return selectedIndex;
    }

    return -1;
  }

  void _syncKeyboardFocusToIndex(int index) {
    if (_keyboardFocusIndex == index) return;
    setState(() => _keyboardFocusIndex = index);
  }

  void _openInNewPage(Topic topic) {
    Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: topic.id,
          initialTitle: topic.title,
          scrollToPostNumber: topic.lastReadPostNumber,
        ),
      ),
    );
  }

  void _openTopic(Topic topic) {
    final canShowDetailPane = MasterDetailLayout.canShowBothPanesFor(context);

    if (canShowDetailPane) {
      ref
          .read(selectedTopicProvider.notifier)
          .select(
            topicId: topic.id,
            initialTitle: topic.title,
            scrollToPostNumber: topic.lastReadPostNumber,
          );
      return;
    }

    Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: topic.id,
          initialTitle: topic.title,
          scrollToPostNumber: topic.lastReadPostNumber,
          autoSwitchToMasterDetail: true,
        ),
      ),
    );
  }

  Future<void> _markPinnedRead(List<Topic> pinnedTopics) async {
    if (_markingPinnedRead) return;
    setState(() => _markingPinnedRead = true);
    try {
      final notifier = ref.read(topicListProvider(widget.categoryId).notifier);
      for (final topic in pinnedTopics) {
        if (topic.unseen || topic.unread > 0) {
          final highest = topic.highestPostNumber > 0
              ? topic.highestPostNumber
              : topic.postsCount;
          notifier.updateSeen(topic.id, highest > 0 ? highest : 1);
        }
      }
    } finally {
      if (mounted) setState(() => _markingPinnedRead = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final providerKey = widget.categoryId;
    final double? statsAvailableWidth = Responsive.isMobile(context)
        ? MediaQuery.sizeOf(context).width - 88
        : null;
    final isCurrentTab =
        ref.watch(currentTabCategoryIdProvider) == widget.categoryId;

    final AsyncValue<List<Topic>> topicsAsync;
    if (isCurrentTab) {
      topicsAsync = ref.watch(topicListProvider(providerKey));
      _cachedTopicsAsync = topicsAsync;

      ref.listen(fabRefreshSignalProvider, (_, _) {
        _refreshIndicatorKey.currentState?.show();
      });
      ref.listen(scrollToTopProvider, (_, _) {
        scrollToTop();
      });
      ref.listen(tabTagsProvider(widget.categoryId), (prev, next) {
        if (!listEquals(prev, next)) {
          ref.read(topicListProvider(widget.categoryId).notifier).refresh();
        }
      });
    } else {
      final isStale = ref.watch(staleTabsProvider).contains(widget.categoryId);
      topicsAsync = isStale
          ? const AsyncValue.loading()
          : (_cachedTopicsAsync ?? const AsyncValue.loading());
    }

    final selectedTopicId = ref.watch(
      selectedTopicProvider.select((s) => s.topicId),
    );
    final displayConfig = ref.watch(
      themeProvider.select((s) => s.topicCardConfig),
    );
    final enableLongPress = ref.watch(
      preferencesProvider.select((p) => p.longPressPreview),
    );
    final filterKeywords = ref.watch(
      preferencesProvider.select((p) => p.topicFilterKeywords),
    );
    final blockedUsernames = ref.watch(
      preferencesProvider.select((p) => p.blockedUsernames),
    );
    final showFilterHint = ref.watch(
      preferencesProvider.select((p) => p.showFilterHint),
    );
    final showReadLater =
        widget.categoryId == null &&
        ref.watch(preferencesProvider.select((p) => p.readLaterInFeed)) &&
        ref.watch(readLaterProvider.select((items) => items.isNotEmpty));
    final isLoggedIn = ref.watch(
      currentUserProvider.select((v) => v.value != null),
    );

    final visibleTopicsAsync = topicsAsync.whenData((topics) {
      if (!identical(_lastSplitTopics, topics) ||
          !listEquals(_lastSplitKeywords, filterKeywords) ||
          !listEquals(_lastSplitBlocked, blockedUsernames)) {
        _lastSplitTopics = topics;
        _lastSplitKeywords = filterKeywords;
        _lastSplitBlocked = blockedUsernames;

        final normalizedBlocked = BlockedUserFilter.normalizedUsernames(
          blockedUsernames,
        );
        var hiddenCount = 0;
        var hiddenByBlocked = 0;
        final visible = <Topic>[];
        final pinned = <Topic>[];
        final regular = <Topic>[];

        for (final t in topics) {
          if (BlockedUserFilter.isBlockedTopic(t, normalizedBlocked)) {
            hiddenCount++;
            hiddenByBlocked++;
            continue;
          }
          if (BlockedUserFilter.matchesFilterKeywords(t, filterKeywords)) {
            hiddenCount++;
            continue;
          }
          visible.add(t);
          if (t.pinned) {
            pinned.add(t);
          } else {
            regular.add(t);
          }
        }

        _cachedVisibleTopics = visible;
        _cachedPinnedTopics = pinned;
        _cachedRegularTopics = regular;
        _cachedHiddenCount = hiddenCount;
        _cachedHiddenByBlocked = hiddenByBlocked;
      }
      return _cachedVisibleTopics;
    });

    if (PlatformUtils.isDesktop &&
        (_lastShortcutTabActive != (isCurrentTab && widget.parentActive) ||
            !identical(_lastShortcutTopicsAsync, visibleTopicsAsync))) {
      _lastShortcutTabActive = isCurrentTab && widget.parentActive;
      _lastShortcutTopicsAsync = visibleTopicsAsync;
      if (isCurrentTab && widget.parentActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _listShortcutBinding.register(context, {
            ShortcutAction.nextItem: () =>
                _moveKeyboardFocus(1, visibleTopicsAsync),
            ShortcutAction.previousItem: () =>
                _moveKeyboardFocus(-1, visibleTopicsAsync),
            ShortcutAction.openItem: () =>
                _openFocusedTopic(visibleTopicsAsync),
          });
        });
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _listShortcutBinding.clear();
        });
      }
    }

    final bottomClearance =
        12.0 +
        math.max(
          MediaQuery.paddingOf(context).bottom,
          BottomNavClearance.bottomInsetOf(context),
        );

    return visibleTopicsAsync.when(
      data: (topics) {
        final hasFilterHint = showFilterHint && _cachedHiddenCount > 0;
        if (topics.isEmpty) {
          return M3eRefreshIndicator(
            key: _refreshIndicatorKey,
            edgeOffset: widget.topInset,
            onRefresh: () async {
              try {
                // ignore: unused_result
                await ref.refresh(topicListProvider(providerKey).future);
              } catch (_) {}
            },
            child: ClipRSuperellipse(
              borderRadius: _topBorderRadius,
              child: Stack(
                children: [
                  ListView(
                    controller: _scrollController,
                    physics: _TopSnapScrollPhysics(
                      controller: widget.headerController,
                      parent: const AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.only(
                      top: widget.topInset + 8,
                      bottom: bottomClearance,
                    ),
                    children: [
                      if (hasFilterHint)
                        KeywordFilterHintBar(
                          hiddenCount: _cachedHiddenCount,
                          hiddenByBlocked: _cachedHiddenByBlocked,
                        ),
                      if (showReadLater) const ReadLaterFeedEntry(),
                      const SizedBox(height: 64),
                      AppEmptyState(
                        icon: const Icon(Symbols.article_rounded),
                        title: context.l10n.topics_noTopics,
                      ),
                    ],
                  ),
                  _TopEdgeFade(
                    headerController: widget.headerController,
                    scrollController: _scrollController,
                    topInset: widget.topInset,
                  ),
                ],
              ),
            ),
          );
        }

        final pinnedTopics = _cachedPinnedTopics;
        final regularTopics = _cachedRegularTopics;
        final hasPinned = pinnedTopics.isNotEmpty;
        final visiblePinnedCount = hasPinned && _pinnedExpanded
            ? pinnedTopics.length
            : 0;
        // 0 = top inset, [filterHint], [readLater], [pinned header], [pinned items...], regular items..., footer, bottom inset
        final filterHintIndex = hasFilterHint ? 1 : -1;
        final readLaterIndex = showReadLater ? (hasFilterHint ? 2 : 1) : -1;
        final pinnedHeaderIndex = hasPinned
            ? 1 + (hasFilterHint ? 1 : 0) + (showReadLater ? 1 : 0)
            : -1;
        final pinnedStartIndex = hasPinned ? pinnedHeaderIndex + 1 : -1;
        final regularStartIndex =
            1 +
            (hasFilterHint ? 1 : 0) +
            (showReadLater ? 1 : 0) +
            (hasPinned ? 1 : 0) +
            visiblePinnedCount;
        final footerIndex = regularStartIndex + regularTopics.length;
        final totalCount = footerIndex + 2;

        return M3eRefreshIndicator(
          key: _refreshIndicatorKey,
          edgeOffset: widget.topInset,
          onRefresh: () async {
            try {
              // ignore: unused_result
              await ref.refresh(topicListProvider(providerKey).future);
            } catch (_) {}
          },
          child: ClipRSuperellipse(
            borderRadius: _topBorderRadius,
            child: Stack(
              children: [
                NotificationListener<ScrollUpdateNotification>(
                  onNotification: (notification) {
                    if (notification.depth == 0 &&
                        notification.metrics.pixels >=
                            notification.metrics.maxScrollExtent - 200) {
                      ref
                          .read(topicListProvider(providerKey).notifier)
                          .loadMore();
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _scrollController,
                    physics: _TopSnapScrollPhysics(
                      controller: widget.headerController,
                      parent: const AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.zero,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(500),
                    addAutomaticKeepAlives: false,
                    itemCount: totalCount,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return SizedBox(height: widget.topInset + 8);
                      }

                      if (hasFilterHint && index == filterHintIndex) {
                        return KeywordFilterHintBar(
                          hiddenCount: _cachedHiddenCount,
                          hiddenByBlocked: _cachedHiddenByBlocked,
                        );
                      }

                      if (showReadLater && index == readLaterIndex) {
                        return const ReadLaterFeedEntry();
                      }

                      if (hasPinned && index == pinnedHeaderIndex) {
                        final pinnedUnread = pinnedTopics.fold<int>(
                          0,
                          (sum, t) =>
                              sum +
                              (t.unread > 0 ? t.unread : (t.unseen ? 1 : 0)),
                        );
                        return PinnedTopicsHeader(
                          count: pinnedTopics.length,
                          unreadCount: pinnedUnread,
                          expanded: _pinnedExpanded,
                          markingRead: _markingPinnedRead,
                          onToggle: () => setState(
                            () => _pinnedExpanded = !_pinnedExpanded,
                          ),
                          onMarkRead: isLoggedIn && pinnedUnread > 0
                              ? () => _markPinnedRead(pinnedTopics)
                              : null,
                        );
                      }

                      if (visiblePinnedCount > 0 &&
                          index >= pinnedStartIndex &&
                          index < regularStartIndex) {
                        final pinnedIdx = index - pinnedStartIndex;
                        final pinned = pinnedTopics[pinnedIdx];
                        return buildTopicItem(
                          context: context,
                          topic: pinned,
                          group: (
                            index: pinnedIdx + 1,
                            count: pinnedTopics.length + 1,
                          ),
                          isSelected: pinned.id == selectedTopicId,
                          onTap: () => _openTopic(pinned),
                          onMiddleClick: () => _openInNewPage(pinned),
                          enableLongPress: enableLongPress,
                          displayConfig: displayConfig,
                          categoryMap: widget.categoryMap,
                          statsAvailableWidth: statsAvailableWidth,
                        );
                      }

                      if (index == footerIndex) {
                        final notifier = ref.watch(
                          topicListProvider(providerKey).notifier,
                        );
                        return Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Center(
                            child: notifier.isLoadMoreFailed
                                ? GestureDetector(
                                    onTap: () => notifier.retryLoadMore(),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Symbols.refresh_rounded,
                                          size: 16,
                                          color: context.emphasis.accent,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          context
                                              .l10n
                                              .common_loadFailedTapRetry,
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: context.emphasis.accent,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : notifier.hasMore
                                ? const LoadingSpinner.standard()
                                : Text(
                                    context.l10n.common_noMore,
                                    style: TextStyle(
                                      color: context.appColors.grey,
                                    ),
                                  ),
                          ),
                        );
                      }

                      if (index == footerIndex + 1) {
                        return SizedBox(height: bottomClearance);
                      }

                      final regularIdx = index - regularStartIndex;
                      final topic = regularTopics[regularIdx];

                      return buildTopicItem(
                        context: context,
                        topic: topic,
                        style: TopicItemStyle.standard,
                        isSelected: topic.id == selectedTopicId,
                        onTap: () {
                          _syncKeyboardFocusToIndex(regularIdx);
                          _openTopic(topic);
                        },
                        onMiddleClick: () => _openInNewPage(topic),
                        enableLongPress: enableLongPress,
                        displayConfig: displayConfig,
                        categoryMap: widget.categoryMap,
                        statsAvailableWidth: statsAvailableWidth,
                      );
                    },
                  ),
                ),
                _TopEdgeFade(
                  headerController: widget.headerController,
                  scrollController: _scrollController,
                  topInset: widget.topInset,
                ),
              ],
            ),
          ),
        );
      },
      loading: () => ClipRSuperellipse(
        borderRadius: _topBorderRadius,
        child: ListenableBuilder(
          listenable: widget.headerController,
          builder: (context, _) => TopicListSkeleton(
            padding: EdgeInsets.only(
              top:
                  widget.headerController.visibleExtentFor(widget.topInset) + 8,
              bottom: bottomClearance,
            ),
          ),
        ),
      ),
      error: (error, stack) => ClipRSuperellipse(
        borderRadius: _topBorderRadius,
        child: ListenableBuilder(
          listenable: widget.headerController,
          builder: (context, _) => Padding(
            padding: EdgeInsets.only(
              top: widget.headerController.visibleExtentFor(widget.topInset),
            ),
            child: ErrorView(
              error: error,
              stackTrace: stack,
              onRetry: () => ref.refresh(topicListProvider(providerKey)),
            ),
          ),
        ),
      ),
    );
  }
}
