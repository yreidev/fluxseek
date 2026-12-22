import 'dart:convert';
import 'dart:ui' show Color;

/// 将 Flutter [Color] 转换为 `#RRGGBB` 十六进制字符串。
String colorToCssHex(Color color) {
  final r = (color.r * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  final g = (color.g * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  final b = (color.b * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#$r$g$b';
}

/// 生成 Cloudflare 验证页配色同步注入脚本。
///
/// 通过 `<style>` + `MutationObserver` 持续同步应用主题底色和前景色，
/// 避免暗色模式下 Cloudflare 挑战页在加载或 DOM 重绘时闪白。
///
/// 不改动 Turnstile `iframe` 内部样式，以免破坏官方人机验证控件交互。
String cfVerificationPagePaletteScript({
  required Color background,
  required Color foreground,
  required bool isDark,
  Color? mutedForeground,
}) {
  final bgHex = colorToCssHex(background);
  final fgHex = colorToCssHex(foreground);
  final mutedHex = colorToCssHex(mutedForeground ?? foreground);
  final scheme = isDark ? 'dark' : 'light';

  final css = '''
:root, html, body {
  color-scheme: $scheme !important;
  background-color: $bgHex !important;
  color: $fgHex !important;
}
body > .main-wrapper,
body > #cf-wrapper,
.main-content,
#challenge-form {
  background-color: $bgHex !important;
  color: $fgHex !important;
}
.zone-name-title,
.h1,
.h2,
h1,
h2,
p {
  color: $fgHex !important;
}
.footer,
.footer-inner,
.ray-id,
#challenge-explainer-expandable {
  color: $mutedHex !important;
}
''';

  final encodedCss = jsonEncode(css);
  final encodedBg = jsonEncode(bgHex);
  final encodedFg = jsonEncode(fgHex);
  final encodedScheme = jsonEncode(scheme);

  return '''
(function() {
  var STYLE_ID = '__fluxseek_cf_palette_style__';
  var cssText = $encodedCss;
  var bg = $encodedBg;
  var fg = $encodedFg;
  var scheme = $encodedScheme;

  function applyPalette() {
    var root = document.documentElement;
    if (root) {
      root.style.setProperty('color-scheme', scheme, 'important');
      root.style.setProperty('background-color', bg, 'important');
      root.style.setProperty('color', fg, 'important');
    }
    var head = document.head || root;
    if (head) {
      var style = document.getElementById(STYLE_ID);
      if (!style) {
        style = document.createElement('style');
        style.id = STYLE_ID;
        head.appendChild(style);
      }
      if (style.textContent !== cssText) {
        style.textContent = cssText;
      }
    }
    if (document.body) {
      document.body.style.setProperty('background-color', bg, 'important');
      document.body.style.setProperty('color', fg, 'important');
    }
  }

  applyPalette();

  if (window.__fluxseekCfPaletteObserver) {
    try { window.__fluxseekCfPaletteObserver.disconnect(); } catch (_) {}
  }

  var scheduled = false;
  function scheduleApply() {
    if (scheduled) return;
    scheduled = true;
    var raf = window.requestAnimationFrame || function(cb) { return setTimeout(cb, 16); };
    raf(function() {
      scheduled = false;
      applyPalette();
    });
  }

  if (typeof MutationObserver !== 'undefined') {
    var observer = new MutationObserver(function() {
      scheduleApply();
    });
    var target = document.documentElement || document;
    observer.observe(target, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ['style', 'class']
    });
    window.__fluxseekCfPaletteObserver = observer;
  }
})();
''';
}
