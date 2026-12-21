import 'package:material_ui/material_ui.dart';

import '../../../media_player/video/fluxseek_video_player.dart';

/// HTML `<video>` 播放器组件，委托给自研 [FluxSeekVideoPlayer]。
///
/// 替代旧版薄 `chewie` 封装，提供：
/// - 引用计数会话租约（全屏期间避免列表回收导致 `use-after-dispose`）
/// - 进度条拖拽预览、倍速菜单（0.5x–2.0x）、断点续播记忆
/// - 移动端双击 ±10s、长按 2x、全屏竖滑亮度/音量
/// - 桌面端鼠标悬停控制条、滚轮调音量、双击全屏、缺失 `libmpv` 错误提示
class ContentVideoPlayer extends StatelessWidget {
  /// 视频源 URL
  final String url;

  /// 初始宽高比
  final double aspectRatio;

  /// 是否自动调整尺寸
  final bool autoResize;

  /// 是否自动播放
  final bool autoplay;

  /// 是否显示控制条
  final bool controls;

  /// 错误回调（保留 API 兼容性；内置错误 UI 默认展示重试与 `libmpv` 提示）
  final Widget Function(BuildContext context, String url, dynamic error)?
  errorBuilder;

  /// 加载中回调
  final Widget Function(BuildContext context, String url, Widget child)?
  loadingBuilder;

  /// 是否循环播放
  final bool loop;

  /// 封面
  final Widget? poster;

  const ContentVideoPlayer(
    this.url, {
    required this.aspectRatio,
    this.autoResize = true,
    this.autoplay = false,
    this.controls = false,
    this.errorBuilder,
    super.key,
    this.loadingBuilder,
    this.loop = false,
    this.poster,
  });

  @override
  Widget build(BuildContext context) {
    return FluxSeekVideoPlayer(
      url: url,
      aspectRatio: aspectRatio,
      autoResize: autoResize,
      autoplay: autoplay,
      controls: controls,
      loop: loop,
      poster: poster,
      loadingBuilder: loadingBuilder,
      errorBuilder: errorBuilder,
    );
  }
}
