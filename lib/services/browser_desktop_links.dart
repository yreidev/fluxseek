import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 桌面端内置浏览器链接新开标签脚本（`Ctrl/Cmd + 左键` 与鼠标中键）。
///
/// 仅拦截普通 `a[href]` / `area[href]` 且目标为 `http(s)` 的链接；
/// 跳过 `download` 属性、表单元素与非 HTTP(S) scheme，避免破坏网页交互。
class BrowserDesktopLinks {
  BrowserDesktopLinks._();

  static const String handlerName = 'fluxseekOpenInNewTab';

  static final UserScript userScript = UserScript(
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
    forMainFrameOnly: false,
    source: '''
(function () {
  if (window.__fluxseekDesktopLinksInstalled) return;
  window.__fluxseekDesktopLinksInstalled = true;

  function findLinkTarget(event) {
    var path = event.composedPath ? event.composedPath() : [];
    for (var i = 0; i < path.length; i++) {
      var el = path[i];
      if (!el || !el.tagName) continue;
      var tag = el.tagName.toLowerCase();
      if (tag === 'a' || tag === 'area') {
        if (el.hasAttribute('download')) return null;
        var href = el.getAttribute('href');
        if (!href) return null;
        try {
          var resolved = new URL(href, window.location.href);
          if (resolved.protocol !== 'http:' && resolved.protocol !== 'https:') {
            return null;
          }
          return resolved.href;
        } catch (_) {
          return null;
        }
      }
      if (tag === 'button' || tag === 'input' || tag === 'textarea' || tag === 'select') {
        return null;
      }
    }
    return null;
  }

  function dispatch(event, url) {
    event.preventDefault();
    event.stopPropagation();
    if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
      window.flutter_inappwebview.callHandler('$handlerName', { url: url });
    }
  }

  document.addEventListener('click', function (event) {
    if (!(event.ctrlKey || event.metaKey)) return;
    if (event.button !== 0) return;
    var url = findLinkTarget(event);
    if (url) dispatch(event, url);
  }, true);

  document.addEventListener('auxclick', function (event) {
    if (event.button !== 1) return;
    var url = findLinkTarget(event);
    if (url) dispatch(event, url);
  }, true);
})();
''',
  );
}
