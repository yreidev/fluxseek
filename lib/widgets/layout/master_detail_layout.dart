import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../utils/layout_lock.dart';
import '../../utils/responsive.dart';
import 'draggable_divider.dart';
import 'pane_filmstrip.dart';
import 'pane_projection_back_scope.dart';

export 'pane_filmstrip.dart'
    show EmbeddedStackScope, PaneEntry, PaneStackController;
export 'pane_projection_back_scope.dart' show PaneProjectionBackScope;

/// Master-Detail 双栏布局。
///
/// 升级特性：
/// - 保留旧版 `master` + `detail` 构造签名，零破坏升级；
/// - 新增 [paneController] 支持多层胶片带压栈（[PaneFilmstrip]）与窄屏同树投影，
///   在宽窄切换时复用同一个详情 subtree，绝不丢失滚动位置或视频播放状态；
/// - 自动接通 [PaneProjectionBackScope] 两段式返回/ESC。
class MasterDetailLayout extends StatefulWidget {
  static const double defaultMasterWidth = 380;
  static const double defaultMinDetailWidth = 400;
  static const double minMasterWidth = 280;
  static const double maxMasterWidth = 520;

  const MasterDetailLayout({
    super.key,
    required this.master,
    this.detail,
    this.emptyDetail,
    this.masterFloatingActionButton,
    this.masterWidth = defaultMasterWidth,
    this.minDetailWidth = defaultMinDetailWidth,
    this.showDivider = true,
    this.paneController,
    this.projectStackOnNarrow = true,
  });

  /// 主列表（左侧）
  final Widget master;

  /// 单层详情内容（旧版 API；若提供 [paneController]，优先渲染胶片带栈）
  final Widget? detail;

  /// 无详情时的占位组件
  final Widget? emptyDetail;

  /// 主列表区域的 FAB
  final Widget? masterFloatingActionButton;

  /// 主列表初始宽度
  final double masterWidth;

  /// 详情区最小宽度
  final double minDetailWidth;

  /// 是否显示分隔线
  final bool showDivider;

  /// 可选的多层面板栈控制器（启用胶片带与窄屏同树投影）。
  final PaneStackController? paneController;

  /// 窄屏模式下是否将活跃 [paneController] 同树投影到主列表上方。
  final bool projectStackOnNarrow;

  /// 是否显示双栏布局
  static bool canShowBothPanesFor(
    BuildContext context, {
    double masterWidth = defaultMasterWidth,
    double minDetailWidth = defaultMinDetailWidth,
  }) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final computed =
        screenWidth >= masterWidth + minDetailWidth &&
        !Responsive.isMobile(context);
    return LayoutLock.resolveCanShowBoth(computed: computed);
  }

  /// 是否显示双栏布局
  bool canShowBothPanes(BuildContext context) {
    return canShowBothPanesFor(
      context,
      masterWidth: masterWidth,
      minDetailWidth: minDetailWidth,
    );
  }

  @override
  State<MasterDetailLayout> createState() => _MasterDetailLayoutState();
}

class _MasterDetailLayoutState extends State<MasterDetailLayout> {
  late double _currentMasterWidth;
  double? _dragStartWidth;
  final GlobalKey _masterHostKey = GlobalKey(
    debugLabel: 'master-detail-master-host',
  );
  final GlobalKey _projectedPaneHostKey = GlobalKey(
    debugLabel: 'master-detail-pane-host',
  );

  @override
  void initState() {
    super.initState();
    _currentMasterWidth = widget.masterWidth;
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final controller = widget.paneController;

    if (controller == null) {
      return _buildLegacyLayout(context, bottomPadding);
    }

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final totalWidth = constraints.maxWidth;
            final showBothPanes = widget.canShowBothPanes(context);
            final hasPaneStack = controller.isNotEmpty;
            final narrowProjected =
                !showBothPanes && widget.projectStackOnNarrow && hasPaneStack;

            final maxAllowed =
                totalWidth - MasterDetailLayout.defaultMinDetailWidth;
            final clampedWidth = _currentMasterWidth.clamp(
              MasterDetailLayout.minMasterWidth,
              maxAllowed.clamp(
                MasterDetailLayout.minMasterWidth,
                MasterDetailLayout.maxMasterWidth,
              ),
            );
            final mWidth = showBothPanes ? clampedWidth : totalWidth;

            final paneHost = KeyedSubtree(
              key: _projectedPaneHostKey,
              child: hasPaneStack
                  ? PaneFilmstrip(
                      entries: controller.entries,
                      onPop: controller.pop,
                      onPush: controller.push,
                    )
                  : (widget.emptyDetail ?? _buildEmptyState(context)),
            );

            final masterBox = SizedBox(
              key: _masterHostKey,
              width: mWidth,
              child: Stack(
                children: [
                  widget.master,
                  if (widget.masterFloatingActionButton != null)
                    Positioned(
                      right: 16,
                      bottom: 16 + bottomPadding,
                      child: widget.masterFloatingActionButton!,
                    ),
                ],
              ),
            );

            final content = showBothPanes
                ? Stack(
                    children: [
                      Row(
                        children: [
                          masterBox,
                          if (widget.showDivider)
                            const VerticalDivider(width: 1, thickness: 1),
                          Expanded(child: paneHost),
                        ],
                      ),
                      if (widget.showDivider)
                        Positioned(
                          left: mWidth - 8,
                          top: 0,
                          bottom: 0,
                          width: 16,
                          child: DraggableDivider(
                            onResizeStart: () =>
                                _dragStartWidth = _currentMasterWidth,
                            onResizeUpdate: (globalX, startX) {
                              setState(() {
                                final desired =
                                    _dragStartWidth! + (globalX - startX);
                                final maxW =
                                    (totalWidth -
                                            MasterDetailLayout
                                                .defaultMinDetailWidth)
                                        .clamp(
                                          MasterDetailLayout.minMasterWidth,
                                          MasterDetailLayout.maxMasterWidth,
                                        );
                                _currentMasterWidth = desired.clamp(
                                  MasterDetailLayout.minMasterWidth,
                                  maxW,
                                );
                              });
                            },
                          ),
                        ),
                    ],
                  )
                : Stack(
                    children: [
                      Offstage(offstage: narrowProjected, child: masterBox),
                      if (narrowProjected) Positioned.fill(child: paneHost),
                    ],
                  );

            return PaneProjectionBackScope(
              controller: controller,
              isNarrowProjectionActive: narrowProjected,
              child: content,
            );
          },
        );
      },
    );
  }

  Widget _buildLegacyLayout(BuildContext context, double bottomPadding) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final showBothPanes = widget.canShowBothPanes(context);

        final maxAllowed =
            totalWidth - MasterDetailLayout.defaultMinDetailWidth;
        final clampedWidth = _currentMasterWidth.clamp(
          MasterDetailLayout.minMasterWidth,
          maxAllowed.clamp(
            MasterDetailLayout.minMasterWidth,
            MasterDetailLayout.maxMasterWidth,
          ),
        );
        final mWidth = showBothPanes ? clampedWidth : totalWidth;

        final row = Row(
          children: [
            SizedBox(
              key: const ValueKey('master-pane'),
              width: mWidth,
              child: Stack(
                children: [
                  widget.master,
                  if (widget.masterFloatingActionButton != null)
                    Positioned(
                      right: 16,
                      bottom: 16 + bottomPadding,
                      child: widget.masterFloatingActionButton!,
                    ),
                ],
              ),
            ),
            if (showBothPanes) ...[
              if (widget.showDivider)
                const VerticalDivider(width: 1, thickness: 1),
              Expanded(
                child:
                    widget.detail ??
                    widget.emptyDetail ??
                    _buildEmptyState(context),
              ),
            ],
          ],
        );

        if (!showBothPanes || !widget.showDivider) return row;

        return Stack(
          children: [
            row,
            Positioned(
              left: mWidth - 8,
              top: 0,
              bottom: 0,
              width: 16,
              child: DraggableDivider(
                onResizeStart: () => _dragStartWidth = _currentMasterWidth,
                onResizeUpdate: (globalX, startX) {
                  setState(() {
                    final desired = _dragStartWidth! + (globalX - startX);
                    final maxW =
                        (totalWidth - MasterDetailLayout.defaultMinDetailWidth)
                            .clamp(
                              MasterDetailLayout.minMasterWidth,
                              MasterDetailLayout.maxMasterWidth,
                            );
                    _currentMasterWidth = desired.clamp(
                      MasterDetailLayout.minMasterWidth,
                      maxW,
                    );
                  });
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Symbols.article_rounded,
            size: 64,
            color: theme.colorScheme.outlineVariant,
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.layout_selectTopicHint,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 用于在 Master-Detail 模式下管理选中状态（兼容旧 API）。
class MasterDetailController extends ChangeNotifier {
  int? _selectedId;

  int? get selectedId => _selectedId;

  bool get hasSelection => _selectedId != null;

  void select(int id) {
    if (_selectedId != id) {
      _selectedId = id;
      notifyListeners();
    }
  }

  void clear() {
    if (_selectedId != null) {
      _selectedId = null;
      notifyListeners();
    }
  }
}
