import 'dart:collection' show UnmodifiableListView;
import 'dart:io' show Platform;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../constants.dart';

/// WebView 配置工具类
/// 区分 Headless（后台同步）和 Visible（用户可见页面）两种场景
class WebViewSettings {
  WebViewSettings._();

  /// Windows 触摸板/滚轮 workaround（flutter_inappwebview_windows #2783）
  ///
  /// C++ 层 sendScroll 把 delta 乘以 6 后通过 SendMouseInput(WHEEL) 发给 WebView2，
  /// 但触摸板的小 delta（1~5px）乘以 6 仍远小于 WHEEL_DELTA(120)，被 WebView2 忽略。
  ///
  /// 方案：JS 完全接管滚动 ——
  /// 1. 注入 wheel 事件 preventDefault 阻止 C++ 层产生的重复原生滚动
  /// 2. Flutter Listener 捕获 PointerScrollEvent 后通过 JS 精确设置 scrollTop/scrollLeft
  static const _scrollFixJs = '''
(function(){
  if(window.__fluxseekScrollFix) return;
  window.__fluxseekScrollFix = true;
  window.addEventListener('wheel', function(e){ e.preventDefault(); }, {passive:false});
  window.__fluxseekScroll = function(dx, dy) {
    var el = document.scrollingElement || document.documentElement;
    el.scrollTop += dy;
    el.scrollLeft += dx;
  };
})();
''';

  /// 在 onLoadStop 中调用，为 Windows WebView 注入滚轮补丁
  static Future<void> injectScrollFix(InAppWebViewController controller) async {
    if (!Platform.isWindows) return;
    await controller.evaluateJavascript(source: _scrollFixJs);
  }

  /// 包裹 InAppWebView，在 Windows 上捕获滚轮事件并通过 JS 转发
  static Widget wrapWithScrollFix(
    Widget child, {
    required InAppWebViewController? Function() getController,
  }) {
    if (!Platform.isWindows) return child;
    return _JsonScrollListener(getController: getController, child: child);
  }

  /// Gateway 模式下 WebView 的 SSL 信任回调
  ///
  /// DoH 代理移除后不再需要自签 CA 信任，保留方法签名以避免破坏调用点。
  static Future<ServerTrustAuthResponse?> handleServerTrustAuthRequest(
    URLAuthenticationChallenge challenge,
  ) async {
    return null;
  }

  /// Headless WebView 配置（后台同步用，轻量）
  /// 用于 CsrfTokenService、WebViewHttpAdapter、CF 自动验证等
  static InAppWebViewSettings get headless => InAppWebViewSettings(
    javaScriptEnabled: true,
    sharedCookiesEnabled: true,
    userAgent: AppConstants.webViewUserAgentOverride,

    // 性能优化 - 不加载不必要的资源
    blockNetworkImage: true,
    mediaPlaybackRequiresUserGesture: true,
    allowsInlineMediaPlayback: false,

    // 缓存优化
    cacheEnabled: true,
    cacheMode: CacheMode.LOAD_CACHE_ELSE_NETWORK,

    // Android 无头适配器启用轻量资源拦截，跳过 CSS/字体/图片/统计脚本下载，显著缩短冷启耗时
    useShouldOverrideUrlLoading: false,
    useShouldInterceptRequest: Platform.isAndroid,
    useOnLoadResource: false,
    useOnDownloadStart: false,

    // 其他优化
    transparentBackground: true,
    disableContextMenu: true,
    supportZoom: false,

    // 安全相关
    thirdPartyCookiesEnabled: true,
  );

  /// iOS 15 及以下缺少的现代 JS API polyfill，在页面最早期注入以兼容 网页端
  static final _ios15Polyfills = UserScript(
    source: '''
(function() {
  // Object.hasOwn — iOS 15.4 引入，15.3 及以下不存在
  if (!Object.hasOwn) {
    Object.hasOwn = function(obj, prop) {
      return Object.prototype.hasOwnProperty.call(obj, prop);
    };
  }
  // Array.prototype.at — iOS 15.4 引入
  if (!Array.prototype.at) {
    Array.prototype.at = function(index) {
      var n = Math.trunc(index) || 0;
      if (n < 0) n += this.length;
      if (n < 0 || n >= this.length) return undefined;
      return this[n];
    };
  }
  // String.prototype.at — iOS 15.4 引入
  if (!String.prototype.at) {
    String.prototype.at = function(index) {
      var n = Math.trunc(index) || 0;
      if (n < 0) n += this.length;
      if (n < 0 || n >= this.length) return undefined;
      return this[n];
    };
  }
})();
''',
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    forMainFrameOnly: false,
  );

  /// iOS 15 polyfill 脚本列表，传给 InAppWebView.initialUserScripts
  static UnmodifiableListView<UserScript> get ios15PolyfillScripts =>
      UnmodifiableListView([_ios15Polyfills]);

  /// 可见 WebView 配置（登录页、CF 手动验证等，完整功能）
  /// 用于 WebViewLoginPage、CF 手动验证页面等
  static InAppWebViewSettings get visible => InAppWebViewSettings(
    javaScriptEnabled: true,
    sharedCookiesEnabled: true,
    domStorageEnabled: true,
    userAgent: AppConstants.webViewUserAgentOverride,
    isInspectable: true,

    // 保持完整功能
    blockNetworkImage: false,
    mediaPlaybackRequiresUserGesture: false,
    allowsInlineMediaPlayback: true,

    // 登录和验证页不要复用旧 challenge/Turnstile 资源，否则可能误报设备时间。
    cacheEnabled: false,
    cacheMode: CacheMode.LOAD_NO_CACHE,

    // 保持默认回调（可能需要）
    useShouldOverrideUrlLoading: false,

    // 启用下载拦截
    useOnDownloadStart: true,

    // 安全相关
    thirdPartyCookiesEnabled: true,
  );
}

/// Windows 滚轮/触摸板事件转发 widget
class _JsonScrollListener extends StatelessWidget {
  const _JsonScrollListener({required this.getController, required this.child});

  final InAppWebViewController? Function() getController;
  final Widget child;

  void _doScroll(double dx, double dy) {
    final controller = getController();
    if (controller != null && (dx != 0 || dy != 0)) {
      controller.evaluateJavascript(
        source: 'window.__fluxseekScroll?.($dx,$dy)',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      // 鼠标滚轮
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          _doScroll(event.scrollDelta.dx, event.scrollDelta.dy);
        }
      },
      // 精确触摸板（Precision Touchpad）
      onPointerPanZoomUpdate: (event) {
        _doScroll(-event.panDelta.dx, -event.panDelta.dy);
      },
      child: child,
    );
  }
}
