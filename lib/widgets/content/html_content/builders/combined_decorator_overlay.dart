import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart'
    show HtmlWidget;
import 'package:material_ui/material_ui.dart';
import '../../../../utils/blur_config.dart';
import 'scan_boundary.dart';
import 'inline_decorator_common.dart';
import 'inline_code_painter.dart';
import 'inline_spoiler_painter.dart';

// 导出公共 API
export 'inline_decorator_common.dart';

/// 合并的内联装饰覆盖层
/// 一次扫描同时处理内联代码背景和 spoiler 粒子效果
class CombinedDecoratorOverlay extends StatefulWidget {
  final Widget child;
  final Set<String> revealedSpoilers;
  final void Function(String id)? onReveal;

  /// 可选内容签名：内容未变时跳过冗余 RenderTree 重扫
  final Object? contentSignature;

  const CombinedDecoratorOverlay({
    super.key,
    required this.child,
    required this.revealedSpoilers,
    this.onReveal,
    this.contentSignature,
  });

  @override
  State<CombinedDecoratorOverlay> createState() =>
      _CombinedDecoratorOverlayState();
}

class _CombinedDecoratorOverlayState extends State<CombinedDecoratorOverlay>
    with SingleTickerProviderStateMixin {
  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;

  /// 仅驱动内联 spoiler 粒子重绘，避免每帧 setState 重建整个 overlay 与 child
  final ValueNotifier<int> _spoilerFrameNotifier = ValueNotifier<int>(0);

  // 内联代码组（每组是一个 code 元素的多行矩形）
  List<List<Rect>> _codeGroups = [];

  // Spoiler 组（每组可能包含多行）
  List<SpoilerGroup> _spoilerGroups = [];

  bool _hasScanned = false;
  bool _needsRescan = false;
  int _scanDelayCounter = 0;
  bool _tickerEnabled = true;
  bool _sizeCheckScheduled = false;

  // 上次扫描时 RenderObject 的尺寸，用于检测布局变化（如 details 展开/收起）
  Size? _lastRenderSize;

  @override
  void initState() {
    super.initState();
    ModalBlurCoordinator.suspendDynamicContent.addListener(
      _onDynamicContentSuspendChanged,
    );
    _scheduleScan();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_tickerEnabled != enabled) {
      _tickerEnabled = enabled;
      _syncTickerState();
    }
  }

  void _onDynamicContentSuspendChanged() {
    if (!mounted) return;
    _syncTickerState();
  }

  bool get _canRunSpoilerAnimation =>
      _tickerEnabled && !ModalBlurCoordinator.suspendDynamicContent.value;

  void _syncTickerState() {
    // 扫描阶段必须允许 ticker 运行直至完成首次扫描
    if (!_hasScanned || _needsRescan) {
      _scheduleScan();
      return;
    }
    if (_hasActiveSpoilers() && _canRunSpoilerAnimation) {
      _ticker ??= createTicker(_onTick);
      if (!_ticker!.isActive) {
        _lastElapsed = Duration.zero;
        _ticker!.start();
      }
    } else {
      _ticker?.stop();
    }
  }

  void _scheduleScan() {
    _ticker ??= createTicker(_onTick);
    if (!_ticker!.isActive) {
      _lastElapsed = Duration.zero;
      _ticker!.start();
    }
  }

  void _onTick(Duration elapsed) {
    final dtMs = (elapsed - _lastElapsed).inMilliseconds.toDouble();
    _lastElapsed = elapsed;

    // 扫描阶段
    if (!_hasScanned || _needsRescan) {
      _scanDelayCounter++;
      // 等待 2 帧确保 RenderTree 完成布局
      if (_scanDelayCounter >= 2) {
        final hadCode = _codeGroups.isNotEmpty;
        final hadActiveSpoilers = _hasActiveSpoilers();
        _scan();
        _hasScanned = true;
        _needsRescan = false;
        _scanDelayCounter = 0;

        // 扫描完成后，如果没有活跃的 spoiler 或动态内容被挂起，停止 Ticker
        if (!_hasActiveSpoilers() || !_canRunSpoilerAnimation) {
          _ticker?.stop();
        }
        // 仅在扫描命中装饰层或装饰层状态发生变化时刷新 UI
        if (hadCode ||
            hadActiveSpoilers ||
            _codeGroups.isNotEmpty ||
            _hasActiveSpoilers()) {
          setState(() {});
        }
      }
      return;
    }

    // 动画阶段：更新 spoiler 粒子（受 TickerMode 与 ModalBlurCoordinator 控制）
    if (!_hasActiveSpoilers() || !_canRunSpoilerAnimation) {
      _ticker?.stop();
      return;
    }

    // 检测 RenderObject 尺寸变化（如 details 展开/收起导致整体高度变化）
    // 尺寸变化说明上一帧布局已完成，可以立即 rescan，避免延迟帧导致闪烁
    final ro = context.findRenderObject();
    if (ro is RenderBox && ro.hasSize) {
      final currentSize = ro.size;
      if (_lastRenderSize != null && currentSize != _lastRenderSize) {
        _scan();
        setState(() {});
        return;
      }
    }

    if (dtMs > 0 && dtMs < 100) {
      for (final group in _spoilerGroups) {
        if (!group.isRevealed) {
          group.particleSystem.update(dtMs);
        }
      }
      // 仅通知 spoiler 粒子层局部重绘，避免整树 setState
      _spoilerFrameNotifier.value++;
    }
  }

  bool _hasActiveSpoilers() {
    for (final group in _spoilerGroups) {
      if (!group.isRevealed) return true;
    }
    return false;
  }

  bool _isSameContent(
    CombinedDecoratorOverlay oldWidget,
    CombinedDecoratorOverlay newWidget,
  ) {
    if (oldWidget.contentSignature != null ||
        newWidget.contentSignature != null) {
      return oldWidget.contentSignature == newWidget.contentSignature;
    }
    final oldChild = oldWidget.child;
    final newChild = newWidget.child;
    if (identical(oldChild, newChild)) return true;
    if (oldChild is HtmlWidget && newChild is HtmlWidget) {
      return oldChild.html == newChild.html &&
          oldChild.textStyle == newChild.textStyle;
    }
    if (oldChild is Text && newChild is Text) {
      return oldChild.data == newChild.data &&
          oldChild.textSpan == newChild.textSpan &&
          oldChild.style == newChild.style;
    }
    return false;
  }

  void _scheduleSizeCheckOnly() {
    if (_sizeCheckScheduled) return;
    _sizeCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sizeCheckScheduled = false;
      if (!mounted) return;
      final ro = context.findRenderObject();
      if (ro is RenderBox && ro.hasSize && _lastRenderSize != null) {
        if (ro.size != _lastRenderSize) {
          _scan();
          _syncTickerState();
          setState(() {});
        }
      }
    });
  }

  @override
  void didUpdateWidget(CombinedDecoratorOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isSameContent(oldWidget, widget)) {
      // 内容未变：跳过完整 RenderTree 重扫，仅在布局尺寸实际改变时更新
      if (_hasScanned && _lastRenderSize != null) {
        _scheduleSizeCheckOnly();
      }
      return;
    }
    _needsRescan = true;
    _scanDelayCounter = 0;
    _scheduleScan();
  }

  @override
  void dispose() {
    ModalBlurCoordinator.suspendDynamicContent.removeListener(
      _onDynamicContentSuspendChanged,
    );
    _ticker?.dispose();
    _spoilerFrameNotifier.dispose();
    super.dispose();
  }

  /// 一次扫描同时收集 code 和 spoiler 的位置
  void _scan() {
    final renderObject = context.findRenderObject();
    if (renderObject == null) return;

    // 保存当前 RenderObject 尺寸
    if (renderObject is RenderBox && renderObject.hasSize) {
      _lastRenderSize = renderObject.size;
    }

    final newCodeGroups = <List<Rect>>[];
    final spoilerTempRects = <_TempRect>[];
    int paragraphIndex = 0;

    void visitRenderObject(RenderObject ro, Offset parentOffset) {
      if (ro is RenderScanBoundary) return;

      if (ro is RenderParagraph) {
        _extractFromParagraph(
          ro,
          parentOffset,
          paragraphIndex,
          newCodeGroups,
          spoilerTempRects,
        );
        paragraphIndex++;
      }

      ro.visitChildren((child) {
        Offset childOffset = parentOffset;
        if (child is RenderBox && ro is RenderBox) {
          final parentData = child.parentData;
          if (parentData is BoxParentData) {
            childOffset = parentOffset + parentData.offset;
          }
        }
        visitRenderObject(child, childOffset);
      });
    }

    visitRenderObject(renderObject, Offset.zero);

    // 处理 code groups
    _codeGroups = newCodeGroups;

    // 处理 spoiler groups，复用已有粒子系统避免闪烁
    final oldGroupMap = <String, SpoilerGroup>{};
    for (final group in _spoilerGroups) {
      oldGroupMap[group.id] = group;
    }

    final newSpoilerGroups = _buildSpoilerGroups(spoilerTempRects);
    final resultGroups = <SpoilerGroup>[];
    for (final group in newSpoilerGroups) {
      final newRects = group.rects.map((r) => r.rect).toList();
      final oldGroup = oldGroupMap[group.id];
      if (oldGroup != null && !oldGroup.isRevealed) {
        // 复用旧 group，更新其区域位置，保留粒子系统
        oldGroup.rects
          ..clear()
          ..addAll(group.rects);
        oldGroup.particleSystem.updateRects(newRects);
        if (widget.revealedSpoilers.contains(group.id)) {
          oldGroup.isRevealed = true;
        }
        resultGroups.add(oldGroup);
      } else {
        if (widget.revealedSpoilers.contains(group.id)) {
          group.isRevealed = true;
        } else {
          group.particleSystem.initForRects(newRects);
        }
        resultGroups.add(group);
      }
    }
    _spoilerGroups = resultGroups;
  }

  void _extractFromParagraph(
    RenderParagraph paragraph,
    Offset offset,
    int paragraphIndex,
    List<List<Rect>> codeGroups,
    List<_TempRect> spoilerRects,
  ) {
    final text = paragraph.text;
    _visitInlineSpan(
      text,
      paragraph,
      offset,
      0,
      null,
      false,
      null,
      paragraphIndex,
      codeGroups,
      spoilerRects,
    );
  }

  /// 遍历 InlineSpan 树，同时收集 code 和 spoiler
  (int, String?) _visitInlineSpan(
    InlineSpan span,
    RenderParagraph paragraph,
    Offset offset,
    int charIndex,
    TextStyle? parentStyle,
    bool parentIsSpoiler,
    String? currentSpoilerId,
    int paragraphIndex,
    List<List<Rect>> codeGroups,
    List<_TempRect> spoilerRects,
  ) {
    if (span is TextSpan) {
      final effectiveStyle = parentStyle?.merge(span.style) ?? span.style;
      final textLength = span.text?.length ?? 0;

      // 检测标记
      final isCode = isCodeMarkerStyle(effectiveStyle);
      final hasSpoilerMarker = isSpoilerMarkerStyle(effectiveStyle);
      final inSpoiler = hasSpoilerMarker || parentIsSpoiler;

      // 决定 spoiler ID（使用段落遍历索引 + charIndex，跨 rebuild 稳定）
      String? spoilerId = currentSpoilerId;
      if (inSpoiler && spoilerId == null) {
        spoilerId = 'spoiler_${paragraphIndex}_$charIndex';
      }

      if (textLength > 0) {
        // 只对 code/spoiler 标记的 span 调用 getBoxesForSelection
        // 非标记 span 跳过，避免对大量普通文本做昂贵的布局计算
        if (isCode || inSpoiler) {
          try {
            final boxes = paragraph.getBoxesForSelection(
              TextSelection(
                baseOffset: charIndex,
                extentOffset: charIndex + textLength,
              ),
            );

            // 收集 code rects
            if (isCode) {
              final rects = <Rect>[];
              for (final box in boxes) {
                final rect = Rect.fromLTRB(
                  offset.dx + box.left,
                  offset.dy + box.top,
                  offset.dx + box.right,
                  offset.dy + box.bottom,
                );
                if (rect.width > 0 && rect.height > 0) {
                  rects.add(rect);
                }
              }
              if (rects.isNotEmpty) {
                codeGroups.add(rects);
              }
            }

            // 收集 spoiler rects
            if (inSpoiler) {
              const codeHPadding = 3.5;
              const codeVPadding = 1.5;

              for (final box in boxes) {
                var rect = Rect.fromLTRB(
                  offset.dx + box.left,
                  offset.dy + box.top,
                  offset.dx + box.right,
                  offset.dy + box.bottom,
                );

                // 如果同时是 code，扩展范围以覆盖 code 背景的 padding
                if (isCode) {
                  rect = Rect.fromLTRB(
                    rect.left - codeHPadding,
                    rect.top - codeVPadding,
                    rect.right + codeHPadding,
                    rect.bottom + codeVPadding,
                  );
                }

                if (rect.width > 0 && rect.height > 0) {
                  spoilerRects.add(_TempRect(rect: rect, groupId: spoilerId!));
                }
              }
            }
          } catch (e) {
            // 忽略错误
          }
        }
      }

      charIndex += textLength;

      if (span.children != null) {
        String? childSpoilerId = spoilerId;
        for (final child in span.children!) {
          final result = _visitInlineSpan(
            child,
            paragraph,
            offset,
            charIndex,
            effectiveStyle,
            inSpoiler,
            childSpoilerId,
            paragraphIndex,
            codeGroups,
            spoilerRects,
          );
          charIndex = result.$1;
          if (result.$2 != null && inSpoiler) {
            // 只在当前 span 本身是 spoiler 上下文时，才把子节点的 spoilerId 传给后续兄弟
            // 这样同一 spoiler 元素内的子节点共享 ID，但不同 spoiler 元素各自独立
            childSpoilerId = result.$2;
            spoilerId ??= result.$2;
          }
        }
      }

      return (charIndex, spoilerId);
    } else if (span is WidgetSpan) {
      return (charIndex + 1, currentSpoilerId);
    }

    return (charIndex, currentSpoilerId);
  }

  List<SpoilerGroup> _buildSpoilerGroups(List<_TempRect> tempRects) {
    final Map<String, List<SpoilerRect>> groupMap = {};

    for (final temp in tempRects) {
      groupMap
          .putIfAbsent(temp.groupId, () => [])
          .add(SpoilerRect(rect: temp.rect));
    }

    final groups = <SpoilerGroup>[];
    for (final entry in groupMap.entries) {
      final normalizedRects = normalizeRowHeights(entry.value);
      groups.add(SpoilerGroup(id: entry.key, rects: normalizedRects));
    }
    return groups;
  }

  void _handleTap(Offset position) {
    for (final group in _spoilerGroups) {
      if (!group.isRevealed && group.containsPoint(position)) {
        group.isRevealed = true;
        widget.onReveal?.call(group.id);
        setState(() {});
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final backgroundColor = theme.scaffoldBackgroundColor;

    final activeGroups = _spoilerGroups.where((g) => !g.isRevealed).toList();
    final hasCodeBackground = _codeGroups.isNotEmpty;
    final hasSpoilerOverlay = activeGroups.isNotEmpty;

    // 始终保持固定树形结构（GestureDetector -> Stack 的固定 3 个槽位），
    // 确保 Frame 2 扫描发现 <code> 或 spoiler 后，widget.child 永远停留在槽位 1，
    // 绝不发生 HtmlWidgetState unmount/remount 与二次 DOM 解析。
    return GestureDetector(
      onTapDown: hasSpoilerOverlay
          ? (details) => _handleTap(details.localPosition)
          : null,
      behavior: HitTestBehavior.translucent,
      child: Stack(
        children: [
          // 槽位 0：Code 背景层（最底层）
          Positioned.fill(
            child: hasCodeBackground
                ? IgnorePointer(
                    child: ClipRect(
                      child: CustomPaint(
                        painter: InlineCodePainter(
                          groups: _codeGroups,
                          isDark: isDark,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          // 槽位 1：内容层（固定位置）
          widget.child,
          // 槽位 2：Spoiler 粒子层（最顶层，局部订阅帧计数避免重建 child）
          Positioned.fill(
            child: hasSpoilerOverlay
                ? IgnorePointer(
                    child: ClipRect(
                      child: RepaintBoundary(
                        child: ValueListenableBuilder<int>(
                          valueListenable: _spoilerFrameNotifier,
                          builder: (context, _, _) => CustomPaint(
                            painter: InlineSpoilerPainter(
                              groups: activeGroups,
                              isDark: isDark,
                              backgroundColor: backgroundColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 临时区域数据（扫描时使用）
class _TempRect {
  final Rect rect;
  final String groupId;
  _TempRect({required this.rect, required this.groupId});
}
