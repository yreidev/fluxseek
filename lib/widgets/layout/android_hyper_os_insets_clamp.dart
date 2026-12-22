import 'package:flutter/widgets.dart';

/// 修复小米 HyperOS 小窗(freeform)页面空白只剩底栏:
/// 引擎(API 35+)把 viewPaddingTop 抬到 WindowInsets captionBar
/// boundingRect.bottom(flutter/engine#54294),HyperOS 小窗上报的
/// rect 坐标系错误,padding.top 可达 600+(flutter/flutter#161086),
/// SafeArea/AppBar 内容被整体推出可视区。top padding 超过窗口
/// 高度 30% 必为异常值(真实状态栏 <100dp),钳回合理值。
///
/// 独立为子组件并仅在轻包裹节点按需判断：正常态直接透传 [child]，不创建新的
/// MediaQuery，也不触发 MaterialApp.builder 根壳或下游内容子树重建。
class AndroidHyperOsInsetsClamp extends StatelessWidget {
  const AndroidHyperOsInsetsClamp({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.heightOf(context);
    final threshold = height * 0.3;
    final padTop = MediaQuery.paddingOf(context).top;
    final viewTop = MediaQuery.viewPaddingOf(context).top;
    if (padTop <= threshold && viewTop <= threshold) {
      return child;
    }
    return _AndroidHyperOsInsetsClampOverride(
      threshold: threshold,
      child: child,
    );
  }
}

class _AndroidHyperOsInsetsClampOverride extends StatelessWidget {
  const _AndroidHyperOsInsetsClampOverride({
    required this.threshold,
    required this.child,
  });

  final double threshold;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final padTop = mq.padding.top;
    final viewTop = mq.viewPadding.top;
    if (padTop <= threshold && viewTop <= threshold) {
      return child;
    }
    return MediaQuery(
      data: mq.copyWith(
        padding: mq.padding.copyWith(
          top: padTop > threshold ? 20.0 : padTop,
        ),
        viewPadding: mq.viewPadding.copyWith(
          top: viewTop > threshold ? 20.0 : viewTop,
        ),
      ),
      child: child,
    );
  }
}
